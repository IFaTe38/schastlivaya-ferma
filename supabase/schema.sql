-- Happy Farm backend schema for Supabase (PostgreSQL)
-- Run in Supabase SQL Editor. Auth users are supplied by Supabase Auth.

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null unique check (char_length(username) between 3 and 20),
  avatar_url text,
  level integer not null default 1 check (level >= 1),
  created_at timestamptz not null default now()
);

create table if not exists public.farms (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  state jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.friend_requests (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references public.profiles(id) on delete cascade,
  receiver_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted','declined')),
  created_at timestamptz not null default now(),
  unique(sender_id, receiver_id),
  check(sender_id <> receiver_id)
);

create table if not exists public.friendships (
  user_low uuid not null references public.profiles(id) on delete cascade,
  user_high uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(user_low,user_high),
  check(user_low < user_high)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references public.profiles(id) on delete cascade,
  receiver_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check(char_length(body) between 1 and 1000),
  created_at timestamptz not null default now(),
  check(sender_id <> receiver_id)
);

create table if not exists public.daily_farm_actions (
  visitor_id uuid not null references public.profiles(id) on delete cascade,
  owner_id uuid not null references public.profiles(id) on delete cascade,
  action_date date not null default (now() at time zone 'utc')::date,
  action_type text not null check(action_type in ('help','steal')),
  created_at timestamptz not null default now(),
  primary key(visitor_id,owner_id,action_date),
  check(visitor_id <> owner_id)
);

create index if not exists messages_pair_time_idx
  on public.messages (sender_id, receiver_id, created_at desc);
create index if not exists friend_requests_receiver_idx
  on public.friend_requests (receiver_id, status, created_at desc);

alter table public.profiles enable row level security;
alter table public.farms enable row level security;
alter table public.friend_requests enable row level security;
alter table public.friendships enable row level security;
alter table public.messages enable row level security;
alter table public.daily_farm_actions enable row level security;

-- Profiles can be read by authenticated players for username search and friend lists.
create policy "authenticated players can read profiles"
on public.profiles for select to authenticated using (true);
create policy "users create own profile"
on public.profiles for insert to authenticated with check (auth.uid() = id);
create policy "users update own profile"
on public.profiles for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);

-- Farm owners manage their own save. Friends may read a friend's farm.
create policy "owner manages farm"
on public.farms for all to authenticated
using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "friends can view farms"
on public.farms for select to authenticated
using (exists (
  select 1 from public.friendships f
  where (f.user_low = auth.uid() and f.user_high = user_id)
     or (f.user_high = auth.uid() and f.user_low = user_id)
));

create policy "participants read friend requests"
on public.friend_requests for select to authenticated
using (auth.uid() = sender_id or auth.uid() = receiver_id);
create policy "sender creates request"
on public.friend_requests for insert to authenticated
with check (auth.uid() = sender_id and status = 'pending');
create policy "receiver responds to request"
on public.friend_requests for update to authenticated
using (auth.uid() = receiver_id)
with check (auth.uid() = receiver_id and status in ('accepted','declined'));

create policy "friends read friendship"
on public.friendships for select to authenticated
using (auth.uid() = user_low or auth.uid() = user_high);

create policy "friends read messages"
on public.messages for select to authenticated
using (
  auth.uid() = sender_id or auth.uid() = receiver_id
);
create policy "friends send messages"
on public.messages for insert to authenticated
with check (
  auth.uid() = sender_id and exists (
    select 1 from public.friendships f
    where (f.user_low = sender_id and f.user_high = receiver_id)
       or (f.user_high = sender_id and f.user_low = receiver_id)
  )
);

create policy "participants read daily actions"
on public.daily_farm_actions for select to authenticated
using (auth.uid() = visitor_id or auth.uid() = owner_id);

-- Accepting a request creates a normalized friendship row.
create or replace function public.accept_friend_request(request_id uuid)
returns void language plpgsql security definer set search_path = public
as $$
declare r public.friend_requests;
begin
  select * into r from public.friend_requests
  where id = request_id and receiver_id = auth.uid() and status = 'pending'
  for update;
  if not found then raise exception 'Friend request not found'; end if;
  update public.friend_requests set status = 'accepted' where id = request_id;
  insert into public.friendships(user_low,user_high)
  values (least(r.sender_id,r.receiver_id), greatest(r.sender_id,r.receiver_id))
  on conflict do nothing;
end;
$$;

revoke all on function public.accept_friend_request(uuid) from public;
grant execute on function public.accept_friend_request(uuid) to authenticated;

-- Create a profile and an empty farm after signup.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public
as $$
declare base_name text;
begin
  base_name := coalesce(new.raw_user_meta_data->>'username', split_part(new.email,'@',1));
  base_name := regexp_replace(base_name, '[^a-zA-Z0-9_]', '', 'g');
  if char_length(base_name) < 3 then base_name := 'farmer_' || substr(new.id::text,1,8); end if;
  insert into public.profiles(id,username) values(new.id, left(base_name,20))
  on conflict(id) do nothing;
  insert into public.farms(user_id,state) values(new.id,'{}'::jsonb)
  on conflict(user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_happy_farm on auth.users;
create trigger on_auth_user_created_happy_farm
after insert on auth.users
for each row execute procedure public.handle_new_user();

-- IMPORTANT: game actions that modify another player's farm should be implemented
-- as server-side RPCs/Edge Functions with validation and row locks. Do not allow
-- clients to write arbitrary farms.state for other users.
