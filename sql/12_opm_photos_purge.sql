-- update_v70_siblings_opm_photos_purge.sql  (Zed East + Silversands)
-- Photos attached by OPM SV to a rejection are wiped at the end of each day (the note/decision stay).
-- Zed East: run it on BOTH databases (Residential and ZEC). ASCII-only comments. Safe to re-run.

create or replace function public.opm_photos_purge()
returns integer language plpgsql security definer set search_path = public as $f$
declare n integer;
begin
  update public.opm_reviews set photos = null
   where photos is not null
     and (coalesce(decided_at, now()) at time zone 'Africa/Cairo')::date < (now() at time zone 'Africa/Cairo')::date;
  get diagnostics n = row_count;
  return n;
end $f$;
revoke all on function public.opm_photos_purge() from public, anon, authenticated;
grant execute on function public.opm_photos_purge() to service_role;

do $c$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'opm_photos_purge') then perform cron.unschedule('opm_photos_purge'); end if;
    perform cron.schedule('opm_photos_purge', '0 22 * * *', 'select public.opm_photos_purge()');
  end if;
end $c$;

-- check (should return true / true)
select exists (select 1 from pg_proc where proname = 'opm_photos_purge') as fn_ok,
       exists (select 1 from cron.job where jobname = 'opm_photos_purge' and active) as cron_ok;
