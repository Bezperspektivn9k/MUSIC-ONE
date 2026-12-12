create table if not exists public.user_data (
  user_id uuid primary key references auth.users(id) on delete cascade,
  payload jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.user_data enable row level security;
drop policy if exists "Users can read their own MUSIC ONE data" on public.user_data;
create policy "Users can read their own MUSIC ONE data" on public.user_data
  for select to authenticated using ((select auth.uid()) = user_id);
drop policy if exists "Users can insert their own MUSIC ONE data" on public.user_data;
create policy "Users can insert their own MUSIC ONE data" on public.user_data
  for insert to authenticated with check ((select auth.uid()) = user_id);
drop policy if exists "Users can update their own MUSIC ONE data" on public.user_data;
create policy "Users can update their own MUSIC ONE data" on public.user_data
  for update to authenticated using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
-- Remove inherited/default client grants before granting minimum access.
revoke all on table public.user_data from anon, PUBLIC;
grant select, insert, update on table public.user_data to authenticated;
