-- =====================================================================
-- update_v65_siblings_opm_missed_tasks.sql  (Zed East + Silversands)
-- Missed-time tasks for OPM SV + doubled KPI on re-close + no re-confirm after reopen
-- + OPM SV decision window = 60 minutes + OPM reopen = 30 minutes.
-- One file, one transaction, safe to run more than once. Comments are ASCII only.
-- It PATCHES the live functions (does not replace them), so each project keeps its own logic.
-- If a pattern is not found it raises an exception and NOTHING is changed.
-- =====================================================================

-- 1) reopen extension: 30 min after an OPM rejection, 15 min otherwise
create or replace function public.tg_task_run_extend()
returns trigger language plpgsql security definer set search_path to 'public' as $f$
begin
  if coalesce(new.rework_count,0) > coalesce(old.rework_count,0)
     and new.date = (now() at time zone 'Africa/Cairo')::date then
    new.extend_until := greatest(now(), coalesce(old.extend_until, now()))
      + case when coalesce(new.review_note,'') like 'مشرف OPM%' then interval '30 minutes' else interval '15 minutes' end;
  end if;
  return new;
end $f$;

-- 2) was this item already rejected (returned) by OPM before? then it is not asked again
create or replace function public.opm_was_returned(p_kind text, p_ref text)
returns boolean language sql stable security definer set search_path to 'public' as $f$
  select exists (
    select 1 from public.opm_reviews r
     where r.ref_id = p_ref and r.status = 'returned'
       and (r.kind = p_kind or (p_kind = 'task' and r.kind = 'task_missed'))
  )
$f$;
revoke all on function public.opm_was_returned(text,text) from public, anon, authenticated;

-- no new OPM SV due row for an item OPM already returned (works whatever the trigger/function that inserts it)
create or replace function public.tg_opm_due_skip_returned()
returns trigger language plpgsql security definer set search_path to 'public' as $f$
begin
  if public.opm_was_returned(new.kind, new.ref_id) then return null; end if;
  return new;
end $f$;
drop trigger if exists trg_opm_due_skip_returned on public.opm_due;
create trigger trg_opm_due_skip_returned before insert on public.opm_due for each row execute function public.tg_opm_due_skip_returned();

-- no "waiting for your confirmation" notification for an item OPM already returned
create or replace function public.tg_notif_skip_returned()
returns trigger language plpgsql security definer set search_path to 'public' as $f$
begin
  if new.kind = 'opm_review' and exists (
       select 1 from public.opm_reviews r where r.status = 'returned'
          and (r.ref_id = new.ref_id or r.kind || '|' || r.ref_id = new.ref_id)) then
    return null;
  end if;
  return new;
end $f$;
drop trigger if exists trg_notif_skip_returned on public.notifications;
create trigger trg_notif_skip_returned before insert on public.notifications for each row execute function public.tg_notif_skip_returned();

-- 3) patch live functions
do $do$
declare d text; f record;
begin
  -- 3a) closed-window guard: let the OPM reopen pass (flag is set inside opm_sv_decide)
  select pg_get_functiondef('public.guard_closed_task_run()'::regprocedure) into d;
  if position('app.opm_reopen' in d) = 0 then
    if position(E'begin\n' in d) = 0 then raise exception 'guard_closed_task_run: begin not found'; end if;
    d := regexp_replace(d, E'begin\n', E'begin\n  if current_setting(''app.opm_reopen'', true) = ''1'' then return new; end if;\n', '');
    execute d;
  end if;

  -- 3b) decision window 30 -> 60 minutes (the function that inserts into opm_due) and notification texts
  for f in select p.oid, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
            and p.proname in ('opm_due_touch','opm_due_upsert','opm_due_set') loop
    select pg_get_functiondef(f.oid) into d;
    if position('interval ''30 minutes''' in d) > 0 then
      d := replace(d, 'interval ''30 minutes''', 'interval ''60 minutes''');
      execute d;
    end if;
  end loop;
  for f in select p.oid from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
            and (pg_get_functiondef(p.oid) like '%عندك 30 دقيقة%' or pg_get_functiondef(p.oid) like '%عدّت 30 دقيقة%') loop
    select pg_get_functiondef(f.oid) into d;
    d := replace(replace(d, 'عندك 30 دقيقة', 'عندك ساعة'), 'عدّت 30 دقيقة', 'عدّت ساعة');
    execute d;
  end loop;

  -- 3c) opm_sv_decide: new kind task_missed + 30-minute texts
  select pg_get_functiondef('public.opm_sv_decide(text,text,text,text,jsonb)'::regprocedure) into d;
  if position('task_missed' in d) = 0 then
    if position(E'declare\n' in d) = 0 then raise exception 'opm_sv_decide: declare not found'; end if;
    if position(E'  elsif p_kind = ''pest'' then' in d) = 0 then raise exception 'opm_sv_decide: pest branch not found'; end if;
    d := regexp_replace(d, E'declare\n', E'declare\n  v_pid uuid;\n', '');
    d := replace(d, E'  elsif p_kind = ''pest'' then', $b$  elsif p_kind = 'task_missed' then
    select * into v_run from public.task_runs where id = p_ref; if not found then raise exception 'task not found'; end if;
    select * into v_list from public.task_lists where id = v_run.list_id;
    v_date := v_run.date; v_title := v_list.name;
    if p_decision = 'approve' then
      v_status := 'approved';
    else
      if v_run.date = v_cairo::date then
        v_status := 'returned';
        perform set_config('app.opm_reopen','1',true);
        update public.task_runs set status = 'incomplete', supervisor_marked_done = false, supervisor_marked_done_at = null,
               review_status = 'rejected', review_note = 'مشرف OPM: ' || p_note, reviewed_by = v_uid,
               rework_count = coalesce(rework_count,0) + 1, completed_at = null where id = p_ref;
        for v_pid in select * from public.zw_task_people(p_ref) loop
          insert into public.notifications (user_id, title, body, tab, kind, ref_id)
          values (v_pid, 'مشرف OPM أعاد فتح مهمة — معاك نص ساعة', v_title || ' — اتفتحت تاني من مشرف OPM ومعاك 30 دقيقة تنفذوها وتقفلوها — ' || p_note, 'distribution', 'opm_return', p_ref);
        end loop;
      else
        v_status := 'rejected';
      end if;
    end if;
  elsif p_kind = 'pest' then$b$);
    d := replace(replace(d, 'معاك 15 دقيقة زيادة', 'معاك 30 دقيقة'), 'معاك 15 دقيقة', 'معاك 30 دقيقة');
    execute d;
  end if;
end $do$;

-- 4) notify admin/opm about every OPM SV decision on tasks (approved / reopened / old-day rejection)
create or replace function public.tg_opm_review_notify()
returns trigger language plpgsql security definer set search_path to 'public' as $f$
declare v_name text; v_date date;
begin
  if new.kind not in ('task','task_missed') then return new; end if;
  select l.name, r.date into v_name, v_date from public.task_runs r join public.task_lists l on l.id = r.list_id where r.id = new.ref_id;
  v_name := coalesce(v_name,'مهمة');
  if new.status = 'approved' then
    perform public.zw_notify_role(array['admin','opm'],
      case when new.kind = 'task_missed' then '✅ مشرف OPM أكد إن مهمة اتقفلت بالوقت' else '✅ مشرف OPM اعتمد مهمة' end,
      v_name || ' (' || coalesce(v_date::text,'') || ') — ' || case when new.kind = 'task_missed' then 'اتقفلت من غير تنفيذ وبتتحسب على مورد الخدمة' else 'مطابقة، اتأكد منها ورا مورد الخدمة' end,
      'home', case when new.kind = 'task_missed' then 'opm_missed_ok' else 'opm_approved' end, new.ref_id);
  elsif new.status = 'returned' then
    perform public.zw_notify_role(array['admin','opm'], '🔓 مشرف OPM رفض مهمة وأعاد فتحها نص ساعة', v_name || ' (' || coalesce(v_date::text,'') || ') — ' || coalesce(new.note,''), 'home', 'opm_reopened', new.ref_id);
  elsif new.status = 'rejected' and new.kind = 'task_missed' then
    perform public.zw_notify_role(array['admin','opm'], 'مهمة قديمة رفضها مشرف OPM', v_name || ' (' || coalesce(v_date::text,'') || ') — ' || coalesce(new.note,''), 'home', 'opm_rejected', new.ref_id);
  end if;
  return new;
end $f$;
drop trigger if exists trg_opm_review_notify on public.opm_reviews;
create trigger trg_opm_review_notify after insert on public.opm_reviews for each row execute function public.tg_opm_review_notify();

-- 5) who must be told about a task: supervisor + zone senior (or present seniors for lists with no zone)
create or replace function public.zw_task_people(p_run text)
returns setof uuid language sql stable security definer set search_path to 'public' as $f$
  select r.assigned_to from public.task_runs r where r.id = p_run and r.assigned_to is not null
  union
  select za.senior_id
    from public.task_runs r
    join public.task_lists l on l.id = r.list_id
    join public.hk_zone_tasks zt on zt.list_id = r.list_id
    join public.hk_zone_assignments za on za.zone_id = zt.zone_id and za.date = r.date and za.shift = l.shift
   where r.id = p_run and za.senior_id is not null
  union
  select p.id
    from public.task_runs r
    join public.task_lists l on l.id = r.list_id
    join public.daily_presence d on d.date = r.date and d.present and d.shift = l.shift
    join public.profiles p on p.id = d.user_id and p.role = 'hk_senior_supervisor' and p.active is not false
   where r.id = p_run
     and not exists (select 1 from public.hk_zone_tasks zt where zt.list_id = r.list_id)
$f$;
revoke all on function public.zw_task_people(text) from public, anon, authenticated;

-- 6) every-minute sweep
create or replace function public.opm_missed_sweep()
returns void language plpgsql security definer set search_path to 'public' as $f$
declare
  cairo_now timestamp := (now() at time zone 'Africa/Cairo');
  r record;
begin
  -- (a) task time ended with no decision -> OPM SV gets 60 minutes to go and decide
  for r in
    select tr.id, tr.date, l.name, l.close_time
      from public.task_runs tr
      join public.task_lists l on l.id = tr.list_id
     where tr.date = cairo_now::date
       and tr.status <> 'completed' and coalesce(tr.supervisor_marked_done,false) = false
       and coalesce(l.close_time,'') <> ''
       and (tr.extend_until is null or tr.extend_until <= now())
       and cairo_now::time >= l.close_time::time
       and (coalesce(l.open_time,'') = '' or l.open_time::time <= l.close_time::time)
       and coalesce(tr.review_note,'') not like 'مشرف OPM%'
       and not exists (select 1 from public.opm_reviews x where x.kind = 'task_missed' and x.ref_id = tr.id)
       and not exists (select 1 from public.opm_due d where d.kind = 'task_missed' and d.ref_id = tr.id)
  loop
    insert into public.opm_due (kind, ref_id, title, body, due_at, alerted)
    values ('task_missed', r.id, r.name, 'وقتها خلص الساعة ' || r.close_time || ' ومحدش اتخذ فيها قرار', now() + interval '60 minutes', false)
    on conflict (kind, ref_id) do nothing;
    perform public.zw_notify_role(array['opm_sv'], '⛔ مهمة وقتها خلص من غير قرار — اتوجه للمكان',
      r.name || ' — وقتها خلص الساعة ' || r.close_time || ' ومحدش اتخذ فيها قرار. روح المكان وقرر (عندك ساعة)', 'home', 'opm_review', r.id);
  end loop;

  -- (b) reopened by OPM, window over again and still not closed by the provider -> doubled deduction marker
  for r in
    select tr.id, tr.date, l.name
      from public.task_runs tr
      join public.task_lists l on l.id = tr.list_id
     where tr.date = cairo_now::date
       and tr.status <> 'completed' and coalesce(tr.supervisor_marked_done,false) = false
       and coalesce(tr.review_note,'') like 'مشرف OPM%'
       and tr.extend_until is not null and tr.extend_until <= now()
       and coalesce(l.close_time,'') <> '' and cairo_now::time >= l.close_time::time
       and (coalesce(l.open_time,'') = '' or l.open_time::time <= l.close_time::time)
       and not exists (select 1 from public.opm_reviews x where x.kind = 'task_reclosed' and x.ref_id = tr.id)
  loop
    insert into public.opm_reviews (id, kind, ref_id, date, status, note, decided_by, decided_by_name)
    values ('opr_' || substr(md5(random()::text || clock_timestamp()::text), 1, 12), 'task_reclosed', r.id, r.date, 'reclosed',
            'اتقفلت تاني بالوقت بدون حل من مورد الخدمة', null, 'النظام');
    perform public.zw_notify_role(array['admin','opm'], '🔁 مهمة اتقفلت تاني بدون حل — خصم مضاعف',
      r.name || ' (' || r.date || ') — اتفتحت من مشرف OPM وعدّى الوقت ومحدش قفلها. بتتخصم ضعف على مورد الخدمة', 'home', 'opm_reclosed', r.id);
  end loop;
end $f$;
revoke all on function public.opm_missed_sweep() from public, anon, authenticated;
grant execute on function public.opm_missed_sweep() to service_role;

do $do$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'opm_missed_sweep') then perform cron.unschedule('opm_missed_sweep'); end if;
    perform cron.schedule('opm_missed_sweep', '* * * * *', 'select public.opm_missed_sweep()');
  end if;
end $do$;

-- 7) check (should return true / true / true / true)
select
  exists (select 1 from pg_proc where proname = 'opm_missed_sweep') as sweep_ok,
  position('task_missed' in pg_get_functiondef('public.opm_sv_decide(text,text,text,text,jsonb)'::regprocedure)) > 0 as decide_ok,
  position('app.opm_reopen' in pg_get_functiondef('public.guard_closed_task_run()'::regprocedure)) > 0 as guard_ok,
  exists (select 1 from cron.job where jobname = 'opm_missed_sweep' and active) as cron_ok;
