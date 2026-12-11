-- =====================================================================
-- Silversands — 09: تمديد 15 دقيقة بعد رفض مشرف OPM + عدّاد 30 دقيقة لكل بند
-- شغّله في Supabase → SQL Editor بعد 01..08. آمن لو اتشغّل أكتر من مرة.
-- مفيش حذف لأي بيانات. الواجهات (facade) مش متضمّنة في المنطق الجديد.
-- =====================================================================

-- ===================== 1) تمديد الـ15 دقيقة (المهام المجدولة) =====================
alter table public.task_runs add column if not exists extend_until timestamptz;

create or replace function public.tg_task_run_extend()
 returns trigger language plpgsql security definer set search_path to 'public'
as $function$
begin
  -- كل رفض جديد (rework_count يزيد) في نفس اليوم بيضيف 15 دقيقة فوق أكبر من (الآن، التمديد الحالي)
  if coalesce(new.rework_count,0) > coalesce(old.rework_count,0)
     and new.date = (now() at time zone 'Africa/Cairo')::date then
    new.extend_until := greatest(now(), coalesce(old.extend_until, now())) + interval '15 minutes';
  end if;
  return new;
end $function$;
drop trigger if exists trg_task_run_extend on public.task_runs;
create trigger trg_task_run_extend before update of rework_count on public.task_runs
  for each row execute function public.tg_task_run_extend();

-- ===================== 2) عدّاد الـ30 دقيقة =====================
create table if not exists public.opm_due (
  kind text not null,
  ref_id text not null,
  title text,
  body text,
  due_at timestamptz not null,
  alerted boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (kind, ref_id)
);
create index if not exists opm_due_due_idx on public.opm_due (due_at);
alter table public.opm_due enable row level security;
drop policy if exists opm_due_select on public.opm_due;
create policy opm_due_select on public.opm_due as permissive for select to authenticated
  using (public.my_role() = any (array['admin','opm','opm_sv']));
-- القراءة بس؛ الكتابة من دوال security definer فقط
revoke all on public.opm_due from anon, authenticated;
grant select on public.opm_due to authenticated;
grant all on public.opm_due to service_role;

create or replace function public.opm_due_upsert(p_kind text, p_ref text, p_title text, p_body text)
 returns void language plpgsql security definer set search_path to 'public'
as $function$
begin
  insert into public.opm_due (kind, ref_id, title, body, due_at, alerted)
  values (p_kind, p_ref, p_title, p_body, now() + interval '30 minutes', false)
  on conflict (kind, ref_id) do update
    set title = excluded.title, body = excluded.body, due_at = excluded.due_at, alerted = false, created_at = now();
end $function$;

-- هل البند لسه مستني قرار؟ (لو اتغيّر حاله من وراء ضهرنا بنمسح صفّه من العدّاد)
create or replace function public.opm_due_is_live(p_kind text, p_ref text)
 returns boolean language plpgsql stable security definer set search_path to 'public'
as $function$
declare a text; b text;
begin
  a := split_part(p_ref, '|', 1); b := split_part(p_ref, '|', 2);
  if p_kind = 'task' then return exists (select 1 from public.task_runs where id = p_ref and status = 'completed');
  elsif p_kind = 'pest' then return exists (select 1 from public.pest_control_requests where id = p_ref and status = 'completed');
  elsif p_kind = 'pest_sched' then return exists (select 1 from public.pest_schedule_done where row_id = a and date::text = b);
  elsif p_kind = 'svc_item' then return exists (select 1 from public.svc_items where id = a and done is true);
  elsif p_kind = 'waste' then return exists (select 1 from public.waste_removal_jobs where id = p_ref and status in ('completed','not_done'));
  elsif p_kind = 'attendance' then return exists (select 1 from public.attendance_records where id::text = p_ref);
  end if;
  return true;
end $function$;

create or replace function public.opm_due_alert()
 returns void language plpgsql security definer set search_path to 'public'
as $function$
declare r record;
begin
  for r in select * from public.opm_due loop
    if not public.opm_due_is_live(r.kind, r.ref_id) then
      delete from public.opm_due where kind = r.kind and ref_id = r.ref_id;
    elsif r.alerted is false and r.due_at <= now() then
      perform public.zw_notify_role(array['admin','opm'], 'مشرف OPM ماخدش قرار', coalesce(r.title,'') || ' — الوقت خلص ومحتاج قرارك', 'home', 'opm_overdue', r.kind || '|' || r.ref_id);
      update public.opm_due set alerted = true where kind = r.kind and ref_id = r.ref_id;
    end if;
  end loop;
  delete from public.opm_due where due_at < now() - interval '3 days';
end $function$;

revoke all on function public.opm_due_upsert(text,text,text,text) from public, anon, authenticated;
revoke all on function public.opm_due_is_live(text,text) from public, anon, authenticated;
revoke all on function public.opm_due_alert() from public, anon, authenticated;
grant execute on function public.opm_due_upsert(text,text,text,text) to service_role;
grant execute on function public.opm_due_is_live(text,text) to service_role;
grant execute on function public.opm_due_alert() to service_role;

do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('opm-due-alert', '* * * * *', 'select public.opm_due_alert()');
  end if;
end $$;

-- ===================== 3) triggers: أي بند بيتقفل بيدخل العدّاد وبيوصل لمشرف OPM =====================
create or replace function public.tg_opm_sv_pest_sched()
 returns trigger language plpgsql security definer set search_path to 'public'
as $function$
declare v_task text; v_ref text := new.row_id || '|' || new.date::text;
begin
  select task into v_task from public.pest_schedule_rows where id = new.row_id;
  perform public.zw_notify_role(array['opm_sv'], 'بند مكافحة اتنفّذ — مستني تأكيدك', coalesce(v_task,''), 'home', 'opm_review', v_ref);
  perform public.opm_due_upsert('pest_sched', v_ref, 'مكافحة (جدول) — ' || coalesce(v_task,''), 'بند مكافحة يومي');
  return new;
exception when others then raise warning 'tg_opm_sv_pest_sched: %', sqlerrm; return new;
end $function$;
drop trigger if exists trg_opm_sv_pest_sched on public.pest_schedule_done;
create trigger trg_opm_sv_pest_sched after insert on public.pest_schedule_done
  for each row execute function public.tg_opm_sv_pest_sched();

create or replace function public.tg_opm_sv_svc_item()
 returns trigger language plpgsql security definer set search_path to 'public'
as $function$
declare v_l text; v_ref text; v_ttl text;
begin
  if new.service = 'facade' then return new; end if;
  if coalesce(old.done,false) = false and new.done is true then
    select name into v_l from public.svc_lists where id = new.list_id;
    v_ref := new.id || '|' || ((coalesce(new.done_at::timestamptz, now()) at time zone 'Africa/Cairo')::date)::text;
    v_ttl := case new.service when 'pest' then 'مكافحة' else 'مخلفات' end || ' — ' || coalesce(v_l,'') || ' · ' || coalesce(new.label,'');
    perform public.zw_notify_role(array['opm_sv'], 'بند يومي اتنفّذ — مستني تأكيدك', v_ttl, 'home', 'opm_review', v_ref);
    perform public.opm_due_upsert('svc_item', v_ref, v_ttl, 'بند يومي');
  end if;
  return new;
exception when others then raise warning 'tg_opm_sv_svc_item: %', sqlerrm; return new;
end $function$;
drop trigger if exists trg_opm_sv_svc_item on public.svc_items;
create trigger trg_opm_sv_svc_item after update of done on public.svc_items
  for each row execute function public.tg_opm_sv_svc_item();

create or replace function public.tg_opm_sv_waste_done()
 returns trigger language plpgsql security definer set search_path to 'public'
as $function$
declare v_ttl text := 'رفع مخلفات — ' || coalesce(new.description,'');
begin
  if new.status in ('completed','not_done') and old.status is distinct from new.status then
    perform public.zw_notify_role(array['opm_sv'], 'مهمة رفع مخلفات اتقفلت — مستنية قرارك', coalesce(new.description,''), 'home', 'opm_review', new.id::text);
    perform public.opm_due_upsert('waste', new.id::text, v_ttl, case when new.status = 'completed' then 'تم' else 'لم يتم' end);
  end if;
  return new;
exception when others then raise warning 'tg_opm_sv_waste_done: %', sqlerrm; return new;
end $function$;
drop trigger if exists trg_opm_sv_waste_done on public.waste_removal_jobs;
create trigger trg_opm_sv_waste_done after update of status on public.waste_removal_jobs
  for each row execute function public.tg_opm_sv_waste_done();

revoke all on function public.tg_task_run_extend() from public, anon, authenticated;
revoke all on function public.tg_opm_sv_pest_sched() from public, anon, authenticated;
revoke all on function public.tg_opm_sv_svc_item() from public, anon, authenticated;
revoke all on function public.tg_opm_sv_waste_done() from public, anon, authenticated;

-- ===================== 4) دوال معدّلة (CREATE OR REPLACE) =====================
-- قفل المهمة: لو التمديد شغّال (والمهمة تاريخها النهارده) القفل مايمنعش المشرف
CREATE OR REPLACE FUNCTION public.guard_closed_task_run()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l record; r text;
  cairo_now timestamp := (now() at time zone 'Africa/Cairo');
  is_closed boolean := false;
begin
  if auth.uid() is null then return new; end if;                       -- cron / service role
  if coalesce(old.supervisor_marked_done,false) then return new; end if; -- اتأكدت قبل القفل
  if not ( (new.status = 'completed' and old.status is distinct from 'completed')
        or (coalesce(new.supervisor_marked_done,false) and not coalesce(old.supervisor_marked_done,false))
        or (new.review_status = 'rejected' and old.review_status is distinct from 'rejected') ) then
    return new;
  end if;
  select role into r from public.profiles where id = auth.uid();
  if r in ('admin','opm') then return new; end if;
  if current_setting('app.opm_decide', true) = '1' then return new; end if;   -- قرار مشرف OPM (رفض + تمديد)
  if old.extend_until is not null and old.extend_until > now() and new.date = cairo_now::date then return new; end if;   -- تمديد الـ15 دقيقة شغّال
  select * into l from public.task_lists where id = new.list_id;
  if l.id is null or coalesce(l.close_time,'') = '' then return new; end if;
  is_closed := new.date < cairo_now::date
    or ( new.date = cairo_now::date and cairo_now::time >= l.close_time::time
         and (coalesce(l.open_time,'') = '' or l.open_time::time <= l.close_time::time) );
  if is_closed then
    raise exception 'المهمة اتقفلت بعد الوقت — الأدمن / OPM بس اللي يقدر يعتمدها';
  end if;
  return new;
end $function$;

-- إشعار "المهمة اتقفلت": بيتجاهل المهام اللي تمديدها شغّال
CREATE OR REPLACE FUNCTION public.notify_missed_tasks()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare cairo_now timestamp := (now() at time zone 'Africa/Cairo');
begin
  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  select p.id,
         '⛔ مهمة اتقفلت قبل التنفيذ',
         l.name || ' — اتقفلت الساعة ' || l.close_time || ' ومتنفذتش',
         'tasks', 'task_missed', r.id
  from public.task_runs r
  join public.task_lists l on l.id = r.list_id
  cross join public.profiles p
  where p.role in ('admin','opm') and coalesce(p.active, true)
    and r.status <> 'completed' and r.supervisor_marked_done = false
    and not (r.date = cairo_now::date and r.extend_until is not null and r.extend_until > now())   -- التمديد شغّال: مش مقفولة
    and coalesce(l.close_time,'') <> ''
    and r.date >= cairo_now::date - 1
    and ( r.date < cairo_now::date
          or ( r.date = cairo_now::date
               and cairo_now::time >= l.close_time::time
               and (coalesce(l.open_time,'') = '' or l.open_time::time <= l.close_time::time) ) )
  on conflict (user_id, ref_id) where kind = 'task_missed' do nothing;
end $function$;

-- مشرف OPM لازم يقدر يرجّع بند (done=false) من دالة القرار
CREATE OR REPLACE FUNCTION public.guard_svc_items()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r text := public.my_role();
        keep text[] := array['done','done_at','done_by','done_by_name','done_shift'];
begin
  if auth.uid() is null or r in ('admin','opm') or current_setting('app.opm_decide', true) = '1' then return coalesce(new, old); end if;
  if tg_op in ('INSERT','DELETE') then raise exception 'إدارة القوائم للإدارة و OPM بس'; end if;
  if r is distinct from public.svc_role(new.service) then raise exception 'القائمة دي مش تبع دورك'; end if;
  if (to_jsonb(new) - keep) is distinct from (to_jsonb(old) - keep) then raise exception 'مسموح لدورك بالتعليم على البند بس'; end if;
  return new;
end $function$;

-- البنود اللي بتتقفل بتدخل العدّاد وبتتبلّغ لمشرف OPM
CREATE OR REPLACE FUNCTION public.tg_opm_sv_task_done()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_name text;
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    select name into v_name from public.task_lists where id = new.list_id;
    perform public.zw_notify_role(array['opm_sv'], 'مهمة مجدولة اتعتمدت — مستنية قرارك', coalesce(v_name,''), 'home', 'opm_review', new.id::text);
    perform public.opm_due_upsert('task', new.id::text, coalesce(v_name,''), 'مهمة مجدولة');
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.tg_opm_sv_pest_done()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    perform public.zw_notify_role(array['opm_sv'], 'مكافحة حشرات خلصت — مستنية اعتمادك', coalesce(new.unit_code,''), 'home', 'opm_review', new.id::text);
    perform public.opm_due_upsert('pest', new.id::text, 'مكافحة — ' || coalesce(new.unit_code,''), 'أعمال مكافحة');
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.tg_opm_sv_attendance()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if (select role from public.profiles where id = new.entered_by) = 'hk_admin' then
    perform public.zw_notify_role(array['opm_sv'], 'حضور اليوم محتاج تأكيدك', 'إداري HK سجّل أعداد الحضور — اتأكد إنها صح عشان تنزل فعليًا', 'home', 'opm_review', new.id::text);
    perform public.opm_due_upsert('attendance', new.id::text, 'حضور ' || new.date::text, 'أعداد حضور إداري HK');
  end if;
  return new;
end $function$;

-- دالة القرار: رفض إلزامي بسبب، رجوع المهمة دايمًا لو النهارده، أنواع جديدة (pest_sched / svc_item / waste)، وفحص العدّاد
CREATE OR REPLACE FUNCTION public.opm_sv_decide(p_kind text, p_ref text, p_decision text, p_note text DEFAULT NULL::text, p_photos jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid(); v_role text; v_name text;
  v_status text; v_date date; v_title text; v_return_to uuid;
  v_run record; v_list record; v_close time; v_open boolean := false;
  v_cairo timestamp := now() at time zone 'Africa/Cairo';
  v_row_id text; v_dt date; v_item record;
  v_id text := 'opr_' || substr(md5(random()::text || clock_timestamp()::text), 1, 12);
begin
  select role, full_name into v_role, v_name from public.profiles where id = v_uid and active is not false;
  if v_role is null or v_role not in ('opm_sv','admin','opm') then raise exception 'not allowed'; end if;
  if p_decision not in ('approve','reject') then raise exception 'bad decision'; end if;
  if p_decision = 'reject' and coalesce(btrim(p_note),'') = '' then raise exception 'reason required'; end if;
  -- عدّاد الـ30 دقيقة: بعد ما يخلص القرار للأدمن / OPM بس
  if v_role = 'opm_sv' and exists (select 1 from public.opm_due x where x.kind = p_kind and x.ref_id = p_ref and x.due_at <= now()) then
    raise exception 'الوقت خلص — القرار بقى للأدمن / OPM';
  end if;

  if p_kind = 'task' then
    select * into v_run from public.task_runs where id = p_ref; if not found then raise exception 'task not found'; end if;
    select * into v_list from public.task_lists where id = v_run.list_id;
    v_date := v_run.date; v_title := v_list.name; v_return_to := coalesce(v_run.verified_by, v_run.reviewed_by);
    if p_decision = 'approve' then v_status := 'approved';
    else
      -- مهمة النهارده بتترجّع دايمًا (حتى لو وقتها خلص) وبتتفتح +15 دقيقة من trigger التمديد؛ مهام الأيام اللي فاتت بتتقفل مرفوضة
      v_open := (v_run.date = v_cairo::date);
      if v_open then
        v_status := 'returned';
        perform set_config('app.opm_decide', '1', true);
        delete from public.task_run_items where run_id = p_ref;
        update public.task_runs set status = 'incomplete', supervisor_marked_done = false, supervisor_marked_done_at = null,
               review_status = 'rejected', review_note = 'مشرف OPM: ' || p_note, reviewed_by = v_uid,
               rework_count = coalesce(rework_count,0) + 1, completed_at = null where id = p_ref;
        if v_return_to is null then v_return_to := coalesce(v_run.assigned_to, v_run.marked_by); end if;
        if v_return_to is not null then
          insert into public.notifications (user_id, title, body, tab, kind, ref_id)
          values (v_return_to, 'مشرف OPM رفض مهمة — معاك 15 دقيقة زيادة لحل المشكلة', v_title || ' — ' || p_note, 'distribution', 'opm_return', p_ref);
        end if;
      else
        v_status := 'rejected';   -- window is over: closed as rejected, counted in the KPI
        perform public.zw_notify_role(array['admin','opm'], 'مهمة اتقفلت مرفوضة من مشرف OPM', v_title || ' (' || v_date || ') — ' || p_note, 'home', 'opm_rejected', p_ref);
      end if;
    end if;
  elsif p_kind = 'pest' then
    select scheduled_date, unit_code, assigned_supervisor_id into v_date, v_title, v_return_to from public.pest_control_requests where id = p_ref;
    if not found then raise exception 'request not found'; end if;
    v_title := 'مكافحة — ' || coalesce(v_title,'');
    if p_decision = 'approve' then v_status := 'approved'; else
      v_status := 'returned';
      update public.pest_control_requests set status = 'in_progress', notes = coalesce(notes,'') || E'\nمشرف OPM: ' || p_note where id = p_ref;
      if v_return_to is not null then insert into public.notifications (user_id, title, body, tab, kind, ref_id)
        values (v_return_to, 'مشرف OPM رجّع أعمال مكافحة', v_title || ' — ' || p_note, 'pest', 'opm_return', p_ref); end if;
    end if;
  elsif p_kind = 'facade_work' then
    select date, description, completed_by into v_date, v_title, v_return_to from public.facade_works where id = p_ref;
    if not found then raise exception 'work not found'; end if;
    v_title := 'واجهات — ' || coalesce(v_title,'');
    if p_decision = 'approve' then v_status := 'approved'; else
      v_status := 'returned';
      update public.facade_works set status = 'scheduled', completed_at = null where id = p_ref;
      if v_return_to is not null then insert into public.notifications (user_id, title, body, tab, kind, ref_id)
        values (v_return_to, 'مشرف OPM رجّع أعمال واجهات', v_title || ' — ' || p_note, 'facade', 'opm_return', p_ref); end if;
    end if;
  elsif p_kind = 'facade_order' then
    select scheduled_date, unit_code, assigned_supervisor_id into v_date, v_title, v_return_to from public.paid_service_orders where id = p_ref;
    if not found then raise exception 'order not found'; end if;
    v_title := 'واجهات (أوردر) — ' || coalesce(v_title,'');
    if p_decision = 'approve' then v_status := 'approved'; else
      v_status := 'returned';
      update public.paid_service_orders set status = 'in_progress' where id = p_ref;
      if v_return_to is not null then insert into public.notifications (user_id, title, body, tab, kind, ref_id)
        values (v_return_to, 'مشرف OPM رجّع أوردر واجهات', v_title || ' — ' || p_note, 'facade', 'opm_return', p_ref); end if;
    end if;
  elsif p_kind = 'attendance' then
    select date, coalesce(phase,'') , entered_by into v_date, v_title, v_return_to from public.attendance_records where id::text = p_ref;
    if not found then raise exception 'attendance record not found'; end if;
    v_title := 'حضور — ' || v_title;
    if p_decision = 'approve' then v_status := 'approved'; else
      v_status := 'returned';
      if v_return_to is not null then insert into public.notifications (user_id, title, body, tab, kind, ref_id)
        values (v_return_to, 'مشرف OPM: أعداد الحضور محتاجة مراجعة', v_title || ' — ' || p_note, 'attendance', 'opm_return', p_ref); end if;
    end if;
  elsif p_kind = 'pest_sched' then
    -- بند مكافحة يومي من جدول المكافحة؛ المرجع = row_id|التاريخ
    v_row_id := split_part(p_ref, '|', 1); v_dt := nullif(split_part(p_ref, '|', 2), '')::date;
    select d.done_by, r.task into v_return_to, v_title from public.pest_schedule_done d join public.pest_schedule_rows r on r.id = d.row_id where d.row_id = v_row_id and d.date = v_dt;
    if not found then raise exception 'item not found'; end if;
    v_date := v_dt; v_title := 'مكافحة (جدول) — ' || coalesce(v_title,'');
    if p_decision = 'approve' then v_status := 'approved'; else
      v_status := 'returned';
      delete from public.pest_schedule_done where row_id = v_row_id and date = v_dt;
      if v_return_to is not null then insert into public.notifications (user_id, title, body, tab, kind, ref_id)
        values (v_return_to, 'مشرف OPM رجّع بند مكافحة', v_title || ' — ' || p_note, 'pest', 'opm_return', p_ref); end if;
    end if;
  elsif p_kind = 'svc_item' then
    -- بند يومي (واجهات / مخلفات)؛ المرجع = id البند|التاريخ لأن البنود بتتعمل لها reset يومي
    v_row_id := split_part(p_ref, '|', 1); v_dt := nullif(split_part(p_ref, '|', 2), '')::date;
    select i.label, i.service, i.done, i.done_at, i.done_by, l.name as lname into v_item
      from public.svc_items i left join public.svc_lists l on l.id = i.list_id where i.id = v_row_id;
    if not found then raise exception 'item not found'; end if;
    v_date := v_dt; v_return_to := v_item.done_by;
    v_title := case v_item.service when 'pest' then 'مكافحة' when 'waste' then 'مخلفات' else 'واجهات' end || ' — ' || coalesce(v_item.lname,'') || ' · ' || coalesce(v_item.label,'');
    if p_decision = 'approve' then v_status := 'approved'; else
      v_status := 'returned';
      if v_item.done is true and (coalesce(v_item.done_at::timestamptz, now()) at time zone 'Africa/Cairo')::date = v_dt then
        perform set_config('app.skip_svc_log', '1', true);
        perform set_config('app.opm_decide', '1', true);
        update public.svc_items set done = false, done_at = null, done_by = null, done_by_name = null, done_shift = null where id = v_row_id;
      end if;
      if v_return_to is not null then insert into public.notifications (user_id, title, body, tab, kind, ref_id)
        values (v_return_to, 'مشرف OPM رجّع بند', v_title || ' — ' || p_note, case when v_item.service = 'facade' then 'facade' else v_item.service end, 'opm_return', p_ref); end if;
    end if;
  elsif p_kind = 'waste' then
    select date, description, assigned_supervisor_id into v_date, v_title, v_return_to from public.waste_removal_jobs where id = p_ref;
    if not found then raise exception 'job not found'; end if;
    v_title := 'رفع مخلفات — ' || coalesce(v_title,'');
    if p_decision = 'approve' then v_status := 'approved'; else
      v_status := 'returned';
      update public.waste_removal_jobs set status = 'scheduled', updated_at = now() where id = p_ref;
      if v_return_to is not null then insert into public.notifications (user_id, title, body, tab, kind, ref_id)
        values (v_return_to, 'مشرف OPM رجّع مهمة رفع مخلفات', v_title || ' — ' || p_note, 'waste', 'opm_return', p_ref); end if;
    end if;
  else
    raise exception 'unknown kind';
  end if;

  delete from public.opm_due where kind = p_kind and ref_id = p_ref;   -- القرار اتاخد: العدّاد يخلص

  insert into public.opm_reviews (id, kind, ref_id, date, status, note, photos, decided_by, decided_by_name)
  values (v_id, p_kind, p_ref, v_date, v_status, nullif(btrim(coalesce(p_note,'')),''), p_photos, v_uid, v_name);
  return jsonb_build_object('status', v_status);
end $function$;
