-- Orbo schema for Supabase (free tier). Run once in the SQL editor.
-- One row per profile; the whole profile (language, subtitles, addons, Cinesense token,
-- watchlist, history) lives in `data` jsonb. Row-level security: a user only sees their own rows.
create table if not exists public.profiles (
  id         uuid primary key,
  user_id    uuid not null default auth.uid() references auth.users(id) on delete cascade,
  data       jsonb not null,
  updated_at timestamptz not null default now()
);

alter table public.profiles enable row level security;

drop policy if exists "own rows select" on public.profiles;
drop policy if exists "own rows insert" on public.profiles;
drop policy if exists "own rows update" on public.profiles;
drop policy if exists "own rows delete" on public.profiles;

create policy "own rows select" on public.profiles for select using (auth.uid() = user_id);
create policy "own rows insert" on public.profiles for insert with check (auth.uid() = user_id);
create policy "own rows update" on public.profiles for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "own rows delete" on public.profiles for delete using (auth.uid() = user_id);

create index if not exists profiles_user_idx on public.profiles(user_id);

-- Signed-in devices list (APP_SPEC 9.10): see supabase/devices.sql (run it once too).
