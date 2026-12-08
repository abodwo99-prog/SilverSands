-- =====================================================================
-- Silversands — صلاحيات الـ Data API (شغّله بعد 04، وكمان لو ظهر "permission denied")
-- من 30 مايو 2026 Supabase بطّلت تدّي الجداول الجديدة صلاحيات تلقائية لـ anon/authenticated/service_role،
-- فالتطبيق ما بيقدرش يقرا أي جدول (والصفحة بتفضل على "جارِ التحميل") لحد ما نعمل GRANT.
-- الأمان الفعلي لسه من الـ RLS والـ policies (ملف 03).
-- =====================================================================

-- الجداول: المستخدم المسجّل (authenticated) والـ Edge Functions (service_role) بس.
-- anon (الزائر من غير دخول) ملوش أي صلاحية على الجداول؛ صفحة طلب العميل شغّالة بدوال RPC بس.
grant usage on schema public to anon, authenticated, service_role;
grant select, insert, update, delete on all tables in schema public to authenticated, service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;

-- أي جدول/سيكوانس يتعمل بعد كده من SQL Editor ياخد نفس الصلاحيات تلقائيًا
alter default privileges in schema public grant select, insert, update, delete on tables to authenticated, service_role;
alter default privileges in schema public grant usage, select on sequences to authenticated, service_role;

-- الدوال: تنفيذ للكل الأول، وبعدين نرجّع التقييد الأصلي للدوال الحساسة (تحت)
grant execute on all functions in schema public to anon, authenticated, service_role;

-- ===== التقييد الأصلي لصلاحيات تنفيذ الدوال الحساسة =====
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
