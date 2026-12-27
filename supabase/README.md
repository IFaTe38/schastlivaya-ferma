# Happy Farm backend setup

The browser prototype is currently local-only. This folder contains the first Supabase database schema; it does not create a Supabase project or activate online play by itself.

## 1. Create a Supabase project
1. Create a project in Supabase.
2. Open **SQL Editor**.
3. Run `schema.sql`.
4. In **Project Settings → API**, copy the Project URL and the public anon/publishable key.

Never put a service-role key in browser code or commit it to GitHub.

## 2. What this schema provides
- Supabase Auth user identity.
- Unique player profiles and username lookup.
- One JSON save per farm owner.
- Friend requests and accepted friendships.
- Private friend-to-friend text messages.
- A daily action ledger that can enforce one help OR theft action per friend per UTC day.
- Row-level security policies.

## 3. What is not online yet
The current `index.html` still uses browser localStorage. The schema alone does not connect the game to Supabase. Before real multiplayer, add a client auth flow, cloud save/load, and server-side RPC/Edge Functions for help and theft. Those functions must lock the owner's farm row, validate friendship and daily limits, select only a ready resource, apply the dog's breed chance, and write the result atomically.

## 4. Credentials needed to connect the game
After creating the Supabase project, provide:
- Project URL
- Public anon/publishable key

These are intended for browser clients when RLS is correctly configured. Do not share the database password or service-role key.
