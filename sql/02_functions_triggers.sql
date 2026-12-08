-- =====================================================================
-- Silversands — الدوال (RPC) + الـ triggers
-- شغّله في Supabase → SQL Editor.
-- =====================================================================

set check_function_bodies = off;
create extension if not exists pgcrypto;
create extension if not exists "uuid-ossp";

-- ===================== FUNCTIONS =====================
CREATE OR REPLACE FUNCTION public.audit_cleanup()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  delete from public.audit_log where at < now() - interval '180 days';
end $function$
;

CREATE OR REPLACE FUNCTION public.audit_fmt(k text, v jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case
    when v is null or v = 'null'::jsonb then null
    when k = any (array['photo','payment_photo','contract_photo','status_photo','thumb','selfie_thumb','selfie_emb','scan_faces','emb','token'])
      then to_jsonb('[محجوب]'::text)
    when jsonb_typeof(v) = 'string' and length(v #>> '{}') > 200 then to_jsonb(left(v #>> '{}', 200) || '…')
    when jsonb_typeof(v) in ('object','array') then to_jsonb(left(v::text, 200))
    else v end
$function$
;

CREATE OR REPLACE FUNCTION public.audit_label(tbl text, j jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare lb text; ptab text; pid text;
begin
  case tbl
    when 'delivery_units' then lb := j->>'unit_code';
    when 'side_service_units' then lb := j->>'unit_code';
    when 'pest_control_requests' then lb := j->>'unit_code';
    when 'complaints' then lb := j->>'unit_code';
    when 'paid_service_orders' then lb := coalesce(nullif(j->>'unit_code',''), j->>'client_info');
    when 'unit_notes' then
      select unit_code into lb from public.delivery_units where id = j->>'delivery_unit_id';
      ptab := 'delivery_units'; pid := j->>'delivery_unit_id';
    when 'task_runs' then
      select name into lb from public.task_lists where id = j->>'list_id';
      lb := coalesce(lb,'') || ' — ' || coalesce(j->>'date','');
    when 'task_run_items' then
      select tl.name || ' ← ' || ti.name into lb
        from public.task_items ti join public.task_lists tl on tl.id = ti.list_id where ti.id = j->>'item_id';
      ptab := 'task_runs'; pid := j->>'run_id';
    when 'task_lists' then lb := j->>'name';
    when 'task_items' then lb := j->>'name';
    when 'svc_items' then lb := j->>'label';
    when 'svc_lists' then lb := j->>'name';
    when 'pest_schedule_done' then
      select task into lb from public.pest_schedule_rows where id = j->>'row_id';
      lb := coalesce(lb,'') || ' — ' || coalesce(j->>'date','');
    when 'pest_schedule_rows' then lb := j->>'task';
    when 'attendance_records' then lb := coalesce(j->>'phase','') || ' · ' || coalesce(j->>'shift','') || ' · ' || coalesce(j->>'date','');
    when 'attendance_edit_requests' then lb := j->>'requester_name';
    when 'daily_presence' then
      select full_name into lb from public.profiles where id = (j->>'user_id')::uuid;
      lb := coalesce(lb, j->>'actual_name','') || ' — ' || coalesce(j->>'date','');
    when 'urgent_tasks' then lb := j->>'title';
    when 'emergency_alerts' then lb := coalesce(j->>'type','') || ' ' || coalesce(j->>'location','');
    when 'client_violations' then lb := trim(coalesce(j->>'building','') || ' ' || coalesce(j->>'apartment',''));
    when 'suppliers' then lb := j->>'name';
    when 'supplier_kpi' then
      select name into lb from public.suppliers where id = j->>'supplier_id';
      lb := coalesce(lb,'') || ' — ' || coalesce(j->>'month','');
    when 'supplier_invoices' then
      select name into lb from public.suppliers where id = j->>'supplier_id';
      lb := coalesce(lb,'') || ' — ' || coalesce(j->>'invoice_date','');
    when 'card_handover' then lb := j->>'holder_name';
    when 'user_qr_tokens' then
      select full_name into lb from public.profiles where id = (j->>'user_id')::uuid;
    when 'profiles' then lb := coalesce(j->>'full_name', j->>'email');
    when 'verify_sessions' then lb := j->>'date';
    when 'verify_checks' then lb := j->>'supervisor_name';
    when 'manpower_settings' then lb := j->>'key';
    when 'hk_zone_assignments' then lb := coalesce(j->>'date','') || ' · ' || coalesce(j->>'shift','');
    when 'hk_supervisor_assignments' then lb := coalesce(j->>'date','') || ' · ' || coalesce(j->>'shift','');
    when 'hk_worker_counts' then lb := j->>'date';
    when 'hk_labor_distribution' then lb := coalesce(j->>'place','') || ' — ' || coalesce(j->>'date','');
    else lb := coalesce(j->>'name', j->>'title', j->>'id');
  end case;
  return jsonb_build_object('label', lb, 'ptab', ptab, 'pid', pid);
exception when others then
  return jsonb_build_object('label', coalesce(j->>'name', j->>'title', j->>'id'));
end $function$
;

CREATE OR REPLACE FUNCTION public.audit_role()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select role from public.profiles where id = auth.uid()
$function$
;

CREATE OR REPLACE FUNCTION public.audit_row()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  jn jsonb; jo jsonb; j jsonb; k text; v jsonb; ch jsonb := '{}'::jsonb; lb jsonb; rid text;
  v_uid uuid := auth.uid(); v_name text; v_role text;
  skip text[] := array['created_at','updated_at','last_used_at','selfie_lat','selfie_lng','scan_lat','scan_lng'];
begin
  begin
    if TG_OP = 'INSERT' then j := to_jsonb(NEW);
    elsif TG_OP = 'DELETE' then j := to_jsonb(OLD);
    else jn := to_jsonb(NEW); jo := to_jsonb(OLD); j := jn; end if;

    if TG_OP = 'UPDATE' then
      for k, v in select * from jsonb_each(jn) loop
        if k <> all (skip) and v is distinct from (jo -> k) then
          ch := ch || jsonb_build_object(k, jsonb_build_object('o', public.audit_fmt(k, jo -> k), 'n', public.audit_fmt(k, v)));
        end if;
      end loop;
      if ch = '{}'::jsonb then return null; end if;   -- تغيير في أعمدة تقنية بس: مش بنسجله
    else
      for k, v in select * from jsonb_each(j) loop
        if k <> all (skip) and v <> 'null'::jsonb then
          ch := ch || jsonb_build_object(k, jsonb_build_object(case when TG_OP = 'INSERT' then 'n' else 'o' end, public.audit_fmt(k, v)));
        end if;
      end loop;
    end if;

    rid := coalesce(
      j->>'id',
      case when j ? 'run_id' then (j->>'run_id') || '/' || (j->>'item_id')
           when j ? 'row_id' then (j->>'row_id') || '/' || (j->>'date')
           when j ? 'key' then j->>'key'
           when j ? 'user_id' and TG_TABLE_NAME in ('card_handover','user_qr_tokens') then j->>'user_id'
           when j ? 'unit_code' then j->>'unit_code' end,
      '?');
    lb := public.audit_label(TG_TABLE_NAME, j);

    if v_uid is not null then
      select full_name, role into v_name, v_role from public.profiles where id = v_uid;
    else
      v_name := 'النظام'; v_role := 'system';
    end if;

    insert into public.audit_log (user_id, user_name, user_role, table_name, row_id, row_label, action, changes, parent_table, parent_id)
    values (v_uid, v_name, v_role, TG_TABLE_NAME, rid, lb->>'label', lower(TG_OP), ch, lb->>'ptab', lb->>'pid');
  exception when others then
    null;   -- السجل عمره ما يوقّف عملية حقيقية
  end;
  return null;
end $function$
;

CREATE OR REPLACE FUNCTION public.cancel_facade_tower_completion(p_list_id text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if public.my_role() not in ('admin','opm') then
    raise exception 'not allowed';
  end if;
  update public.svc_lists
     set completed_at = null, completed_by = null
   where id = p_list_id and service = 'facade';
end;
$function$
;

CREATE OR REPLACE FUNCTION public.complete_facade_tower(p_list_id text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if public.my_role() not in ('admin','opm','facade_sv') then
    raise exception 'not allowed';
  end if;
  update public.svc_lists
     set completed_at = now(), completed_by = auth.uid()
   where id = p_list_id and service = 'facade' and completed_at is null;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.enforce_assign_window()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare sh text; t time;
begin
  if auth.uid() is null or public.my_role() in ('admin','opm') then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then sh := coalesce(old.shift, 'morning'); else sh := coalesce(new.shift, 'morning'); end if;
  t := (now() at time zone 'Africa/Cairo')::time;
  if sh = 'morning' and t >= time '08:00' and t < time '10:00' then return coalesce(new, old);
  elsif sh = 'evening' and t >= time '15:00' and t < time '17:00' then return coalesce(new, old);
  end if;
  raise exception 'التوزيع للوردية % مقفول دلوقتي', case when sh = 'morning' then 'الصباحية' else 'المسائية' end;
end $function$
;

CREATE OR REPLACE FUNCTION public.enforce_presence_window()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare sh text; t time;
begin
  if auth.uid() is null or public.my_role() in ('admin','opm') then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then sh := coalesce(old.shift, 'morning'); else sh := coalesce(new.shift, 'morning'); end if;
  t := (now() at time zone 'Africa/Cairo')::time;
  if sh = 'morning' and t >= time '08:00' and t < time '10:00' then return coalesce(new, old);
  elsif sh = 'evening' and t >= time '15:00' and t < time '17:00' then return coalesce(new, old);
  end if;
  raise exception 'تسجيل حضور الوردية % مقفول دلوقتي', case when sh = 'morning' then 'الصباحية' else 'المسائية' end;
end $function$
;

CREATE OR REPLACE FUNCTION public.face_dist(a jsonb, b jsonb)
 RETURNS double precision
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select sqrt(sum(power(x.v::float8 - y.v::float8, 2)))
  from jsonb_array_elements_text(a) with ordinality as x(v, i)
  join jsonb_array_elements_text(b) with ordinality as y(v, i) on x.i = y.i
$function$
;

CREATE OR REPLACE FUNCTION public.geo_dist_m(lat1 double precision, lng1 double precision, lat2 double precision, lng2 double precision)
 RETURNS double precision
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select 2 * 6371000 * asin(sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2) +
    cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)))
$function$
;

CREATE OR REPLACE FUNCTION public.guard_attendance_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if auth.uid() is not null and public.my_role() = 'hk_manager' then
    raise exception 'مدير الموقع للعرض فقط في الحضور';
  end if;
  return new;
end $function$
;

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
  select * into l from public.task_lists where id = new.list_id;
  if l.id is null or coalesce(l.close_time,'') = '' then return new; end if;
  is_closed := new.date < cairo_now::date
    or ( new.date = cairo_now::date and cairo_now::time >= l.close_time::time
         and (coalesce(l.open_time,'') = '' or l.open_time::time <= l.close_time::time) );
  if is_closed then
    raise exception 'المهمة اتقفلت بعد الوقت — الأدمن / OPM بس اللي يقدر يعتمدها';
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.guard_delivery_writes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if auth.uid() is null or public.my_role() in ('admin','opm') then return coalesce(new, old); end if;
  if tg_op = 'UPDATE' and public.my_role() = 'supervisor' then return new; end if;
  raise exception 'غير مسموح بتعديل وحدات التسليمات لدورك';
end $function$
;

CREATE OR REPLACE FUNCTION public.guard_profile_self_edit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if auth.uid() is null or public.my_role() in ('admin','opm') then return new; end if;
  if new.full_name is distinct from old.full_name or new.role is distinct from old.role or new.active is distinct from old.active then
    raise exception 'تعديل الاسم أو الدور للإدارة و OPM بس';
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.guard_svc_items()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r text := public.my_role();
        keep text[] := array['done','done_at','done_by','done_by_name','done_shift'];
begin
  if auth.uid() is null or r in ('admin','opm') then return coalesce(new, old); end if;
  if tg_op in ('INSERT','DELETE') then raise exception 'إدارة القوائم للإدارة و OPM بس'; end if;
  if r is distinct from public.svc_role(new.service) then raise exception 'القائمة دي مش تبع دورك'; end if;
  if (to_jsonb(new) - keep) is distinct from (to_jsonb(old) - keep) then raise exception 'مسموح لدورك بالتعليم على البند بس'; end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.guard_svc_sv_writes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r text := public.my_role(); allowed text[];
begin
  if auth.uid() is null or r is null or r not in ('facade_sv','pest_sv','waste_sv') then return coalesce(new, old); end if;
  if tg_op in ('INSERT','DELETE') then raise exception 'غير مسموح بالإضافة أو الحذف لدورك'; end if;
  allowed := case tg_table_name
    when 'facade_works'       then array['status','photo','completed_by','completed_at','updated_at','has_photo','has_pay_photo','has_contract']
    when 'waste_removal_jobs' then array['status','reason','updated_at','has_photo','has_pay_photo','has_contract']
    else                           array['status','postpone_reason','updated_at','has_photo','has_pay_photo','has_contract']
  end;
  if (to_jsonb(new) - allowed) is distinct from (to_jsonb(old) - allowed) then
    raise exception 'مسموح لدورك بتغيير الحالة فقط';
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.guard_task_defs()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if auth.uid() is null or public.my_role() in ('admin','opm') then return coalesce(new, old); end if;
  raise exception 'إضافة أو تعديل أو حذف المهام المجدولة للإدارة و OPM بس';
end $function$
;

CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.profiles (id, email, full_name, role)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data->>'full_name', new.email),
    -- أول مستخدم يتسجل يبقى إدارة تلقائيًا، والباقي "مشرف" لحد ما الإدارة تغيّر دوره
    case when (select count(*) from public.profiles) = 0 then 'admin' else 'supervisor' end
  );
  return new;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.is_admin()
 RETURNS boolean
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(my_role() in ('admin','opm'), false);
$function$
;

CREATE OR REPLACE FUNCTION public.is_admin_or_opm()
 RETURNS boolean
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(my_role() in ('admin','opm'), false);
$function$
;

CREATE OR REPLACE FUNCTION public.is_admin_or_opm_or_dispatcher()
 RETURNS boolean
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(my_role() in ('admin','opm','fm_dispatcher'), false);
$function$
;

CREATE OR REPLACE FUNCTION public.log_login(p_method text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u uuid := auth.uid(); nm text; rl text; last_ts timestamptz; ts timestamp; rlabel text;
begin
  if u is null then return; end if;
  select max(created_at) into last_ts from public.login_events where user_id = u;
  insert into public.login_events (user_id, method) values (u, p_method);
  if last_ts is not null and last_ts > now() - interval '5 minutes' then return; end if;
  select full_name, role into nm, rl from public.profiles where id = u;
  rlabel := case rl
    when 'admin' then 'الإدارة' when 'opm' then 'مسئول OPM' when 'fm_dispatcher' then 'OPM Dispatcher'
    when 'supervisor' then 'مشرف HK' when 'hk_manager' then 'مدير HK' when 'hk_admin' then 'إداري HK'
    when 'hk_senior_supervisor' then 'مشرف أول HK'
    when 'facade_sv' then 'Facade Cleaning SV' when 'pest_sv' then 'Pest Control SV' when 'waste_sv' then 'Waste Removal SV'
    else coalesce(rl,'') end;
  ts := now() at time zone 'Africa/Cairo';
  perform public.notify_users(
    public.uids_by_role(array['admin']),
    'تسجيل دخول',
    coalesce(nm,'مستخدم') || ' (' || rlabel || ') دخل النظام '
      || case p_method when 'qr' then 'بالـ QR' else 'بالباسورد' end
      || ' · ' || to_char(ts, 'FMHH12:MI') || case when extract(hour from ts) < 12 then ' ص' else ' م' end,
    'users', 'login', null::text);
exception when others then
  raise warning 'log_login: %', sqlerrm;
end $function$
;

CREATE OR REPLACE FUNCTION public.log_svc_item_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l record;
  d date;
begin
  if current_setting('app.skip_svc_log', true) = '1' then
    return new;
  end if;

  select service, name into l from public.svc_lists where id = new.list_id;
  if coalesce(l.service, new.service) is distinct from 'waste' then
    return new;
  end if;

  if new.done is true and coalesce(old.done, false) is not true then
    d := (coalesce(new.done_at::timestamptz, now()) at time zone 'Africa/Cairo')::date;
    insert into public.svc_item_log
      (log_date, service, list_id, list_name, item_id, label, done_at, done_by, done_by_name, done_shift)
    values
      (d, 'waste', new.list_id::text, l.name, new.id::text, new.label,
       coalesce(new.done_at::timestamptz, now()), new.done_by::text, new.done_by_name, new.done_shift);
  elsif coalesce(new.done, false) is not true and old.done is true then
    delete from public.svc_item_log
     where item_id = old.id::text
       and log_date = (coalesce(old.done_at::timestamptz, now()) at time zone 'Africa/Cairo')::date;
  end if;

  return new;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.mod_req_approve(p_id text, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.modification_requests; v_date date; v_sid text;
  v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if coalesce(public.mr_role(),'') not in ('admin','opm') then raise exception 'غير مسموح'; end if;
  select * into r from public.modification_requests where id = p_id for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  if r.status not in ('pending','waitlist') then raise exception 'الطلب ده اتقرر فيه قبل كده'; end if;
  v_date := coalesce(p_date, r.req_date);
  if v_date < v_today then raise exception 'التاريخ فات'; end if;
  perform pg_advisory_xact_lock(hashtext('modreq' || v_date::text));
  if exists (select 1 from public.modification_requests where req_date = v_date and status in ('pending','approved') and id <> r.id)
     or exists (select 1 from public.side_service_units where service_type = 'modifications' and date = v_date and status not in ('postponed','cancelled')) then
    raise exception 'اليوم ده محجوز بأوردر تاني — اختار يوم تاني';
  end if;
  update public.modification_requests set req_date = v_date where id = r.id;
  select * into r from public.modification_requests where id = p_id;
  v_sid := 'ss_' || substr(md5(random()::text || clock_timestamp()::text), 1, 12);
  insert into public.side_service_units (id, service_type, unit_code, date, status, notes, created_by)
  values (v_sid, 'modifications', r.unit_code, v_date, 'scheduled', public.mr_build_notes(r), auth.uid());
  update public.modification_requests
     set status = 'approved', side_unit_id = v_sid, decided_by = auth.uid(), decided_at = now(), title = r.unit_code || ' — ' || v_date::text
   where id = r.id;
  return jsonb_build_object('ok', true, 'side_unit_id', v_sid, 'date', v_date);
end $function$
;

CREATE OR REPLACE FUNCTION public.mod_req_cancel(p_id text, p_reason text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.modification_requests;
begin
  if coalesce(public.mr_role(),'') not in ('admin','opm') then raise exception 'غير مسموح'; end if;
  select * into r from public.modification_requests where id = p_id for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  if r.status not in ('pending','waitlist','approved') then raise exception 'الطلب ده اتقفل قبل كده'; end if;
  update public.modification_requests
     set status = 'cancelled', reject_reason = nullif(left(btrim(coalesce(p_reason,'')), 300), ''),
         edit_payload = null, decided_by = auth.uid(), decided_at = now()
   where id = p_id;
  if r.side_unit_id is not null then
    update public.side_service_units set status = 'cancelled', updated_at = now() where id = r.side_unit_id;
  end if;
  return jsonb_build_object('ok', true);
end $function$
;

CREATE OR REPLACE FUNCTION public.mod_req_delete(p_id text, p_delete_unit boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.modification_requests;
begin
  if coalesce(public.mr_role(),'') not in ('admin','opm') then raise exception 'غير مسموح'; end if;
  select * into r from public.modification_requests where id = p_id for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  delete from public.modification_requests where id = p_id;
  if r.side_unit_id is not null and p_delete_unit then
    delete from public.side_service_units where id = r.side_unit_id;
  end if;
  return jsonb_build_object('ok', true);
end $function$
;

CREATE OR REPLACE FUNCTION public.mod_req_edit_accept(p_id text, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r public.modification_requests; e jsonb; v_date date; u public.side_service_units;
  v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if coalesce(public.mr_role(),'') not in ('admin','opm') then raise exception 'غير مسموح'; end if;
  select * into r from public.modification_requests where id = p_id for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  e := r.edit_data;
  if e is null then raise exception 'مفيش طلب تعديل على الطلب ده'; end if;
  v_date := coalesce(p_date, (e->>'date')::date);
  if v_date < v_today then raise exception 'التاريخ فات'; end if;
  perform pg_advisory_xact_lock(hashtext('modreq' || v_date::text));
  if v_date <> r.req_date and public.mr_day_taken(v_date, r.id) then raise exception 'اليوم ده محجوز بأوردر تاني — اختار يوم تاني'; end if;
  if r.side_unit_id is not null then
    select * into u from public.side_service_units where id = r.side_unit_id for update;
    if found and u.status in ('in_progress','completed','cancelled') then raise exception 'الأوردر بدأ تنفيذه أو اتقفل'; end if;
  end if;
  update public.modification_requests
     set req_date = v_date, unit_code = e->>'unit', requester_name = e->>'name', want_text = e->>'want',
         key_bring = nullif(e->>'key_bring','')::boolean, extra_notes = e->>'note', preferred_time = e->>'time',
         title = (e->>'unit') || ' — ' || v_date::text, edit_data = null, edit_at = null
   where id = r.id;
  -- بيحل مكان القديم بنفس رقم الطلب
  if r.side_unit_id is not null then
    update public.side_service_units
       set unit_code = e->>'unit', date = v_date, updated_at = now(),
           notes = public.mr_notes(r.ref_no, e->>'name', r.phone, e->>'want', nullif(e->>'key_bring','')::boolean, e->>'time', e->>'note', u.status = 'pending_review')
     where id = r.side_unit_id;
  end if;
  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  select p.id, 'تم قبول تعديل الطلب #' || r.ref_no, (e->>'unit') || ' · ' || v_date::text, 'sideservices', 'mod_request_edit', r.id
    from public.profiles p where p.role in ('admin','opm') and coalesce(p.active, true) and p.id <> auth.uid();
  return jsonb_build_object('ok', true, 'date', v_date);
end $function$
;

CREATE OR REPLACE FUNCTION public.mod_req_edit_decide(p_id text, p_approve boolean, p_note text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.modification_requests; pl jsonb; v_date date; v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if coalesce(public.mr_role(),'') not in ('admin','opm') then raise exception 'غير مسموح'; end if;
  select * into r from public.modification_requests where id = p_id for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  pl := r.edit_payload;
  if pl is null then raise exception 'مفيش طلب تعديل على الطلب ده'; end if;
  if p_approve then
    v_date := (pl->>'date')::date;
    if v_date < v_today then raise exception 'التاريخ فات'; end if;
    if v_date <> r.req_date then
      perform pg_advisory_xact_lock(hashtext('modreq' || v_date::text));
      if exists (select 1 from public.modification_requests where req_date = v_date and status in ('pending','approved') and id <> r.id)
         or exists (select 1 from public.side_service_units where service_type = 'modifications' and date = v_date and status not in ('postponed','cancelled') and id is distinct from r.side_unit_id) then
        raise exception 'اليوم المطلوب في التعديل محجوز — ارفض التعديل أو اتفق مع العميل على يوم تاني';
      end if;
    end if;
    update public.modification_requests
       set req_date = v_date, unit_code = pl->>'unit', requester_name = pl->>'name', want_text = pl->>'want',
           key_bring = nullif(pl->>'key_bring','')::boolean, preferred_time = nullif(pl->>'time',''), extra_notes = nullif(pl->>'note',''),
           title = (pl->>'unit') || ' — ' || v_date::text,
           edit_payload = null, edit_result = 'approved', edit_result_note = nullif(left(btrim(coalesce(p_note,'')), 300), '')
     where id = r.id;
    select * into r from public.modification_requests where id = p_id;
    if r.status = 'approved' and r.side_unit_id is not null then
      update public.side_service_units set unit_code = r.unit_code, date = r.req_date, notes = public.mr_build_notes(r), updated_at = now() where id = r.side_unit_id;
    end if;
  else
    update public.modification_requests
       set edit_payload = null, edit_result = 'rejected', edit_result_note = nullif(left(btrim(coalesce(p_note,'')), 300), '')
     where id = r.id;
  end if;
  return jsonb_build_object('ok', true);
end $function$
;

CREATE OR REPLACE FUNCTION public.mod_req_edit_reject(p_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if coalesce(public.mr_role(),'') not in ('admin','opm') then raise exception 'غير مسموح'; end if;
  update public.modification_requests set edit_data = null, edit_at = null where id = p_id and edit_data is not null;
  return jsonb_build_object('ok', true);
end $function$
;

CREATE OR REPLACE FUNCTION public.mod_req_reject(p_id text, p_reason text DEFAULT ''::text, p_suggested date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.modification_requests; v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if coalesce(public.mr_role(),'') not in ('admin','opm') then raise exception 'غير مسموح'; end if;
  select * into r from public.modification_requests where id = p_id for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  if r.status not in ('pending','waitlist') then raise exception 'الطلب ده اتقرر فيه قبل كده'; end if;
  if p_suggested is not null and p_suggested <= v_today then raise exception 'الميعاد المقترح لازم يكون من بكرة'; end if;
  update public.modification_requests
     set status = 'rejected', reject_reason = nullif(left(btrim(coalesce(p_reason,'')), 300), ''),
         suggested_date = p_suggested, decided_by = auth.uid(), decided_at = now()
   where id = p_id;
  return jsonb_build_object('ok', true);
end $function$
;

CREATE OR REPLACE FUNCTION public.mod_req_update(p_id text, p_date date, p_unit text, p_name text, p_phone text, p_want text, p_key_bring boolean, p_time text, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.modification_requests; v_phone text; v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if coalesce(public.mr_role(),'') not in ('admin','opm') then raise exception 'غير مسموح'; end if;
  select * into r from public.modification_requests where id = p_id for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  if r.status not in ('pending','waitlist','approved') then raise exception 'مينفعش تعدّل طلب مرفوض أو ملغي'; end if;
  if length(btrim(coalesce(p_unit,''))) < 2 then raise exception 'اكتب كود الوحدة'; end if;
  if length(btrim(coalesce(p_name,''))) < 2 then raise exception 'اكتب الاسم'; end if;
  v_phone := public.mr_norm_phone(p_phone);
  if length(v_phone) < 10 or length(v_phone) > 15 then raise exception 'رقم الواتس مش مظبوط'; end if;
  if p_date is null or p_date < v_today then raise exception 'التاريخ فات'; end if;
  if p_date <> r.req_date then
    perform pg_advisory_xact_lock(hashtext('modreq' || p_date::text));
    if exists (select 1 from public.modification_requests where req_date = p_date and status in ('pending','approved') and id <> r.id)
       or exists (select 1 from public.side_service_units where service_type = 'modifications' and date = p_date and status not in ('postponed','cancelled') and id is distinct from r.side_unit_id) then
      raise exception 'اليوم ده محجوز بأوردر تاني — اختار يوم تاني';
    end if;
  end if;
  update public.modification_requests
     set req_date = p_date, unit_code = btrim(p_unit), requester_name = btrim(p_name), phone = v_phone,
         want_text = nullif(btrim(coalesce(p_want,'')),''), key_bring = p_key_bring,
         preferred_time = nullif(btrim(coalesce(p_time,'')),''), extra_notes = nullif(btrim(coalesce(p_note,'')),''),
         title = btrim(p_unit) || ' — ' || p_date::text
   where id = p_id;
  if r.status = 'approved' and r.side_unit_id is not null then
    select * into r from public.modification_requests where id = p_id;
    update public.side_service_units set unit_code = r.unit_code, date = r.req_date, notes = public.mr_build_notes(r), updated_at = now() where id = r.side_unit_id;
  end if;
  return jsonb_build_object('ok', true);
end $function$
;

CREATE OR REPLACE FUNCTION public.mr_build_notes(r modification_requests)
 RETURNS text
 LANGUAGE plpgsql
 STABLE
AS $function$
declare v_lbl text;
begin
  v_lbl := array_to_string(array(select case w when 'modification' then 'تعديل' when 'painting' then 'دهان' when 'plumbing' then 'سباكة'
            when 'installations' then 'تركيبات' when 'electrical' then 'كهرباء' when 'carpentry' then 'نجارة' else 'أخرى' end from unnest(r.works) w), '، ');
  return 'طلب خارجي #' || r.ref_no || ' — ' || r.requester_name || ' — واتس: ' || r.phone
      || coalesce(' — الخدمة المطلوبة: ' || r.want_text, '')
      || case when r.key_bring is true then ' — المفتاح: هيجيبه' when r.key_bring is false then ' — المفتاح: مش هيجيبه' else '' end
      || case when r.has_works then ' — أعمال متبقية: ' || coalesce(nullif(v_lbl,''), 'محدد في الملاحظة') else '' end
      || coalesce(' — الميعاد المطلوب: ' || r.preferred_time, '')
      || coalesce(' — ملاحظات: ' || coalesce(r.extra_notes, r.works_note), '');
end $function$
;

CREATE OR REPLACE FUNCTION public.mr_day_taken(p_date date, p_except_req text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (select 1 from public.modification_requests
                  where req_date = p_date and status in ('pending','approved') and id is distinct from p_except_req)
      or exists (select 1 from public.side_service_units u
                  where u.service_type = 'modifications' and u.date = p_date and u.status not in ('postponed','cancelled')
                    and not exists (select 1 from public.modification_requests m where m.side_unit_id = u.id and m.id = p_except_req))
$function$
;

CREATE OR REPLACE FUNCTION public.mr_new_id(p text)
 RETURNS text
 LANGUAGE sql
AS $function$ select p || substr(md5(random()::text || clock_timestamp()::text), 1, 12) $function$
;

CREATE OR REPLACE FUNCTION public.mr_norm_phone(p text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when d like '00%' then substr(d, 3) when d ~ '^01\d{9}$' then '2' || d else d end
  from (select regexp_replace(coalesce(p,''), '\D', '', 'g') as d) x
$function$
;

CREATE OR REPLACE FUNCTION public.mr_notes(p_ref bigint, p_name text, p_phone text, p_want text, p_key boolean, p_time text, p_note text, p_review boolean)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when p_review then '⏳ قيد المراجعة — ' else '' end
      || 'طلب خارجي #' || p_ref || ' — ' || p_name || ' — واتس: ' || p_phone
      || coalesce(' — الخدمة المطلوبة: ' || nullif(p_want,''), '')
      || case when p_key is true then ' — المفتاح: هيجيبه' when p_key is false then ' — المفتاح: مش هيجيبه ⚠' else '' end
      || coalesce(' — الميعاد المطلوب: ' || nullif(p_time,''), '')
      || coalesce(' — ملاحظات: ' || nullif(p_note,''), '')
$function$
;

CREATE OR REPLACE FUNCTION public.mr_role()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select role from public.profiles where id = auth.uid()
$function$
;

CREATE OR REPLACE FUNCTION public.mr_sync_from_unit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if tg_op = 'DELETE' then
    update public.modification_requests set status = 'cancelled', decided_at = now(), edit_payload = null
     where side_unit_id = old.id and status = 'approved';
    return old;
  end if;
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    update public.modification_requests set status = 'cancelled', decided_at = now(), edit_payload = null
     where side_unit_id = new.id and status = 'approved';
  elsif new.date is distinct from old.date or new.unit_code is distinct from old.unit_code then
    update public.modification_requests set req_date = new.date, unit_code = new.unit_code, title = new.unit_code || ' — ' || new.date::text
     where side_unit_id = new.id and status = 'approved';
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.mr_sync_unit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if TG_OP = 'DELETE' then
    update public.modification_requests set status = 'cancelled', side_unit_id = null, cancel_reason = coalesce(cancel_reason, 'اتحذف من الأوردرات')
     where side_unit_id = OLD.id and status in ('pending','approved');
    return OLD;
  end if;
  if NEW.status = 'cancelled' and OLD.status is distinct from 'cancelled' then
    update public.modification_requests set status = 'cancelled', cancel_reason = coalesce(cancel_reason, 'اتلغى من الأوردرات')
     where side_unit_id = NEW.id and status in ('pending','approved','waitlist');
  elsif NEW.status = 'scheduled' and OLD.status = 'pending_review' then
    update public.modification_requests set status = 'approved', decided_at = coalesce(decided_at, now()), decided_by = coalesce(decided_by, auth.uid())
     where side_unit_id = NEW.id and status = 'pending';
  end if;
  return NEW;
end $function$
;

CREATE OR REPLACE FUNCTION public.my_role()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ select role from public.profiles where id = auth.uid() $function$
;

CREATE OR REPLACE FUNCTION public.notify_double_shift()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare nm text; rl text;
begin
  if new.present is not true then return new; end if;
  if not exists (
    select 1 from public.daily_presence d
    where d.user_id = new.user_id and d.date = new.date and d.present is true
      and d.shift is distinct from new.shift and d.id <> new.id
  ) then return new; end if;

  select full_name, role into nm, rl from public.profiles where id = new.user_id;

  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  select p.id,
         '⏱️ دوبل شيفت',
         coalesce(nm,'مشرف') || case rl when 'hk_senior_supervisor' then ' (مشرف أول)' else ' (مشرف)' end
           || ' اتسجّل حاضر في الصباحية والمسائية النهارده',
         'distribution', 'double_shift', new.date::text || '_' || new.user_id::text
  from public.profiles p
  where p.role in ('admin','opm') and coalesce(p.active, true)
  on conflict (user_id, ref_id) where kind = 'double_shift' do nothing;

  return new;
end $function$
;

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
    and coalesce(l.close_time,'') <> ''
    and r.date >= cairo_now::date - 1
    and ( r.date < cairo_now::date
          or ( r.date = cairo_now::date
               and cairo_now::time >= l.close_time::time
               and (coalesce(l.open_time,'') = '' or l.open_time::time <= l.close_time::time) ) )
  on conflict (user_id, ref_id) where kind = 'task_missed' do nothing;
end $function$
;

CREATE OR REPLACE FUNCTION public.notify_users(p_users uuid[], p_title text, p_body text, p_tab text, p_kind text, p_ref text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  select distinct u, p_title, p_body, p_tab, p_kind, p_ref
  from unnest(p_users) as u
  where u is not null and u is distinct from auth.uid();
end $function$
;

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
  v_id text := 'opr_' || substr(md5(random()::text || clock_timestamp()::text), 1, 12);
begin
  select role, full_name into v_role, v_name from public.profiles where id = v_uid and active is not false;
  if v_role is null or v_role not in ('opm_sv','admin','opm') then raise exception 'not allowed'; end if;
  if p_decision not in ('approve','reject') then raise exception 'bad decision'; end if;
  if p_decision = 'reject' and coalesce(btrim(p_note),'') = '' then raise exception 'reason required'; end if;

  if p_kind = 'task' then
    select * into v_run from public.task_runs where id = p_ref; if not found then raise exception 'task not found'; end if;
    select * into v_list from public.task_lists where id = v_run.list_id;
    v_date := v_run.date; v_title := v_list.name; v_return_to := coalesce(v_run.verified_by, v_run.reviewed_by);
    if p_decision = 'approve' then v_status := 'approved';
    else
      -- time left in the task window? (only meaningful for today's run)
      begin v_close := nullif(v_list.close_time,'')::time; exception when others then v_close := null; end;
      v_open := (v_run.date = v_cairo::date) and (v_close is null or v_cairo::time < v_close);
      if v_open then
        v_status := 'returned';
        delete from public.task_run_items where run_id = p_ref;
        update public.task_runs set status = 'incomplete', supervisor_marked_done = false, supervisor_marked_done_at = null,
               review_status = 'rejected', review_note = 'مشرف OPM: ' || p_note, reviewed_by = v_uid,
               rework_count = coalesce(rework_count,0) + 1, completed_at = null where id = p_ref;
        if v_return_to is not null then
          insert into public.notifications (user_id, title, body, tab, kind, ref_id)
          values (v_return_to, 'مشرف OPM رجّع مهمة', v_title || ' — ' || p_note, 'distribution', 'opm_return', p_ref);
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
  else
    raise exception 'unknown kind';
  end if;

  insert into public.opm_reviews (id, kind, ref_id, date, status, note, photos, decided_by, decided_by_name)
  values (v_id, p_kind, p_ref, v_date, v_status, nullif(btrim(coalesce(p_note,'')),''), p_photos, v_uid, v_name);
  return jsonb_build_object('status', v_status);
end $function$
;

CREATE OR REPLACE FUNCTION public.order_set_csat(p_id text, p_scores integer[], p_comment text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_role text; v_status text; v_avg numeric; i int;
begin
  select role into v_role from public.profiles where id = auth.uid() and active is not false;
  if v_role is null or v_role not in ('admin','opm') then raise exception 'only admin / OPM can set CSAT'; end if;
  if p_scores is null or array_length(p_scores,1) is distinct from 6 then raise exception 'six scores are required'; end if;
  for i in 1..6 loop if p_scores[i] is null or p_scores[i] < 1 or p_scores[i] > 5 then raise exception 'each score must be 1..5'; end if; end loop;
  select status into v_status from public.paid_service_orders where id = p_id;
  if not found then raise exception 'order not found'; end if;
  if v_status is distinct from 'completed' then raise exception 'CSAT is only for completed orders'; end if;
  v_avg := round((p_scores[1]+p_scores[2]+p_scores[3]+p_scores[4]+p_scores[5]+p_scores[6])::numeric / 6, 2);
  perform set_config('zw.csat_ok', '1', true);
  update public.paid_service_orders
     set csat_q1=p_scores[1], csat_q2=p_scores[2], csat_q3=p_scores[3], csat_q4=p_scores[4], csat_q5=p_scores[5], csat_q6=p_scores[6],
         csat_avg=v_avg, csat_score=round(v_avg)::smallint,
         csat_comment=nullif(btrim(coalesce(p_comment,'')),''), csat_by=auth.uid(), csat_at=now()
   where id = p_id;
  return jsonb_build_object('ok', true, 'avg', v_avg);
end $function$
;

CREATE OR REPLACE FUNCTION public.order_set_csat(p_id text, p_score integer, p_comment text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_role text; v_status text;
begin
  select role into v_role from public.profiles where id = auth.uid() and active is not false;
  if v_role is null or v_role not in ('admin','opm') then raise exception 'only admin / OPM can set CSAT'; end if;
  if p_score is null or p_score < 1 or p_score > 5 then raise exception 'score must be 1..5'; end if;
  select status into v_status from public.paid_service_orders where id = p_id;
  if not found then raise exception 'order not found'; end if;
  if v_status is distinct from 'completed' then raise exception 'CSAT is only for completed orders'; end if;
  perform set_config('zw.csat_ok', '1', true);
  update public.paid_service_orders
     set csat_score = p_score, csat_comment = nullif(btrim(coalesce(p_comment,'')),''), csat_by = auth.uid(), csat_at = now()
   where id = p_id;
  return jsonb_build_object('ok', true);
end $function$
;

CREATE OR REPLACE FUNCTION public.pest_req_notify_sv()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  select p.id,
         'طلب مكافحة حشرات جديد',
         coalesce(new.unit_code, '') || ' · ' || new.scheduled_date::text,
         'pest', 'pest_new', new.id
    from public.profiles p
   where p.role = 'pest_sv' and coalesce(p.active, true)
     and not exists (select 1 from public.notifications n where n.user_id = p.id and n.kind = 'pest_new' and n.ref_id = new.id);
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.present_uids(p_date date, p_shift text, p_roles text[])
 RETURNS uuid[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(array_agg(distinct dp.user_id), '{}'::uuid[])
  from public.daily_presence dp join public.profiles pr on pr.id = dp.user_id
  where dp.date = p_date and dp.present is true
    and (p_shift is null or coalesce(dp.shift,'morning') = p_shift)
    and pr.role = any(p_roles)
$function$
;

CREATE OR REPLACE FUNCTION public.public_req_booked(p_from date, p_to date)
 RETURNS date[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(array_agg(d order by d), '{}') from (
    select req_date as d from public.modification_requests
     where status in ('pending','approved') and req_date between p_from and least(p_to, p_from + 120)
    union
    select date from public.side_service_units
     where service_type = 'modifications' and status not in ('postponed','cancelled') and date between p_from and least(p_to, p_from + 120)
  ) x
$function$
;

CREATE OR REPLACE FUNCTION public.public_req_edit(p_ref bigint, p_phone text, p_date date, p_unit text, p_name text, p_want text, p_key_bring boolean, p_time text, p_note text, p_ack boolean, p_hp text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  r public.modification_requests;
  v_unit text := btrim(coalesce(p_unit,'')); v_name text := btrim(coalesce(p_name,''));
  v_want text := left(btrim(coalesce(p_want,'')), 400); v_note text := left(btrim(coalesce(p_note,'')), 400);
  v_time text := left(btrim(coalesce(p_time,'')), 40); v_taken boolean; v_new_status text;
begin
  if btrim(coalesce(p_hp,'')) <> '' then return jsonb_build_object('ok', true, 'applied', false); end if;
  if p_ack is not true then return jsonb_build_object('ok', false, 'msg', 'لازم توافق على التنبيهات'); end if;
  if p_date is null or p_date <= v_today then return jsonb_build_object('ok', false, 'msg', 'اختار يوم من بكرة وطالع'); end if;
  if p_date > v_today + 60 then return jsonb_build_object('ok', false, 'msg', 'الحجز متاح خلال 60 يوم بس'); end if;
  if length(v_unit) < 2 or length(v_unit) > 40 then return jsonb_build_object('ok', false, 'msg', 'اكتب كود الوحدة'); end if;
  if length(v_name) < 2 or length(v_name) > 60 then return jsonb_build_object('ok', false, 'msg', 'اكتب الاسم'); end if;
  if length(v_want) < 2 then return jsonb_build_object('ok', false, 'msg', 'اكتب الخدمة المطلوبة'); end if;

  select * into r from public.modification_requests where ref_no = p_ref for update;
  if not found or right(public.mr_norm_phone(r.phone), 10) <> right(public.mr_norm_phone(p_phone), 10) then
    return jsonb_build_object('ok', false, 'msg', 'مفيش طلب بالرقم ورقم الواتس ده'); end if;
  if r.status not in ('pending','waitlist','approved') then
    return jsonb_build_object('ok', false, 'msg', 'الطلب ده اتقفل — اعمل طلب جديد'); end if;
  if r.status = 'approved' and exists (select 1 from public.side_service_units u where u.id = r.side_unit_id and u.status <> 'scheduled') then
    return jsonb_build_object('ok', false, 'msg', 'مش هتقدر تعدل في المرحلة الحالية'); end if;

  perform pg_advisory_xact_lock(hashtext('modreq' || p_date::text));
  v_taken := p_date <> r.req_date and (
       exists (select 1 from public.modification_requests where req_date = p_date and status in ('pending','approved') and id <> r.id)
    or exists (select 1 from public.side_service_units where service_type = 'modifications' and date = p_date and status not in ('postponed','cancelled') and id is distinct from r.side_unit_id));

  if r.status in ('pending','waitlist') then
    v_new_status := case when v_taken then 'waitlist' when p_date <> r.req_date then 'pending' else r.status end;
    update public.modification_requests
       set req_date = p_date, unit_code = v_unit, requester_name = v_name, want_text = v_want, key_bring = p_key_bring,
           preferred_time = nullif(v_time,''), extra_notes = nullif(v_note,''), status = v_new_status,
           title = v_unit || ' — ' || p_date::text
     where id = r.id;
    insert into public.notifications (user_id, title, body, tab, kind, ref_id)
    select p.id, 'تم تعديل طلب Modifications #' || r.ref_no, v_unit || ' · ' || p_date::text || ' · ' || v_name, 'sideservices', 'mod_request', r.id
      from public.profiles p where p.role in ('admin','opm') and coalesce(p.active, true);
    return jsonb_build_object('ok', true, 'applied', true, 'status', v_new_status, 'full', v_taken);
  end if;

  update public.modification_requests
     set edit_payload = jsonb_build_object('date', p_date, 'unit', v_unit, 'name', v_name, 'want', v_want,
                                           'key_bring', p_key_bring, 'time', nullif(v_time,''), 'note', nullif(v_note,'')),
         edit_at = now(), edit_result = null, edit_result_note = null
   where id = r.id;
  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  select p.id, 'طلب تعديل على الطلب #' || r.ref_no || ' (محتاج موافقة)', v_unit || ' · ' || p_date::text || ' · ' || v_name, 'sideservices', 'mod_request_edit', r.id
    from public.profiles p where p.role in ('admin','opm') and coalesce(p.active, true);
  return jsonb_build_object('ok', true, 'applied', false, 'full', v_taken);
end $function$
;

CREATE OR REPLACE FUNCTION public.public_req_lookup(p_ref bigint, p_phone text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.modification_requests;
begin
  select * into r from public.modification_requests where ref_no = p_ref;
  if not found or right(public.mr_norm_phone(r.phone), 10) <> right(public.mr_norm_phone(p_phone), 10) then
    return jsonb_build_object('ok', false, 'msg', 'مفيش طلب بالرقم ورقم الواتس ده — اتأكد من رقم الطلب ورقم الواتس اللي سجّلت بيه');
  end if;
  return jsonb_build_object('ok', true, 'ref', r.ref_no, 'status', r.status, 'date', r.req_date, 'unit', r.unit_code,
    'name', r.requester_name, 'want', r.want_text, 'key_bring', r.key_bring, 'time', r.preferred_time,
    'note', coalesce(r.extra_notes, r.works_note), 'reject_reason', r.reject_reason, 'suggested_date', r.suggested_date,
    'edit_pending', r.edit_payload is not null, 'edit_result', r.edit_result, 'edit_result_note', r.edit_result_note);
end $function$
;

CREATE OR REPLACE FUNCTION public.public_req_submit(p_date date, p_unit text, p_name text, p_phone text, p_want text, p_key_bring boolean, p_has_works boolean, p_works text[], p_note text, p_time text, p_ack boolean, p_hp text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  v_phone text; v_unit text := btrim(coalesce(p_unit,'')); v_name text := btrim(coalesce(p_name,''));
  v_want text := left(btrim(coalesce(p_want,'')), 400);
  v_note text := left(btrim(coalesce(p_note,'')), 400); v_time text := left(btrim(coalesce(p_time,'')), 40);
  v_works text[]; v_id text; v_status text; v_ref bigint; v_full boolean;
begin
  if btrim(coalesce(p_hp,'')) <> '' then return jsonb_build_object('ok', true, 'status', 'pending', 'ref', 0); end if;
  if p_ack is not true then return jsonb_build_object('ok', false, 'code', 'ack', 'msg', 'لازم توافق على التنبيهات'); end if;
  if p_date is null or p_date <= v_today then return jsonb_build_object('ok', false, 'code', 'date', 'msg', 'اختار يوم من بكرة وطالع'); end if;
  if p_date > v_today + 60 then return jsonb_build_object('ok', false, 'code', 'date', 'msg', 'الحجز متاح خلال 60 يوم بس'); end if;
  if length(v_unit) < 2 or length(v_unit) > 40 then return jsonb_build_object('ok', false, 'code', 'unit', 'msg', 'اكتب كود الوحدة'); end if;
  if length(v_name) < 2 or length(v_name) > 60 then return jsonb_build_object('ok', false, 'code', 'name', 'msg', 'اكتب الاسم'); end if;
  if length(v_want) < 2 then return jsonb_build_object('ok', false, 'code', 'want', 'msg', 'اكتب الخدمة المطلوبة'); end if;
  v_phone := public.mr_norm_phone(p_phone);
  if length(v_phone) < 10 or length(v_phone) > 15 then return jsonb_build_object('ok', false, 'code', 'phone', 'msg', 'رقم الواتس مش مظبوط'); end if;
  select coalesce(array_agg(w), '{}') into v_works
    from unnest(coalesce(p_works, '{}')) w
   where w in ('modification','painting','plumbing','installations','electrical','carpentry','other');
  if (select count(*) from public.modification_requests where created_at > now() - interval '1 hour') >= 30 then
    return jsonb_build_object('ok', false, 'code', 'busy', 'msg', 'الصفحة مشغولة دلوقتي — جرّب بعد شوية'); end if;
  if (select count(*) from public.modification_requests where phone = v_phone and status in ('pending','waitlist')) >= 4 then
    return jsonb_build_object('ok', false, 'code', 'phone_limit', 'msg', 'عندك طلبات لسه تحت المراجعة — استنى الرد على الواتس'); end if;

  perform pg_advisory_xact_lock(hashtext('modreq' || p_date::text));
  v_full := public.mr_day_taken(p_date);
  v_status := case when v_full then 'waitlist' else 'pending' end;
  v_id := 'mr_' || substr(md5(random()::text || clock_timestamp()::text), 1, 12);
  insert into public.modification_requests (id, title, req_date, status, unit_code, requester_name, phone, want_text, key_bring, has_works, works, extra_notes, preferred_time)
  values (v_id, v_unit || ' — ' || p_date::text, p_date, v_status, v_unit, v_name, v_phone, v_want, p_key_bring, coalesce(p_has_works, false), v_works, nullif(v_note,''), nullif(v_time,''))
  returning ref_no into v_ref;

  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  select p.id,
         case when v_full then 'طلب Modifications (اليوم محجوز)' else 'طلب Modifications جديد' end,
         '#' || v_ref || ' · ' || v_unit || ' · ' || p_date::text || ' · ' || v_name,
         'sideservices', 'mod_request', v_id
    from public.profiles p where p.role in ('admin','opm') and coalesce(p.active, true);

  return jsonb_build_object('ok', true, 'status', v_status, 'ref', v_ref, 'full', v_full);
end $function$
;

CREATE OR REPLACE FUNCTION public.public_req_track(p_ref bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.modification_requests;
  v_stage text; v_date date;
  u_status text; u_date date; u_reason text; u_upd timestamptz;
  t_prog timestamptz; t_done timestamptz; t_post timestamptz; t_canc timestamptz;
begin
  select * into r from public.modification_requests where ref_no = p_ref;
  if not found then
    return jsonb_build_object('ok', false, 'msg', 'مفيش طلب بالرقم ده — اتأكد من رقم الطلب');
  end if;
  v_date := r.req_date;
  if r.status in ('pending','waitlist') then v_stage := 'review';
  elsif r.status = 'rejected' then v_stage := 'rejected';
  elsif r.status = 'cancelled' then v_stage := 'cancelled';
  else
    select status, date, postpone_reason, updated_at into u_status, u_date, u_reason, u_upd
      from public.side_service_units where id = r.side_unit_id;
    if u_date is not null then v_date := u_date; end if;
    v_stage := case u_status when 'in_progress' then 'in_progress' when 'pending_review' then 'in_progress'
                 when 'completed' then 'completed' when 'postponed' then 'postponed' when 'cancelled' then 'cancelled' else 'scheduled' end;
  end if;

  if r.side_unit_id is not null then
    select max(a.at) filter (where a.changes->'status'->>'n' in ('in_progress','pending_review')),
           max(a.at) filter (where a.changes->'status'->>'n' = 'completed'),
           max(a.at) filter (where a.changes->'status'->>'n' = 'postponed'),
           max(a.at) filter (where a.changes->'status'->>'n' = 'cancelled')
      into t_prog, t_done, t_post, t_canc
      from public.audit_log a
     where a.table_name = 'side_service_units' and a.row_id = r.side_unit_id and a.action = 'update';
  end if;
  -- no log row for the current stage: fall back to the order's last update time
  if v_stage = 'in_progress' and t_prog is null then t_prog := u_upd; end if;
  if v_stage = 'completed' and t_done is null then t_done := u_upd; end if;
  if v_stage = 'postponed' and t_post is null then t_post := u_upd; end if;

  return jsonb_build_object('ok', true, 'ref', r.ref_no, 'stage', v_stage, 'waitlist', r.status = 'waitlist', 'date', v_date,
    'reason', case when v_stage in ('rejected','cancelled') then r.reject_reason when v_stage = 'postponed' then u_reason else null end,
    'suggested_date', case when v_stage = 'rejected' then r.suggested_date else null end,
    'can_edit', v_stage in ('review','scheduled') and r.edit_payload is null,
    'edit_pending', r.edit_payload is not null, 'edit_result', r.edit_result, 'edit_result_note', r.edit_result_note,
    'times', jsonb_build_object('received', r.created_at, 'decided', r.decided_at, 'in_progress', t_prog, 'completed', t_done,
                                'postponed', t_post, 'cancelled', coalesce(r.decided_at, t_canc)));
end $function$
;

CREATE OR REPLACE FUNCTION public.purge_old_violations()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  n integer;
begin
  delete from public.client_violations where created_at < now() - interval '7 days';
  get diagnostics n = row_count;
  return n;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.register_push(p_endpoint text, p_p256dh text, p_auth text, p_ua text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if auth.uid() is null then raise exception 'not authenticated'; end if;
  insert into public.push_subscriptions (user_id, endpoint, p256dh, auth, user_agent)
  values (auth.uid(), p_endpoint, p_p256dh, p_auth, p_ua)
  on conflict (endpoint) do update
    set user_id = auth.uid(), p256dh = excluded.p256dh, auth = excluded.auth,
        user_agent = excluded.user_agent, updated_at = now();
end $function$
;

CREATE OR REPLACE FUNCTION public.reset_facade_cycles()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  n integer;
begin
  with due as (
    select id from public.svc_lists
     where service = 'facade'
       and completed_at is not null
       and completed_at <= now() - make_interval(days => coalesce(cycle_days, 60))
  ),
  r as (
    update public.svc_items
       set done = false, done_at = null, done_by = null, done_by_name = null, done_shift = null
     where list_id in (select id from due)
     returning 1
  ),
  l as (
    update public.svc_lists
       set completed_at = null, completed_by = null, last_reset_at = now()
     where id in (select id from due)
     returning 1
  )
  select count(*) into n from l;
  return n;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.reset_waste_daily()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  n integer;
begin
  perform set_config('app.skip_svc_log', '1', true);
  update public.svc_items i
     set done = false, done_at = null, done_by = null, done_by_name = null, done_shift = null
   where i.done is true
     and i.list_id in (select id from public.svc_lists where service = 'waste')
     and (
       i.done_at is null
       or (i.done_at::timestamptz at time zone 'Africa/Cairo')::date
          < (now() at time zone 'Africa/Cairo')::date
     );
  get diagnostics n = row_count;
  return n;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.svc_lists_set_cycle()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.service = 'facade' and new.cycle_days is null
     and (new.name ~* '(^|[^a-z0-9])e[[:space:]]*-?[[:space:]]*[12]([^0-9]|$)'
          or new.name like U&'%\0639\0645\0627\0631\0627\062A%') then
    new.cycle_days := 180;
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.svc_role(p_service text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case p_service when 'facade' then 'facade_sv' when 'pest' then 'pest_sv' when 'waste' then 'waste_sv' end
$function$
;

CREATE OR REPLACE FUNCTION public.tg_opm_sv_attendance()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if (select role from public.profiles where id = new.entered_by) = 'hk_admin' then
    perform public.zw_notify_role(array['opm_sv'], 'حضور اليوم محتاج تأكيدك', 'إداري HK سجّل أعداد الحضور — اتأكد إنها صح عشان تنزل فعليًا', 'home', 'opm_review', new.id::text);
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.tg_opm_sv_facade_done()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    perform public.zw_notify_role(array['opm_sv'], 'أعمال واجهات خلصت — مستنية اعتمادك', coalesce(new.description,''), 'home', 'opm_review', new.id::text);
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.tg_opm_sv_facade_order_done()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.order_type = 'facade_cleaning' and new.status = 'completed' and old.status is distinct from 'completed' then
    perform public.zw_notify_role(array['opm_sv'], 'أوردر واجهات خلص — مستني اعتمادك', coalesce(new.unit_code,''), 'home', 'opm_review', new.id::text);
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.tg_opm_sv_pest_done()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    perform public.zw_notify_role(array['opm_sv'], 'مكافحة حشرات خلصت — مستنية اعتمادك', coalesce(new.unit_code,''), 'home', 'opm_review', new.id::text);
  end if;
  return new;
end $function$
;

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
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.tg_orders_csat_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if (new.csat_score is distinct from old.csat_score or new.csat_comment is distinct from old.csat_comment
      or new.csat_by is distinct from old.csat_by or new.csat_at is distinct from old.csat_at or new.csat_avg is distinct from old.csat_avg
      or new.csat_q1 is distinct from old.csat_q1 or new.csat_q2 is distinct from old.csat_q2 or new.csat_q3 is distinct from old.csat_q3
      or new.csat_q4 is distinct from old.csat_q4 or new.csat_q5 is distinct from old.csat_q5 or new.csat_q6 is distinct from old.csat_q6)
     and coalesce(current_setting('zw.csat_ok', true), '') <> '1' then
    raise exception 'CSAT can only be set through order_set_csat (admin / OPM)';
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.tg_task_run_assigned_at()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.assigned_to is null then
    new.assigned_at := null;
  elsif old.assigned_to is null then
    new.assigned_at := now();          -- first distribution only: re-assigning later does not move the time
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.tg_task_run_senior_complete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role text; v_total int; v_done int;
begin
  if not ( (new.status = 'completed' and old.status is distinct from 'completed')
        or (new.review_status = 'approved' and old.review_status is distinct from 'approved') ) then
    return new;
  end if;
  select role into v_role from public.profiles where id = auth.uid();
  if v_role is distinct from 'hk_senior_supervisor' then return new; end if;

  -- replayed from the offline queue: skip the check
  if new.completed_at is not null and new.completed_at::timestamptz < now() - interval '2 minutes' then
    return new;
  end if;

  select count(*) into v_total from public.task_items
   where list_id = new.list_id and active is not false;
  select count(*) into v_done
    from public.task_run_items ri join public.task_items ti on ti.id = ri.item_id
   where ri.run_id = new.id and ri.done is true and ti.list_id = new.list_id and ti.active is not false;

  if v_done < v_total then
    raise exception 'cannot approve: only % of % items are done', v_done, v_total;
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_att_edit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  begin
    if tg_op = 'INSERT' and new.status = 'pending' then
      perform public.notify_users(public.uids_by_role(array['admin','opm']),
        'طلب تعديل حضور بانتظار موافقتك', coalesce(new.requester_name,'') || ' — ' || coalesce(new.reason,''), 'attendance', 'attendance_edit', new.id);
    elsif tg_op = 'UPDATE' and old.status is distinct from new.status and new.status in ('approved','rejected') then
      perform public.notify_users(array[new.requested_by],
        case when new.status = 'approved' then 'تمت الموافقة على طلب تعديل الحضور' else 'تم رفض طلب تعديل الحضور' end,
        null, 'attendance', 'attendance_edit', new.id);
    end if;
  exception when others then raise warning 'notify att_edit: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_attendance()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  begin
    perform public.notify_users(public.uids_by_role(array['admin','opm','hk_manager']),
      'تم تسجيل حضور', coalesce(new.phase,'') || ' — ' || case new.shift when 'morning' then 'صباحي' when 'evening' then 'مسائي' else 'طوارئ' end, 'attendance', 'attendance', new.id);
  exception when others then raise warning 'notify attendance: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_complaint()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  begin
    perform public.notify_users(public.uids_by_role(array['admin','opm']),
      'شكوى جديدة', coalesce(new.unit_code,'-') || ' — ' || left(coalesce(new.description,''), 80), 'complaints', 'complaint', new.id);
  exception when others then raise warning 'notify complaint: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_delivery()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare cairo_today date := (now() at time zone 'Africa/Cairo')::date; who uuid[];
begin
  begin
    who := public.uids_by_role(array['hk_manager']);
    if new.date = cairo_today then who := who || public.units_supervisors(cairo_today); end if;
    perform public.notify_users(who, 'وحدة تسليم جديدة',
      coalesce(new.unit_code,'-') || coalesce(' — وصول العميل ' || new.client_arrival_time, ''), 'deliveries', 'delivery', new.id);
  exception when others then raise warning 'notify delivery: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_emergency()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  begin
    perform public.notify_users(
      array_remove(
        public.uids_by_role(array['admin','opm','hk_manager','hk_admin','fm_dispatcher'])
        || public.present_uids((now() at time zone 'Africa/Cairo')::date, null, array['hk_senior_supervisor']),
        new.created_by),
      '🚨 حالة طوارئ', coalesce(new.type,'') || ' — ' || coalesce(new.location,'') || ' — ' || left(coalesce(new.details,''), 80), 'emergency', 'emergency', new.id);
  exception when others then raise warning 'notify emergency: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_order()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare cairo_today date := (now() at time zone 'Africa/Cairo')::date; who uuid[];
begin
  begin
    if tg_op = 'INSERT' then
      if new.approval_status = 'pending' then
        perform public.notify_users(public.uids_by_role(array['admin','opm']),
          'طلب وحدة إضافية بانتظار موافقتك', coalesce(new.unit_code,'-') || ' — ' || new.scheduled_date, 'orders', 'order_extra', new.id);
      else
        who := public.uids_by_role(array['hk_manager']);
        if new.scheduled_date = cairo_today then who := who || public.units_supervisors(cairo_today); end if;
        perform public.notify_users(who, 'أوردر خدمة مدفوعة جديد',
          coalesce(new.unit_code,'-') || ' — ' || new.scheduled_date || coalesce(' ' || new.scheduled_time, ''), 'orders', 'order', new.id);
      end if;
    elsif tg_op = 'UPDATE' and old.approval_status = 'pending' and new.approval_status in ('approved','rejected') then
      perform public.notify_users(array[new.created_by],
        case when new.approval_status = 'approved' then 'تمت الموافقة على الوحدة الإضافية' else 'تم رفض الوحدة الإضافية' end,
        coalesce(new.unit_code,'-'), 'orders', 'order_extra', new.id);
      if new.approval_status = 'approved' then
        who := public.uids_by_role(array['hk_manager']);
        if new.scheduled_date = cairo_today then who := who || public.units_supervisors(cairo_today); end if;
        perform public.notify_users(who, 'أوردر خدمة مدفوعة جديد', coalesce(new.unit_code,'-') || ' — ' || new.scheduled_date, 'orders', 'order', new.id);
      end if;
    end if;
  exception when others then raise warning 'notify order: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_session()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  begin
    perform public.notify_users(public.uids_by_role(array['hk_admin']), 'بدأ التوزيع اليومي', 'تقدر تسجّل حضور الوردية', 'distribution', 'session', new.id);
  exception when others then raise warning 'notify session: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_sup_asg()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare zname text;
begin
  begin
    if new.kind = 'zone' then select name into zname from public.hk_zones where id = new.zone_id; end if;
    perform public.notify_users(array[new.supervisor_id], 'اتحدد لك مكان الشغل',
      case when new.kind = 'units' then 'مشرف وحدات' else 'مشرف أماكن ' || coalesce(zname,'') end, 'today', 'assignment', new.id);
  exception when others then raise warning 'notify sup_asg: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_svc_item()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare lname text; ttl text; bd text; ts timestamp;
begin
  if tg_op = 'UPDATE' and coalesce(old.done,false) = false and new.done is true then
    select name into lname from public.svc_lists where id = new.list_id;
    ts := coalesce(new.done_at, now()) at time zone 'Africa/Cairo';
    ttl := case new.service when 'facade' then 'نظافة الواجهات' when 'pest' then 'مكافحة الحشرات' else 'رفع المخلفات' end || ' — تم الانتهاء';
    bd := coalesce(lname,'') || ' · ' || new.label
          || case when coalesce(new.done_by_name,'') <> '' then ' · ' || new.done_by_name else '' end
          || case when new.done_shift is not null then ' (' || case new.done_shift when 'evening' then 'مسائي' else 'صباحي' end || ')' else '' end
          || ' · ' || to_char(ts, 'DD/MM') || ' ' || to_char(ts, 'FMHH12:MI') || case when extract(hour from ts) < 12 then ' ص' else ' م' end;
    perform public.notify_users(public.uids_by_role(array['admin','opm']), ttl, bd, new.service, 'svc', new.id);
  end if;
  return new;
exception when others then
  raise warning 'trg_notify_svc_item: %', sqlerrm;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_task_run()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare lname text; zid text; seniors uuid[];
begin
  begin
    select name into lname from public.task_lists where id = new.list_id;
    if coalesce(new.supervisor_marked_done,false) and not coalesce(old.supervisor_marked_done,false) then
      select zone_id into zid from public.hk_zone_tasks where list_id = new.list_id;
      if zid is not null then
        select array_agg(senior_id) into seniors from public.hk_zone_assignments where date = new.date and zone_id = zid;
      end if;
      if seniors is null or cardinality(seniors) = 0 then
        seniors := public.present_uids(new.date, null, array['hk_senior_supervisor']);
      end if;
      perform public.notify_users(seniors, 'قائمة جاهزة للاعتماد', coalesce(lname,''), 'distribution', 'task_ready', new.id);
    end if;
    if new.status = 'completed' and old.status is distinct from 'completed' then
      perform public.notify_users(array[new.marked_by, new.assigned_to], 'تم اعتماد القائمة ✅', coalesce(lname,''), 'today', 'task_approved', new.id);
    end if;
    if coalesce(new.rework_count,0) > coalesce(old.rework_count,0) then
      perform public.notify_users(array[new.marked_by, new.assigned_to], 'القائمة اترجعت لإعادة الفحص ⚠️',
        coalesce(lname,'') || coalesce(' — ' || new.review_note, ''), 'today', 'task_rework', new.id);
    end if;
    if new.assigned_to is not null and new.assigned_to is distinct from old.assigned_to then
      perform public.notify_users(array[new.assigned_to], 'مهمة اتحددت لك', coalesce(lname,''), 'today', 'task_assigned', new.id);
    end if;
  exception when others then raise warning 'notify task_run: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_urgent()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  begin
    if tg_op = 'INSERT' then
      perform public.notify_users(public.present_uids(new.date, new.target_shift, array['supervisor','hk_senior_supervisor']),
        '🚨 تاسك مستعجل', coalesce(new.kind,'') || ' — ' || coalesce(new.title,''), 'urgent', 'urgent', new.id);
    elsif tg_op = 'UPDATE' and old.status is distinct from new.status then
      perform public.notify_users(array[new.created_by],
        'تحديث تاسك مستعجل', coalesce(new.title,'') || ' ← ' ||
          case new.status when 'in_progress' then 'جاري التنفيذ' when 'done' then 'تم التنفيذ' else 'جديدة' end ||
          coalesce(' (' || new.status_by_name || ')', ''), 'urgent', 'urgent', new.id);
    end if;
  exception when others then raise warning 'notify urgent: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.trg_notify_zone_asg()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare zname text;
begin
  begin
    select name into zname from public.hk_zones where id = new.zone_id;
    perform public.notify_users(array[new.senior_id], 'اتحدد لك زون', coalesce(zname,''), 'distribution', 'zone', new.id);
  exception when others then raise warning 'notify zone_asg: %', sqlerrm; end;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.uids_by_role(p_roles text[])
 RETURNS uuid[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(array_agg(id), '{}'::uuid[]) from public.profiles
  where role = any(p_roles) and coalesce(active, true)
$function$
;

CREATE OR REPLACE FUNCTION public.unit_client_call_link(p_unit text, p_order text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_role text; r record; d text; e164 text;
begin
  select role into v_role from public.profiles where id = auth.uid() and active is not false;
  if v_role is null or v_role not in ('admin','opm') then raise exception 'not allowed'; end if;
  select * into r from public.unit_clients where unit_key = public.zw_unit_key(p_unit);
  if not found or coalesce(btrim(r.phone),'') = '' then raise exception 'no phone for this unit'; end if;
  d := regexp_replace(r.phone, '[^0-9]', '', 'g');
  e164 := case when d like '20%' and length(d) = 12 then '+' || d
               when d like '0%'  and length(d) = 11 then '+20' || substr(d,2)
               when d like '1%'  and length(d) = 10 then '+20' || d
               else '+' || d end;
  insert into public.client_call_log (unit_code, order_id, called_by) values (r.unit_code, p_order, auth.uid());
  return jsonb_build_object('link', 'https://teams.microsoft.com/l/call/0/0?users=4:%2B' || substr(e164,2));
end $function$
;

CREATE OR REPLACE FUNCTION public.unit_client_info(p_unit text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_role text; r record;
begin
  select role into v_role from public.profiles where id = auth.uid() and active is not false;
  if v_role is null or v_role not in ('admin','opm') then raise exception 'not allowed'; end if;
  select * into r from public.unit_clients where unit_key = public.zw_unit_key(p_unit);
  if not found then return jsonb_build_object('found', false); end if;
  return jsonb_build_object('found', true, 'name', r.client_name, 'phone_masked', public.zw_mask_phone(r.phone),
                            'has_phone', coalesce(btrim(r.phone),'') <> '',
                            'phone', case when v_role = 'admin' then r.phone else null end);
end $function$
;

CREATE OR REPLACE FUNCTION public.unit_client_set(p_unit text, p_name text, p_phone text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_role text; v_key text := public.zw_unit_key(p_unit); old_r record; v_phone text := public.zw_clean_phone(p_phone); v_name text := nullif(btrim(coalesce(p_name,'')),'');
begin
  select role into v_role from public.profiles where id = auth.uid() and active is not false;
  if v_role is distinct from 'admin' then raise exception 'only the admin can edit customer data'; end if;
  if v_key = '' then raise exception 'unit is required'; end if;
  if v_phone <> '' and length(v_phone) < 8 then raise exception 'phone number looks too short'; end if;
  select * into old_r from public.unit_clients where unit_key = v_key;
  insert into public.unit_clients (unit_key, unit_code, client_name, phone, updated_at, updated_by)
  values (v_key, btrim(p_unit), v_name, nullif(v_phone,''), now(), auth.uid())
  on conflict (unit_key) do update set client_name = excluded.client_name, phone = excluded.phone, updated_at = now(), updated_by = auth.uid();
  insert into public.client_edit_log (unit_code, old_phone_masked, new_phone_masked, name_changed, edited_by)
  values (btrim(p_unit), public.zw_mask_phone(old_r.phone), public.zw_mask_phone(v_phone), old_r.client_name is distinct from v_name, auth.uid());
  return jsonb_build_object('found', true, 'name', v_name, 'phone_masked', public.zw_mask_phone(v_phone), 'has_phone', v_phone <> '', 'phone', nullif(v_phone,''));
end $function$
;

CREATE OR REPLACE FUNCTION public.units_supervisors(p_date date)
 RETURNS uuid[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(array_agg(distinct supervisor_id), '{}'::uuid[])
  from public.hk_supervisor_assignments where date = p_date and kind = 'units'
$function$
;

CREATE OR REPLACE FUNCTION public.unregister_push(p_endpoint text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  delete from public.push_subscriptions where endpoint = p_endpoint and user_id = auth.uid();
end $function$
;

CREATE OR REPLACE FUNCTION public.verify_checks_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r text; ses record;
begin
  if auth.uid() is null then return new; end if;
  r := public.verify_role();
  if r in ('admin','opm') then return new; end if;
  if new.status in ('matched','mismatch','no_response') or new.result is distinct from old.result then
    raise exception 'غير مسموح';
  end if;
  select * into ses from public.verify_sessions where id = new.session_id;
  if ses.status is distinct from 'calling' or ses.call_deadline <= now() then
    raise exception 'انتهى وقت التحقق';
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.verify_cleanup()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare today date := (now() at time zone 'Africa/Cairo')::date;
begin
  delete from public.verify_faces where date < today;
  update public.verify_checks
     set selfie_emb = null, selfie_thumb = null, scan_faces = null
   where date < today
     and (selfie_emb is not null or selfie_thumb is not null or scan_faces is not null);
end $function$
;

CREATE OR REPLACE FUNCTION public.verify_delete_face(p_id text, p_captured timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_role text;
  v_face record;
  v_ts timestamptz;
  v_cairo timestamp;
  v_status text;
  v_w int; v_s int;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  select role into v_role from public.profiles where id = v_uid and active is not false;
  if v_role is null or v_role not in ('supervisor','admin','opm') then raise exception 'not allowed'; end if;

  select * into v_face from public.verify_faces where id = p_id;
  if not found then return jsonb_build_object('deleted', 0); end if;     -- already gone
  if v_face.kind <> 'worker' then raise exception 'only worker faces can be deleted here'; end if;

  select status into v_status from public.verify_sessions where id::text = v_face.session_id::text;
  if v_status in ('calling','closed') and v_role = 'supervisor' then raise exception 'call already started'; end if;

  if v_role = 'supervisor' then
    if v_face.owner_id is distinct from v_uid then raise exception 'not your face'; end if;
    v_ts := case when p_captured is not null and p_captured <= now() + interval '5 minutes' and p_captured > now() - interval '12 hours'
                 then p_captured else now() end;
    v_cairo := v_ts at time zone 'Africa/Cairo';
    if v_cairo::time >= time '10:00' then raise exception 'enrolment closed at 10:00'; end if;
  end if;

  delete from public.verify_faces where id = p_id;

  select count(*) filter (where kind = 'worker'), count(*) filter (where kind = 'supervisor')
    into v_w, v_s from public.verify_faces where session_id::text = v_face.session_id::text;
  update public.verify_sessions set workers_count = v_w, supervisors_count = v_s where id::text = v_face.session_id::text;
  if v_w = 0 then
    update public.verify_sessions set status = 'enrolling' where id::text = v_face.session_id::text and status = 'enrolled';
  end if;
  return jsonb_build_object('deleted', 1, 'workers', v_w);
end $function$
;

CREATE OR REPLACE FUNCTION public.verify_enrol_team(p_day date, p_faces jsonb, p_gender text DEFAULT NULL::text, p_append boolean DEFAULT true, p_captured timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_role text;
  v_ts timestamptz;
  v_cairo timestamp;
  v_sid text := p_day::text;
  v_status text;
  v_w int; v_s int; v_added int := 0;
  f jsonb;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  select role into v_role from public.profiles where id = v_uid and active is not false;
  if v_role is null or v_role not in ('supervisor','admin','opm') then raise exception 'not allowed'; end if;

  v_ts := case when p_captured is not null
                and p_captured <= now() + interval '5 minutes'
                and p_captured > now() - interval '12 hours'
               then p_captured else now() end;
  v_cairo := v_ts at time zone 'Africa/Cairo';
  if v_role = 'supervisor' then
    if v_cairo::date <> p_day then raise exception 'wrong day'; end if;
    if v_cairo::time >= time '10:00' then raise exception 'enrolment closed at 10:00'; end if;
  end if;

  insert into public.verify_sessions (id, date, status) values (v_sid, p_day, 'enrolling') on conflict do nothing;
  select status into v_status from public.verify_sessions where id::text = v_sid;
  if v_status = 'calling' then raise exception 'call in progress'; end if;
  if v_status = 'closed' then
    if v_role = 'supervisor' then raise exception 'session closed'; end if;
    delete from public.verify_checks where session_id::text = v_sid;
    update public.verify_sessions
       set status='enrolling', summary=null, closed_at=null, call_started_by=null, call_started_at=null, call_deadline=null
     where id::text = v_sid;
  end if;

  -- replace mode: remove this user's own worker faces for the day, then insert the new ones
  if not coalesce(p_append, true) then
    delete from public.verify_faces
     where date::text = v_sid and kind = 'worker' and owner_id = v_uid;
  end if;

  for f in select * from jsonb_array_elements(coalesce(p_faces, '[]'::jsonb)) loop
    insert into public.verify_faces (id, session_id, date, kind, emb, thumb, owner_id, gender)
    values ('vf_' || substr(md5(random()::text || clock_timestamp()::text || v_added::text), 1, 12),
            v_sid, p_day, 'worker', f->'e', f->>'t', v_uid,
            case when f->>'g' in ('m','f') then f->>'g' else null end);
    v_added := v_added + 1;
  end loop;

  select count(*) filter (where kind = 'worker'), count(*) filter (where kind = 'supervisor')
    into v_w, v_s from public.verify_faces where date::text = v_sid;
  update public.verify_sessions set workers_count = v_w, supervisors_count = v_s where id::text = v_sid;
  if v_w > 0 and v_s > 0 then
    update public.verify_sessions set status = 'enrolled', enrolled_by = v_uid, enrolled_at = now()
     where id::text = v_sid and status in ('enrolling','enrolled');
  end if;
  return jsonb_build_object('workers', v_w, 'supervisors', v_s, 'added', v_added);
end $function$
;

CREATE OR REPLACE FUNCTION public.verify_notify_call()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  values (new.supervisor_id, '🔔 نداء التحقق', 'جاري تنفيذ التحقق من هوية العمال — اضغط لبدء المسح', 'verify', 'verify_call', new.id);
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.verify_notify_enrolled()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.status = 'enrolled' and old.status is distinct from 'enrolled' then
    insert into public.notifications (user_id, title, body, tab, kind, ref_id)
    select p.id, '📸 تم تسجيل وجوه اليوم',
           'عمالة: ' || new.workers_count || ' وجه · مشرفين: ' || new.supervisors_count || ' وجه',
           'verify', 'verify_enrolled', new.id || '_enrolled'
      from public.profiles p where p.role in ('admin','opm') and coalesce(p.active, true);
  end if;
  return new;
end $function$
;

CREATE OR REPLACE FUNCTION public.verify_role()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select role from public.profiles where id = auth.uid()
$function$
;

CREATE OR REPLACE FUNCTION public.verify_run_due()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record;
begin
  for r in select id from public.verify_sessions where status = 'calling' and call_deadline <= now() loop
    perform public.verify_run_matching(r.id);
  end loop;
end $function$
;

CREATE OR REPLACE FUNCTION public.verify_run_matching(p_session text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  thr constant float8 := 0.55;           -- حد التطابق (أقل = أصرم)
  z record; ses record; c record; el record; f record;
  d float8;
  v_missing jsonb; v_checks jsonb := '[]'::jsonb;
  v_new_total int := 0; v_ok int := 0; v_bad int := 0; v_none int := 0;
  v_matched_unique int; v_workers int; v_scanned int := 0;
  v_status text; v_selfie_ok boolean; v_sz boolean; v_cz boolean;
  v_new jsonb; v_dups jsonb; v_res jsonb; n_new int; n_dups int; n_match int;
begin
  if auth.uid() is not null and public.verify_role() not in ('admin','opm') then
    raise exception 'غير مسموح';
  end if;
  select * into ses from public.verify_sessions where id = p_session for update;
  if not found or ses.status = 'closed' then return; end if;
  select * into z from public.verify_settings where id = 'zone';

  create temp table if not exists _vm (check_id text, idx int, face_id text, dist float8, thumb text) on commit drop;
  delete from _vm;

  -- 3.1 كل وش اتصور في التحقق ← أقرب وش عامل من الصبح
  for c in select * from public.verify_checks where session_id = p_session and submitted_at is not null and scan_faces is not null loop
    for el in select value, ordinality from jsonb_array_elements(c.scan_faces) with ordinality loop
      select wf.id as id, public.face_dist(wf.emb, el.value->'e') as dist into f
        from public.verify_faces wf
       where wf.session_id = p_session and wf.kind = 'worker'
       order by 2 asc limit 1;
      insert into _vm values (c.id, el.ordinality::int, case when f.dist is not null and f.dist <= thr then f.id end, f.dist, el.value->>'t');
      v_scanned := v_scanned + 1;
    end loop;
  end loop;

  -- 3.2 الناس اللي ظهروا الصبح وما ظهروش في أي تحقق
  select coalesce(jsonb_agg(jsonb_build_object('id', wf.id, 't', wf.thumb)), '[]'::jsonb) into v_missing
    from public.verify_faces wf
   where wf.session_id = p_session and wf.kind = 'worker'
     and not exists (select 1 from _vm m where m.face_id = wf.id);
  select count(*) into v_workers from public.verify_faces where session_id = p_session and kind = 'worker';
  select count(distinct face_id) into v_matched_unique from _vm where face_id is not null;

  -- 3.3 نتيجة كل مشرف
  for c in select * from public.verify_checks where session_id = p_session order by supervisor_name loop
    if c.submitted_at is null then
      v_status := 'no_response'; v_none := v_none + 1;
      v_res := jsonb_build_object('reason', 'no_response');
    else
      -- السيلفي
      d := null;
      select min(public.face_dist(sf.emb, c.selfie_emb)) into d
        from public.verify_faces sf
       where sf.session_id = p_session and sf.kind = 'supervisor' and sf.label_user_id = c.supervisor_id;
      if d is null then
        select min(public.face_dist(sf.emb, c.selfie_emb)) into d
          from public.verify_faces sf where sf.session_id = p_session and sf.kind = 'supervisor';
      end if;
      v_selfie_ok := d is not null and d <= thr;
      -- الحدود الجغرافية (من الإحداثيات المسجلة)
      v_sz := case when z.id is null then null else
        (c.selfie_lat is not null and public.geo_dist_m(c.selfie_lat, c.selfie_lng, z.lat, z.lng) <= z.radius_m) end;
      v_cz := case when z.id is null then null else
        (c.scan_lat is not null and public.geo_dist_m(c.scan_lat, c.scan_lng, z.lat, z.lng) <= z.radius_m) end;

      select count(*) filter (where face_id is null),
             count(*) filter (where face_id is not null),
             coalesce(jsonb_agg(thumb) filter (where face_id is null), '[]'::jsonb)
        into n_new, n_match, v_new from _vm where check_id = c.id;
      -- وشوش اتصورت عند مشرف تاني كمان (تكرار)
      select count(*), coalesce(jsonb_agg(m.thumb), '[]'::jsonb) into n_dups, v_dups
        from _vm m
       where m.check_id = c.id and m.face_id is not null
         and exists (select 1 from _vm o where o.face_id = m.face_id and (o.check_id <> m.check_id or (o.check_id = m.check_id and o.idx <> m.idx)));
      v_new_total := v_new_total + n_new;

      if v_selfie_ok and coalesce(v_sz, true) and coalesce(v_cz, true) and n_new = 0 and n_dups = 0 then
        v_status := 'matched'; v_ok := v_ok + 1;
      else
        v_status := 'mismatch'; v_bad := v_bad + 1;
      end if;
      v_res := jsonb_build_object(
        'selfie_ok', v_selfie_ok, 'selfie_dist', d, 'selfie_zone', v_sz, 'scan_zone', v_cz,
        'scanned', n_new + n_match, 'matched', n_match, 'new_n', n_new, 'dups_n', n_dups,
        'new', v_new, 'dups', v_dups);
    end if;
    v_res := v_res || jsonb_build_object('missing_n', jsonb_array_length(v_missing), 'missing', v_missing);
    update public.verify_checks set status = v_status, result = v_res where id = c.id;
    v_checks := v_checks || jsonb_build_array(jsonb_build_object('supervisor_id', c.supervisor_id, 'name', c.supervisor_name, 'status', v_status));
  end loop;

  -- 3.4 ملخص الجلسة + إشعارات
  update public.verify_sessions set status = 'closed', closed_at = now(),
    summary = jsonb_build_object('workers_morning', v_workers, 'scanned_total', v_scanned,
      'matched_unique', v_matched_unique, 'missing_n', jsonb_array_length(v_missing), 'new_n', v_new_total,
      'ok', v_ok, 'bad', v_bad, 'no_response', v_none, 'checks', v_checks)
   where id = p_session;

  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  select p.id, '📋 نتيجة التحقق من الهوية',
         v_ok || ' مشرف مطابق · ' || v_bad || ' بحالات غير مطابقة · ' || v_none || ' لم يستجب · '
           || jsonb_array_length(v_missing) || ' وجه مفقود · ' || v_new_total || ' وجه جديد',
         'verify', 'verify_result', p_session || '_result'
    from public.profiles p where p.role in ('admin','opm') and coalesce(p.active, true);

  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  select vc.supervisor_id, 'نتيجة التحقق من العمالة',
         case vc.status when 'matched' then 'تمت المطابقة — كل عمالك كانوا موجودين الصبح'
                        when 'mismatch' then 'تم وجود حالات غير مطابقة — افتح الكرت للتفاصيل'
                        else 'لم يتم التحقق في الوقت المحدد' end,
         'verify', 'verify_result', vc.id || '_result'
    from public.verify_checks vc where vc.session_id = p_session;
end $function$
;

CREATE OR REPLACE FUNCTION public.zw_clean_phone(p text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case
           when d = '' then ''
           when length(d) = 11 and d like '0%' then '20' || substr(d,2)
           when length(d) = 10 and d like '1%' then '20' || d
           else d end
  from (select regexp_replace(coalesce(p,''), '[^0-9]', '', 'g') as d) t
$function$
;

CREATE OR REPLACE FUNCTION public.zw_mask_phone(p text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case when length(d) >= 7 then left(d,3) || repeat('*', length(d)-5) || right(d,2) else repeat('*', length(d)) end
  from (select regexp_replace(coalesce(p,''), '[^0-9]', '', 'g') as d) t
$function$
;

CREATE OR REPLACE FUNCTION public.zw_notify_role(p_roles text[], p_title text, p_body text, p_tab text, p_kind text, p_ref text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.notifications (user_id, title, body, tab, kind, ref_id)
  select id, p_title, p_body, p_tab, p_kind, p_ref from public.profiles where role = any(p_roles) and active is not false;
end $function$
;

CREATE OR REPLACE FUNCTION public.zw_role()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select role from public.profiles where id = auth.uid()
$function$
;

CREATE OR REPLACE FUNCTION public.zw_unit_key(p text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select upper(regexp_replace(btrim(coalesce(p,'')), '[^A-Za-z0-9-]', '', 'g'))
$function$
;

-- ===================== FUNCTION PRIVILEGES =====================
-- (نفس صلاحيات التنفيذ الأصلية: الدوال الحساسة مش متاحة لـ anon/public)
-- roles allowed: anon, authenticated, service_role  (14 functions)
do $$ declare r record; begin
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
           where n.nspname='public' and p.proname = any(array['mod_req_approve', 'mod_req_cancel', 'mod_req_delete', 'mod_req_edit_accept', 'mod_req_edit_decide', 'mod_req_edit_reject', 'mod_req_reject', 'mod_req_update', 'mr_day_taken', 'public_req_booked', 'public_req_edit', 'public_req_lookup', 'public_req_submit', 'public_req_track']) loop
    execute format('revoke all on function %s from public', r.sig);
    execute format('grant execute on function %s to anon, authenticated, service_role', r.sig);
  end loop;
end $$;

-- roles allowed: authenticated, service_role  (13 functions)
do $$ declare r record; begin
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
           where n.nspname='public' and p.proname = any(array['cancel_facade_tower_completion', 'complete_facade_tower', 'log_login', 'opm_sv_decide', 'order_set_csat', 'purge_old_violations', 'reset_facade_cycles', 'reset_waste_daily', 'unit_client_call_link', 'unit_client_info', 'unit_client_set', 'verify_delete_face', 'verify_enrol_team']) loop
    execute format('revoke all on function %s from public', r.sig);
    execute format('revoke all on function %s from anon', r.sig);
    execute format('grant execute on function %s to authenticated, service_role', r.sig);
  end loop;
end $$;

-- roles allowed: service_role  (4 functions)
do $$ declare r record; begin
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
           where n.nspname='public' and p.proname = any(array['notify_users', 'present_uids', 'uids_by_role', 'units_supervisors']) loop
    execute format('revoke all on function %s from public', r.sig);
    execute format('revoke all on function %s from anon', r.sig);
    execute format('revoke all on function %s from authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
  end loop;
end $$;

-- ===================== TRIGGERS =====================
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.attendance_edit_requests FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_ntf_att_edit AFTER INSERT OR UPDATE ON public.attendance_edit_requests FOR EACH ROW EXECUTE FUNCTION trg_notify_att_edit();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.attendance_records FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_guard_attendance BEFORE INSERT ON public.attendance_records FOR EACH ROW EXECUTE FUNCTION guard_attendance_insert();
CREATE TRIGGER trg_ntf_attendance AFTER INSERT ON public.attendance_records FOR EACH ROW EXECUTE FUNCTION trg_notify_attendance();
CREATE TRIGGER trg_opm_sv_attendance AFTER INSERT ON public.attendance_records FOR EACH ROW EXECUTE FUNCTION tg_opm_sv_attendance();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.card_handover FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.client_violations FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.complaints FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_ntf_complaint AFTER INSERT ON public.complaints FOR EACH ROW EXECUTE FUNCTION trg_notify_complaint();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.daily_presence FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_notify_double_shift AFTER INSERT ON public.daily_presence FOR EACH ROW EXECUTE FUNCTION notify_double_shift();
CREATE TRIGGER trg_presence_window BEFORE INSERT OR DELETE OR UPDATE ON public.daily_presence FOR EACH ROW EXECUTE FUNCTION enforce_presence_window();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.delivery_units FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_guard_delivery BEFORE INSERT OR DELETE OR UPDATE ON public.delivery_units FOR EACH ROW EXECUTE FUNCTION guard_delivery_writes();
CREATE TRIGGER trg_ntf_delivery AFTER INSERT ON public.delivery_units FOR EACH ROW EXECUTE FUNCTION trg_notify_delivery();
CREATE TRIGGER trg_ntf_session AFTER INSERT ON public.distribution_sessions FOR EACH ROW EXECUTE FUNCTION trg_notify_session();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.emergency_alerts FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_ntf_emergency AFTER INSERT ON public.emergency_alerts FOR EACH ROW EXECUTE FUNCTION trg_notify_emergency();
CREATE TRIGGER trg_guard_svc_sv BEFORE INSERT OR DELETE OR UPDATE ON public.facade_works FOR EACH ROW EXECUTE FUNCTION guard_svc_sv_writes();
CREATE TRIGGER trg_opm_sv_facade_done AFTER UPDATE OF status ON public.facade_works FOR EACH ROW EXECUTE FUNCTION tg_opm_sv_facade_done();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.hk_labor_distribution FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_assign_window BEFORE INSERT OR DELETE OR UPDATE ON public.hk_supervisor_assignments FOR EACH ROW EXECUTE FUNCTION enforce_assign_window();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.hk_supervisor_assignments FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_ntf_sup_asg AFTER INSERT ON public.hk_supervisor_assignments FOR EACH ROW EXECUTE FUNCTION trg_notify_sup_asg();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.hk_worker_counts FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_assign_window BEFORE INSERT OR DELETE OR UPDATE ON public.hk_zone_assignments FOR EACH ROW EXECUTE FUNCTION enforce_assign_window();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.hk_zone_assignments FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_ntf_zone_asg AFTER INSERT ON public.hk_zone_assignments FOR EACH ROW EXECUTE FUNCTION trg_notify_zone_asg();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.manpower_settings FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.modification_requests FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.paid_service_orders FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_guard_svc_sv BEFORE INSERT OR DELETE OR UPDATE ON public.paid_service_orders FOR EACH ROW EXECUTE FUNCTION guard_svc_sv_writes();
CREATE TRIGGER trg_ntf_order AFTER INSERT OR UPDATE ON public.paid_service_orders FOR EACH ROW EXECUTE FUNCTION trg_notify_order();
CREATE TRIGGER trg_opm_sv_facade_order_done AFTER UPDATE OF status ON public.paid_service_orders FOR EACH ROW EXECUTE FUNCTION tg_opm_sv_facade_order_done();
CREATE TRIGGER trg_orders_csat_guard BEFORE UPDATE ON public.paid_service_orders FOR EACH ROW EXECUTE FUNCTION tg_orders_csat_guard();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.pest_control_requests FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_guard_svc_sv BEFORE INSERT OR DELETE OR UPDATE ON public.pest_control_requests FOR EACH ROW EXECUTE FUNCTION guard_svc_sv_writes();
CREATE TRIGGER trg_opm_sv_pest_done AFTER UPDATE OF status ON public.pest_control_requests FOR EACH ROW EXECUTE FUNCTION tg_opm_sv_pest_done();
CREATE TRIGGER trg_pest_req_notify_sv AFTER INSERT ON public.pest_control_requests FOR EACH ROW EXECUTE FUNCTION pest_req_notify_sv();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.pest_schedule_done FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.pest_schedule_rows FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_guard_profile_self_edit BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION guard_profile_self_edit();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.side_service_units FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_mr_sync_unit AFTER DELETE OR UPDATE ON public.side_service_units FOR EACH ROW EXECUTE FUNCTION mr_sync_from_unit();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.supplier_invoices FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.supplier_kpi FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.suppliers FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER svc_items_log_trg AFTER UPDATE OF done ON public.svc_items FOR EACH ROW EXECUTE FUNCTION log_svc_item_change();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.svc_items FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_guard_svc_items BEFORE INSERT OR DELETE OR UPDATE ON public.svc_items FOR EACH ROW EXECUTE FUNCTION guard_svc_items();
CREATE TRIGGER trg_notify_svc_item AFTER UPDATE ON public.svc_items FOR EACH ROW EXECUTE FUNCTION trg_notify_svc_item();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.svc_lists FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_svc_lists_cycle BEFORE INSERT OR UPDATE OF name, service ON public.svc_lists FOR EACH ROW EXECUTE FUNCTION svc_lists_set_cycle();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.task_items FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_guard_task_items BEFORE INSERT OR DELETE OR UPDATE ON public.task_items FOR EACH ROW EXECUTE FUNCTION guard_task_defs();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.task_lists FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_guard_task_lists BEFORE INSERT OR DELETE OR UPDATE ON public.task_lists FOR EACH ROW EXECUTE FUNCTION guard_task_defs();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.task_run_items FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.task_runs FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_guard_closed_task_run BEFORE UPDATE ON public.task_runs FOR EACH ROW EXECUTE FUNCTION guard_closed_task_run();
CREATE TRIGGER trg_ntf_task_run AFTER UPDATE ON public.task_runs FOR EACH ROW EXECUTE FUNCTION trg_notify_task_run();
CREATE TRIGGER trg_opm_sv_task_done AFTER UPDATE OF status ON public.task_runs FOR EACH ROW EXECUTE FUNCTION tg_opm_sv_task_done();
CREATE TRIGGER trg_task_run_assigned_at BEFORE UPDATE OF assigned_to ON public.task_runs FOR EACH ROW EXECUTE FUNCTION tg_task_run_assigned_at();
CREATE TRIGGER trg_task_run_senior_complete BEFORE UPDATE OF status, review_status ON public.task_runs FOR EACH ROW EXECUTE FUNCTION tg_task_run_senior_complete();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.unit_notes FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.urgent_tasks FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_ntf_urgent AFTER INSERT OR UPDATE ON public.urgent_tasks FOR EACH ROW EXECUTE FUNCTION trg_notify_urgent();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.user_qr_tokens FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.verify_checks FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_verify_call AFTER INSERT ON public.verify_checks FOR EACH ROW EXECUTE FUNCTION verify_notify_call();
CREATE TRIGGER trg_verify_checks_guard BEFORE UPDATE ON public.verify_checks FOR EACH ROW EXECUTE FUNCTION verify_checks_guard();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.verify_sessions FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_verify_enrolled AFTER UPDATE ON public.verify_sessions FOR EACH ROW EXECUTE FUNCTION verify_notify_enrolled();
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON public.verify_settings FOR EACH ROW EXECUTE FUNCTION audit_row();
CREATE TRIGGER trg_guard_svc_sv BEFORE INSERT OR DELETE OR UPDATE ON public.waste_removal_jobs FOR EACH ROW EXECUTE FUNCTION guard_svc_sv_writes();

-- ===================== AUTH TRIGGER =====================
-- أول مستخدم يتسجل بيبقى admin تلقائيًا (من دالة handle_new_user)، والباقي supervisor.
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();
