-- Signed-in devices (APP_SPEC 9.10). Run once in the Supabase SQL editor (safe to run again).
-- Every app/web install has a stable device id. After sign-in (and at most every 6 h) it calls
-- orbo_device_hello, which ties that device to its current Supabase session. The account page lists
-- the live sessions (auth.sessions) with these names; "log out" deletes the session, which also
-- deletes its refresh tokens, so that device is signed out the next time it refreshes (<= 1 h).
create table if not exists public.devices (
  user_id    uuid not null references auth.users on delete cascade,
  device_id  text not null,
  session_id uuid,
  name       text,
  platform   text,
  app        text,
  updated_at timestamptz not null default now(),
  primary key (user_id, device_id)
);
alter table public.devices enable row level security; -- no policies: only the functions below touch it

-- Register / refresh this device. A device holds one session at a time, so an older session of the
-- same device (e.g. after signing in again) is dead and is removed.
create or replace function public.orbo_device_hello(p_device text, p_name text, p_platform text, p_app text)
returns void language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); sid uuid := nullif(auth.jwt() ->> 'session_id', '')::uuid; old uuid;
begin
  if uid is null or sid is null or coalesce(p_device, '') = '' then return; end if;
  select d.session_id into old from public.devices d where d.user_id = uid and d.device_id = p_device;
  if old is not null and old <> sid then delete from auth.sessions s where s.id = old and s.user_id = uid; end if;
  delete from public.devices d where d.user_id = uid and d.session_id = sid and d.device_id <> p_device;
  insert into public.devices (user_id, device_id, session_id, name, platform, app, updated_at)
  values (uid, p_device, sid, left(p_name, 80), left(p_platform, 20), left(p_app, 40), now())
  on conflict (user_id, device_id) do update
    set session_id = excluded.session_id, name = excluded.name, platform = excluded.platform, app = excluded.app, updated_at = now();
  delete from public.devices d where d.user_id = uid
    and not exists (select 1 from auth.sessions s where s.id = d.session_id);
end $$;

-- Live sessions of this account, this device first. Sessions no Orbo install registered
-- (older app versions) are shown only if used in the last 30 days.
create or replace function public.orbo_devices()
returns table(session_id uuid, name text, platform text, app text, user_agent text,
              signed_in timestamptz, last_active timestamptz, current boolean)
language sql security definer set search_path = public as $$
  select s.id, d.name, d.platform, d.app, s.user_agent, s.created_at,
         greatest(coalesce(s.refreshed_at at time zone 'UTC', s.updated_at), s.updated_at, d.updated_at),
         s.id = nullif(auth.jwt() ->> 'session_id', '')::uuid
    from auth.sessions s
    left join public.devices d on d.user_id = s.user_id and d.session_id = s.id
   where s.user_id = auth.uid()
     and (s.not_after is null or s.not_after > now())
     and (d.session_id is not null
          or s.id = nullif(auth.jwt() ->> 'session_id', '')::uuid
          or coalesce(s.refreshed_at at time zone 'UTC', s.updated_at) > now() - interval '30 days')
   order by 8 desc, 7 desc;
$$;

-- Sign one device out (only sessions of this account).
create or replace function public.orbo_device_logout(p_session uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if auth.uid() is null then return false; end if;
  delete from auth.sessions s where s.id = p_session and s.user_id = auth.uid();
  get diagnostics n = row_count;
  delete from public.devices d where d.user_id = auth.uid() and d.session_id = p_session;
  return n > 0;
end $$;

revoke all on function public.orbo_device_hello(text, text, text, text) from public, anon;
revoke all on function public.orbo_devices() from public, anon;
revoke all on function public.orbo_device_logout(uuid) from public, anon;
grant execute on function public.orbo_device_hello(text, text, text, text) to authenticated;
grant execute on function public.orbo_devices() to authenticated;
grant execute on function public.orbo_device_logout(uuid) to authenticated;
