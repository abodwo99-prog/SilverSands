-- =====================================================================
-- Silversands — Realtime + المهام المجدولة (pg_cron)
-- شغّله في Supabase → SQL Editor.
-- =====================================================================

-- ===================== REALTIME =====================
do $$ declare t text; begin
  foreach t in array array['attendance_records', 'checklist_instances', 'complaints', 'daily_presence', 'delivery_units', 'distribution_sessions', 'facade_works', 'installation_works', 'location_assignments', 'paid_service_orders', 'pest_control_requests', 'supplier_invoices', 'waste_removal_jobs', 'zone_assignments'] loop
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- ===================== CRON =====================
-- لو ظهر خطأ على pg_cron: فعّله من Dashboard → Database → Extensions ثم شغّل الملف تاني.
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule('purge_old_violations', '0 1 * * *', 'select public.purge_old_violations()');
select cron.schedule('reset_facade_cycles', '5 21 * * *', 'select public.reset_facade_cycles()');
select cron.schedule('reset_waste_daily', '5 22 * * *', 'select public.reset_waste_daily()');
select cron.schedule('notify-missed-tasks', '* * * * *', 'select public.notify_missed_tasks()');
select cron.schedule('verify-run-due', '* * * * *', 'select public.verify_run_due()');
select cron.schedule('verify-cleanup', '5 * * * *', 'select public.verify_cleanup()');
select cron.schedule('audit-cleanup', '30 3 * * *', 'select public.audit_cleanup()');
