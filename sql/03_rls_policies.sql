-- =====================================================================
-- Silversands — Row Level Security + الـ policies
-- شغّله في Supabase → SQL Editor.
-- =====================================================================

alter table public.attendance_edit_requests enable row level security;
alter table public.attendance_records enable row level security;
alter table public.audit_log enable row level security;
alter table public.availability_exceptions enable row level security;
alter table public.budget enable row level security;
alter table public.card_handover enable row level security;
alter table public.checklist_definitions enable row level security;
alter table public.checklist_instances enable row level security;
alter table public.client_call_log enable row level security;
alter table public.client_edit_log enable row level security;
alter table public.client_violation_photos enable row level security;
alter table public.client_violations enable row level security;
alter table public.complaints enable row level security;
alter table public.daily_presence enable row level security;
alter table public.daily_reports enable row level security;
alter table public.delivery_units enable row level security;
alter table public.distribution_sessions enable row level security;
alter table public.emergency_alerts enable row level security;
alter table public.facade_works enable row level security;
alter table public.finance_monthly_settings enable row level security;
alter table public.fm_monthly_inputs enable row level security;
alter table public.hk_labor_distribution enable row level security;
alter table public.hk_supervisor_assignments enable row level security;
alter table public.hk_worker_counts enable row level security;
alter table public.hk_zone_assignments enable row level security;
alter table public.hk_zone_tasks enable row level security;
alter table public.hk_zones enable row level security;
alter table public.installation_works enable row level security;
alter table public.location_assignments enable row level security;
alter table public.location_audit_visits enable row level security;
alter table public.locations enable row level security;
alter table public.login_events enable row level security;
alter table public.manpower_settings enable row level security;
alter table public.modification_requests enable row level security;
alter table public.notifications enable row level security;
alter table public.opm_reviews enable row level security;
alter table public.paid_service_orders enable row level security;
alter table public.pest_control_requests enable row level security;
alter table public.pest_schedule_done enable row level security;
alter table public.pest_schedule_rows enable row level security;
alter table public.profiles enable row level security;
alter table public.push_subscriptions enable row level security;
alter table public.rfp_drafts enable row level security;
alter table public.side_service_units enable row level security;
alter table public.supplier_invoices enable row level security;
alter table public.supplier_kpi enable row level security;
alter table public.suppliers enable row level security;
alter table public.svc_item_log enable row level security;
alter table public.svc_items enable row level security;
alter table public.svc_lists enable row level security;
alter table public.svc_presence enable row level security;
alter table public.task_items enable row level security;
alter table public.task_lists enable row level security;
alter table public.task_run_items enable row level security;
alter table public.task_runs enable row level security;
alter table public.unit_clients enable row level security;
alter table public.unit_notes enable row level security;
alter table public.urgent_tasks enable row level security;
alter table public.user_qr_tokens enable row level security;
alter table public.verify_checks enable row level security;
alter table public.verify_faces enable row level security;
alter table public.verify_sessions enable row level security;
alter table public.verify_settings enable row level security;
alter table public.waste_removal_jobs enable row level security;
alter table public.zone_assignments enable row level security;
alter table public.zones enable row level security;

-- ===================== POLICIES =====================
create policy aer_delete on public.attendance_edit_requests as PERMISSIVE for DELETE to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy aer_insert on public.attendance_edit_requests as PERMISSIVE for INSERT to authenticated with check ((requested_by = auth.uid()));
create policy aer_select on public.attendance_edit_requests as PERMISSIVE for SELECT to authenticated using (true);
create policy aer_update on public.attendance_edit_requests as PERMISSIVE for UPDATE to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy opm_sv_select on public.attendance_edit_requests as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy att_update_admin_opm on public.attendance_records as PERMISSIVE for UPDATE to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy "delete attendance" on public.attendance_records as PERMISSIVE for DELETE to public using (is_admin_or_opm());
create policy "insert attendance" on public.attendance_records as PERMISSIVE for INSERT to public with check ((is_admin_or_opm() OR (my_role() = ANY (ARRAY['hk_admin'::text, 'contractor_manager'::text, 'contractor_admin'::text]))));
create policy opm_sv_select on public.attendance_records as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "read attendance" on public.attendance_records as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "update attendance" on public.attendance_records as PERMISSIVE for UPDATE to public using (is_admin_or_opm());
create policy audit_sel on public.audit_log as PERMISSIVE for SELECT to authenticated using ((audit_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy "manage availability" on public.availability_exceptions as PERMISSIVE for ALL to public using (is_admin_or_opm()) with check (is_admin_or_opm());
create policy "read availability" on public.availability_exceptions as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy budget_own on public.budget as PERMISSIVE for ALL to authenticated using ((user_id = auth.uid())) with check ((user_id = auth.uid()));
create policy card_handover_select on public.card_handover as PERMISSIVE for SELECT to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_admin'::text, 'hk_manager'::text])));
create policy card_handover_write on public.card_handover as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_admin'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_admin'::text])));
create policy "delete checklist defs" on public.checklist_definitions as PERMISSIVE for DELETE to public using (is_admin());
create policy "manage checklist defs" on public.checklist_definitions as PERMISSIVE for INSERT to public with check ((is_admin_or_opm() OR (my_role() = 'hk_admin'::text)));
create policy "read checklist defs" on public.checklist_definitions as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "update checklist defs" on public.checklist_definitions as PERMISSIVE for UPDATE to public using ((is_admin_or_opm() OR (my_role() = 'hk_admin'::text)));
create policy "delete checklist instances" on public.checklist_instances as PERMISSIVE for DELETE to public using (is_admin());
create policy "insert checklist instances" on public.checklist_instances as PERMISSIVE for INSERT to public with check ((auth.role() = 'authenticated'::text));
create policy "read checklist instances" on public.checklist_instances as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "update checklist instances" on public.checklist_instances as PERMISSIVE for UPDATE to public using ((auth.role() = 'authenticated'::text));
create policy client_violation_photos_delete on public.client_violation_photos as PERMISSIVE for DELETE to authenticated using ((EXISTS ( SELECT 1
   FROM client_violations v
  WHERE ((v.id = client_violation_photos.violation_id) AND (v.created_by = auth.uid())))));
create policy client_violation_photos_insert on public.client_violation_photos as PERMISSIVE for INSERT to authenticated with check ((EXISTS ( SELECT 1
   FROM client_violations v
  WHERE ((v.id = client_violation_photos.violation_id) AND (v.created_by = auth.uid())))));
create policy client_violation_photos_select on public.client_violation_photos as PERMISSIVE for SELECT to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text, 'hk_senior_supervisor'::text, 'supervisor'::text])));
create policy client_violation_photos_update on public.client_violation_photos as PERMISSIVE for UPDATE to authenticated using ((EXISTS ( SELECT 1
   FROM client_violations v
  WHERE ((v.id = client_violation_photos.violation_id) AND (v.created_by = auth.uid()))))) with check ((EXISTS ( SELECT 1
   FROM client_violations v
  WHERE ((v.id = client_violation_photos.violation_id) AND (v.created_by = auth.uid())))));
create policy opm_sv_all on public.client_violation_photos as PERMISSIVE for ALL to authenticated using ((zw_role() = 'opm_sv'::text)) with check ((zw_role() = 'opm_sv'::text));
create policy viol_photos_admin_all on public.client_violation_photos as PERMISSIVE for ALL to authenticated using ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['admin'::text, 'opm'::text])))))) with check ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['admin'::text, 'opm'::text]))))));
create policy client_violations_delete on public.client_violations as PERMISSIVE for DELETE to authenticated using ((created_by = auth.uid()));
create policy client_violations_insert on public.client_violations as PERMISSIVE for INSERT to authenticated with check (((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text, 'hk_senior_supervisor'::text, 'supervisor'::text])) AND (created_by = auth.uid())));
create policy client_violations_select on public.client_violations as PERMISSIVE for SELECT to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text, 'hk_senior_supervisor'::text, 'supervisor'::text])));
create policy client_violations_update on public.client_violations as PERMISSIVE for UPDATE to authenticated using ((created_by = auth.uid())) with check ((created_by = auth.uid()));
create policy opm_sv_all on public.client_violations as PERMISSIVE for ALL to authenticated using ((zw_role() = 'opm_sv'::text)) with check ((zw_role() = 'opm_sv'::text));
create policy viol_admin_all on public.client_violations as PERMISSIVE for ALL to authenticated using ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['admin'::text, 'opm'::text])))))) with check ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['admin'::text, 'opm'::text]))))));
create policy "manage complaints" on public.complaints as PERMISSIVE for ALL to public using (is_admin_or_opm()) with check (is_admin_or_opm());
create policy opm_sv_select on public.complaints as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "read complaints" on public.complaints as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy dist_read_presence on public.daily_presence as PERMISSIVE for SELECT to authenticated using (true);
create policy dist_write_presence on public.daily_presence as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_admin'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_admin'::text])));
create policy "manage presence" on public.daily_presence as PERMISSIVE for ALL to public using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_admin'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_admin'::text])));
create policy opm_sv_select on public.daily_presence as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "read presence" on public.daily_presence as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy daily_reports_admin_delete on public.daily_reports as PERMISSIVE for DELETE to authenticated using ((EXISTS ( SELECT 1
   FROM profiles pr
  WHERE ((pr.id = auth.uid()) AND (pr.role = ANY (ARRAY['admin'::text, 'opm'::text]))))));
create policy daily_reports_select on public.daily_reports as PERMISSIVE for SELECT to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy "delete deliveries admin" on public.delivery_units as PERMISSIVE for DELETE to public using (is_admin_or_opm());
create policy delivery_units_sup_window_select on public.delivery_units as PERMISSIVE for SELECT to authenticated using (((my_role() = 'supervisor'::text) AND ((date >= ((now() AT TIME ZONE 'Africa/Cairo'::text))::date) AND (date <= (((now() AT TIME ZONE 'Africa/Cairo'::text))::date + 2)))));
create policy delivery_units_sup_window_update on public.delivery_units as PERMISSIVE for UPDATE to authenticated using (((my_role() = 'supervisor'::text) AND ((date >= ((now() AT TIME ZONE 'Africa/Cairo'::text))::date) AND (date <= (((now() AT TIME ZONE 'Africa/Cairo'::text))::date + 2))))) with check (((my_role() = 'supervisor'::text) AND ((date >= ((now() AT TIME ZONE 'Africa/Cairo'::text))::date) AND (date <= (((now() AT TIME ZONE 'Africa/Cairo'::text))::date + 2)))));
create policy "manage deliveries admin" on public.delivery_units as PERMISSIVE for INSERT to public with check ((is_admin_or_opm() OR (my_role() = 'hk_admin'::text)));
create policy opm_sv_select on public.delivery_units as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "read deliveries" on public.delivery_units as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy sv_update_delivery on public.delivery_units as PERMISSIVE for UPDATE to authenticated using ((my_role() = 'supervisor'::text)) with check ((my_role() = 'supervisor'::text));
create policy "update deliveries" on public.delivery_units as PERMISSIVE for UPDATE to public using ((is_admin_or_opm() OR (my_role() = ANY (ARRAY['hk_admin'::text, 'hk_senior_supervisor'::text])) OR (assigned_supervisor_id = auth.uid())));
create policy dist_read_sessions on public.distribution_sessions as PERMISSIVE for SELECT to authenticated using (true);
create policy dist_write_sessions on public.distribution_sessions as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text])));
create policy "manage sessions" on public.distribution_sessions as PERMISSIVE for ALL to public using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text])));
create policy opm_sv_select on public.distribution_sessions as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "read sessions" on public.distribution_sessions as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy em_delete_admin on public.emergency_alerts as PERMISSIVE for DELETE to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy em_update_admin on public.emergency_alerts as PERMISSIVE for UPDATE to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy "emergency_alerts read" on public.emergency_alerts as PERMISSIVE for SELECT to authenticated using (true);
create policy "create facade" on public.facade_works as PERMISSIVE for INSERT to public with check (is_admin_or_opm());
create policy "delete facade" on public.facade_works as PERMISSIVE for DELETE to public using (is_admin_or_opm());
create policy fsv_read_works on public.facade_works as PERMISSIVE for SELECT to authenticated using ((my_role() = 'facade_sv'::text));
create policy fsv_upd_works on public.facade_works as PERMISSIVE for UPDATE to authenticated using ((my_role() = 'facade_sv'::text)) with check ((my_role() = 'facade_sv'::text));
create policy opm_sv_select on public.facade_works as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "read facade" on public.facade_works as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "update facade" on public.facade_works as PERMISSIVE for UPDATE to public using ((auth.role() = 'authenticated'::text));
create policy fms_delete on public.finance_monthly_settings as PERMISSIVE for DELETE to authenticated using ((COALESCE(mr_role(), ''::text) = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy fms_insert on public.finance_monthly_settings as PERMISSIVE for INSERT to authenticated with check ((COALESCE(mr_role(), ''::text) = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy fms_select on public.finance_monthly_settings as PERMISSIVE for SELECT to authenticated using ((COALESCE(mr_role(), ''::text) = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy fms_update on public.finance_monthly_settings as PERMISSIVE for UPDATE to authenticated using ((COALESCE(mr_role(), ''::text) = ANY (ARRAY['admin'::text, 'opm'::text]))) with check ((COALESCE(mr_role(), ''::text) = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy fm_inputs_admin_opm on public.fm_monthly_inputs as PERMISSIVE for ALL to authenticated using ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['admin'::text, 'opm'::text])))))) with check ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['admin'::text, 'opm'::text]))))));
create policy labor_all on public.hk_labor_distribution as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy hk_supervisor_assignments_read on public.hk_supervisor_assignments as PERMISSIVE for SELECT to authenticated using (true);
create policy hk_supervisor_assignments_write on public.hk_supervisor_assignments as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['hk_manager'::text, 'admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['hk_manager'::text, 'admin'::text, 'opm'::text])));
create policy opm_sv_select on public.hk_supervisor_assignments as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy opm_sv_select on public.hk_worker_counts as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy wc_insert on public.hk_worker_counts as PERMISSIVE for INSERT to authenticated with check (((supervisor_id = auth.uid()) AND (my_role() = 'supervisor'::text)));
create policy wc_read on public.hk_worker_counts as PERMISSIVE for SELECT to authenticated using (true);
create policy wc_update on public.hk_worker_counts as PERMISSIVE for UPDATE to authenticated using ((supervisor_id = auth.uid())) with check ((supervisor_id = auth.uid()));
create policy hk_zone_assignments_read on public.hk_zone_assignments as PERMISSIVE for SELECT to authenticated using (true);
create policy hk_zone_assignments_write on public.hk_zone_assignments as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['hk_manager'::text, 'admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['hk_manager'::text, 'admin'::text, 'opm'::text])));
create policy opm_sv_select on public.hk_zone_assignments as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy hk_zone_tasks_read on public.hk_zone_tasks as PERMISSIVE for SELECT to authenticated using (true);
create policy hk_zone_tasks_write on public.hk_zone_tasks as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy opm_sv_select on public.hk_zone_tasks as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy hk_zones_read on public.hk_zones as PERMISSIVE for SELECT to authenticated using (true);
create policy hk_zones_write on public.hk_zones as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy opm_sv_select on public.hk_zones as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "create installs" on public.installation_works as PERMISSIVE for INSERT to public with check ((is_admin_or_opm() OR (my_role() = 'hk_admin'::text)));
create policy "delete installs" on public.installation_works as PERMISSIVE for DELETE to public using (is_admin_or_opm());
create policy "read installs" on public.installation_works as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "update installs" on public.installation_works as PERMISSIVE for UPDATE to public using ((is_admin_or_opm() OR (my_role() = ANY (ARRAY['contractor_manager'::text, 'hk_senior_supervisor'::text]))));
create policy dist_read_loc_assign on public.location_assignments as PERMISSIVE for SELECT to authenticated using (true);
create policy dist_write_loc_assign on public.location_assignments as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text, 'hk_senior_supervisor'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text, 'hk_senior_supervisor'::text])));
create policy "manage location assignments" on public.location_assignments as PERMISSIVE for ALL to public using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_senior_supervisor'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_senior_supervisor'::text])));
create policy "read location assignments" on public.location_assignments as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "create audit visits" on public.location_audit_visits as PERMISSIVE for INSERT to public with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_senior_supervisor'::text])));
create policy "read audit visits" on public.location_audit_visits as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "admin delete locations" on public.locations as PERMISSIVE for DELETE to public using (is_admin());
create policy "admin update locations" on public.locations as PERMISSIVE for UPDATE to public using (is_admin());
create policy "admin write locations" on public.locations as PERMISSIVE for INSERT to public with check (is_admin());
create policy "auth read locations" on public.locations as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy manpower_settings_all on public.manpower_settings as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy opm_sv_select on public.manpower_settings as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy modreq_sel on public.modification_requests as PERMISSIVE for SELECT to authenticated using ((mr_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy ntf_delete on public.notifications as PERMISSIVE for DELETE to authenticated using ((user_id = auth.uid()));
create policy ntf_select on public.notifications as PERMISSIVE for SELECT to authenticated using ((user_id = auth.uid()));
create policy ntf_update on public.notifications as PERMISSIVE for UPDATE to authenticated using ((user_id = auth.uid())) with check ((user_id = auth.uid()));
create policy opm_reviews_select on public.opm_reviews as PERMISSIVE for SELECT to authenticated using ((auth.uid() IS NOT NULL));
create policy "create orders" on public.paid_service_orders as PERMISSIVE for INSERT to public with check ((is_admin_or_opm() OR (my_role() = ANY (ARRAY['fm_dispatcher'::text, 'hk_admin'::text]))));
create policy "delete orders" on public.paid_service_orders as PERMISSIVE for DELETE to public using (is_admin_or_opm());
create policy fsv_read_orders on public.paid_service_orders as PERMISSIVE for SELECT to authenticated using (((my_role() = 'facade_sv'::text) AND (order_type = 'facade_cleaning'::text)));
create policy fsv_upd_orders on public.paid_service_orders as PERMISSIVE for UPDATE to authenticated using (((my_role() = 'facade_sv'::text) AND (order_type = 'facade_cleaning'::text))) with check (((my_role() = 'facade_sv'::text) AND (order_type = 'facade_cleaning'::text)));
create policy opm_sv_select on public.paid_service_orders as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "read orders" on public.paid_service_orders as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy sv_update_orders on public.paid_service_orders as PERMISSIVE for UPDATE to authenticated using ((my_role() = 'supervisor'::text)) with check ((my_role() = 'supervisor'::text));
create policy "update orders" on public.paid_service_orders as PERMISSIVE for UPDATE to public using ((is_admin_or_opm() OR (my_role() = ANY (ARRAY['fm_dispatcher'::text, 'hk_admin'::text, 'hk_senior_supervisor'::text])) OR (assigned_supervisor_id = auth.uid())));
create policy "create pest" on public.pest_control_requests as PERMISSIVE for INSERT to public with check (is_admin_or_opm_or_dispatcher());
create policy "delete pest" on public.pest_control_requests as PERMISSIVE for DELETE to public using (is_admin_or_opm());
create policy opm_sv_select on public.pest_control_requests as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy pest_sv_select on public.pest_control_requests as PERMISSIVE for SELECT to authenticated using ((COALESCE(mr_role(), ''::text) = 'pest_sv'::text));
create policy pest_sv_update on public.pest_control_requests as PERMISSIVE for UPDATE to authenticated using ((COALESCE(mr_role(), ''::text) = 'pest_sv'::text)) with check ((COALESCE(mr_role(), ''::text) = 'pest_sv'::text));
create policy psv_read_pest on public.pest_control_requests as PERMISSIVE for SELECT to authenticated using ((my_role() = 'pest_sv'::text));
create policy psv_upd_pest on public.pest_control_requests as PERMISSIVE for UPDATE to authenticated using ((my_role() = 'pest_sv'::text)) with check ((my_role() = 'pest_sv'::text));
create policy "read pest" on public.pest_control_requests as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "update pest" on public.pest_control_requests as PERMISSIVE for UPDATE to public using ((is_admin_or_opm_or_dispatcher() OR (assigned_supervisor_id = auth.uid())));
create policy opm_sv_select on public.pest_schedule_done as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy pest_schedule_done_delete on public.pest_schedule_done as PERMISSIVE for DELETE to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'pest_sv'::text])));
create policy pest_schedule_done_insert on public.pest_schedule_done as PERMISSIVE for INSERT to authenticated with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'pest_sv'::text])));
create policy pest_schedule_done_select on public.pest_schedule_done as PERMISSIVE for SELECT to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'pest_sv'::text])));
create policy opm_sv_select on public.pest_schedule_rows as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy pest_schedule_rows_select on public.pest_schedule_rows as PERMISSIVE for SELECT to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'pest_sv'::text])));
create policy pest_schedule_rows_write on public.pest_schedule_rows as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy "admin update any profile" on public.profiles as PERMISSIVE for UPDATE to public using (is_admin());
create policy "read all profiles" on public.profiles as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "update own profile" on public.profiles as PERMISSIVE for UPDATE to public using ((auth.uid() = id));
create policy rfp_drafts_own on public.rfp_drafts as PERMISSIVE for ALL to authenticated using ((user_id = auth.uid())) with check ((user_id = auth.uid()));
create policy opm_sv_select on public.side_service_units as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy ss_admin_all on public.side_service_units as PERMISSIVE for ALL to authenticated using ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['admin'::text, 'opm'::text])))))) with check ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['admin'::text, 'opm'::text]))))));
create policy ss_select on public.side_service_units as PERMISSIVE for SELECT to authenticated using (true);
create policy ss_supervisor_update on public.side_service_units as PERMISSIVE for UPDATE to authenticated using ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'supervisor'::text))))) with check ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'supervisor'::text)))));
create policy "manage invoices" on public.supplier_invoices as PERMISSIVE for ALL to public using (is_admin_or_opm()) with check (is_admin_or_opm());
create policy "read invoices" on public.supplier_invoices as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "manage kpi" on public.supplier_kpi as PERMISSIVE for ALL to public using (is_admin_or_opm()) with check (is_admin_or_opm());
create policy "read kpi" on public.supplier_kpi as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "manage suppliers" on public.suppliers as PERMISSIVE for ALL to public using (is_admin_or_opm()) with check (is_admin_or_opm());
create policy "read suppliers" on public.suppliers as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy opm_sv_select on public.svc_item_log as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy svc_item_log_select on public.svc_item_log as PERMISSIVE for SELECT to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy opm_sv_select on public.svc_items as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy svci_delete on public.svc_items as PERMISSIVE for DELETE to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy svci_insert on public.svc_items as PERMISSIVE for INSERT to authenticated with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy svci_read on public.svc_items as PERMISSIVE for SELECT to authenticated using (true);
create policy svci_update on public.svc_items as PERMISSIVE for UPDATE to authenticated using (((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])) OR (my_role() = svc_role(service)))) with check (((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])) OR (my_role() = svc_role(service))));
create policy opm_sv_select on public.svc_lists as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy svcl_read on public.svc_lists as PERMISSIVE for SELECT to authenticated using (true);
create policy svcl_write on public.svc_lists as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy opm_sv_select on public.svc_presence as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy svcp_insert on public.svc_presence as PERMISSIVE for INSERT to authenticated with check (((user_id = auth.uid()) AND (my_role() = svc_role(service))));
create policy svcp_read on public.svc_presence as PERMISSIVE for SELECT to authenticated using (((my_role() = ANY (ARRAY['admin'::text, 'opm'::text])) OR (user_id = auth.uid())));
create policy opm_sv_select on public.task_items as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "task_items auth all" on public.task_items as PERMISSIVE for ALL to authenticated using (true) with check (true);
create policy opm_sv_select on public.task_lists as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "task_lists auth all" on public.task_lists as PERMISSIVE for ALL to authenticated using (true) with check (true);
create policy opm_sv_select on public.task_run_items as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "task_run_items auth all" on public.task_run_items as PERMISSIVE for ALL to authenticated using (true) with check (true);
create policy opm_sv_select on public.task_runs as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "task_runs auth all" on public.task_runs as PERMISSIVE for ALL to authenticated using (true) with check (true);
create policy "create unit notes" on public.unit_notes as PERMISSIVE for INSERT to public with check ((auth.role() = 'authenticated'::text));
create policy "delete unit notes" on public.unit_notes as PERMISSIVE for DELETE to public using (is_admin_or_opm());
create policy opm_sv_select on public.unit_notes as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "read unit notes" on public.unit_notes as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy opm_sv_select on public.units_master as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy urg_delete on public.urgent_tasks as PERMISSIVE for DELETE to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'fm_dispatcher'::text])));
create policy urg_insert on public.urgent_tasks as PERMISSIVE for INSERT to authenticated with check (((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'fm_dispatcher'::text])) AND (created_by = auth.uid())));
create policy urg_read on public.urgent_tasks as PERMISSIVE for SELECT to authenticated using (true);
create policy urg_update on public.urgent_tasks as PERMISSIVE for UPDATE to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'fm_dispatcher'::text, 'supervisor'::text, 'hk_senior_supervisor'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'fm_dispatcher'::text, 'supervisor'::text, 'hk_senior_supervisor'::text])));
create policy vc_del on public.verify_checks as PERMISSIVE for DELETE to authenticated using ((verify_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy vc_ins on public.verify_checks as PERMISSIVE for INSERT to authenticated with check ((verify_role() = ANY (ARRAY['admin'::text, 'opm'::text])));
create policy vc_sel on public.verify_checks as PERMISSIVE for SELECT to authenticated using (((verify_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text])) OR (supervisor_id = auth.uid())));
create policy vc_upd on public.verify_checks as PERMISSIVE for UPDATE to authenticated using (((verify_role() = ANY (ARRAY['admin'::text, 'opm'::text])) OR (supervisor_id = auth.uid()))) with check (((verify_role() = ANY (ARRAY['admin'::text, 'opm'::text])) OR (supervisor_id = auth.uid())));
create policy vf_sel on public.verify_faces as PERMISSIVE for SELECT to authenticated using ((verify_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text])));
create policy vf_sup_select_own on public.verify_faces as PERMISSIVE for SELECT to authenticated using ((owner_id = auth.uid()));
create policy vf_sup_update_own on public.verify_faces as PERMISSIVE for UPDATE to authenticated using ((owner_id = auth.uid())) with check ((owner_id = auth.uid()));
create policy vf_w on public.verify_faces as PERMISSIVE for ALL to authenticated using ((verify_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text]))) with check ((verify_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text])));
create policy vse_sel on public.verify_sessions as PERMISSIVE for SELECT to authenticated using (true);
create policy vse_w on public.verify_sessions as PERMISSIVE for ALL to authenticated using ((verify_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text]))) with check ((verify_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text])));
create policy vs_adm on public.verify_settings as PERMISSIVE for ALL to authenticated using ((verify_role() = 'admin'::text)) with check ((verify_role() = 'admin'::text));
create policy vs_sel on public.verify_settings as PERMISSIVE for SELECT to authenticated using (true);
create policy "create waste" on public.waste_removal_jobs as PERMISSIVE for INSERT to public with check (is_admin_or_opm());
create policy "delete waste" on public.waste_removal_jobs as PERMISSIVE for DELETE to public using (is_admin_or_opm());
create policy opm_sv_select on public.waste_removal_jobs as PERMISSIVE for SELECT to authenticated using ((zw_role() = 'opm_sv'::text));
create policy "read waste" on public.waste_removal_jobs as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy "update waste" on public.waste_removal_jobs as PERMISSIVE for UPDATE to public using ((is_admin_or_opm() OR (assigned_supervisor_id = auth.uid())));
create policy wsv_read_waste on public.waste_removal_jobs as PERMISSIVE for SELECT to authenticated using ((my_role() = 'waste_sv'::text));
create policy wsv_upd_waste on public.waste_removal_jobs as PERMISSIVE for UPDATE to authenticated using ((my_role() = 'waste_sv'::text)) with check ((my_role() = 'waste_sv'::text));
create policy dist_read_zone_assign on public.zone_assignments as PERMISSIVE for SELECT to authenticated using (true);
create policy dist_write_zone_assign on public.zone_assignments as PERMISSIVE for ALL to authenticated using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text])));
create policy "manage zone assignments" on public.zone_assignments as PERMISSIVE for ALL to public using ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text]))) with check ((my_role() = ANY (ARRAY['admin'::text, 'opm'::text, 'hk_manager'::text])));
create policy "read zone assignments" on public.zone_assignments as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));
create policy dist_read_zones on public.zones as PERMISSIVE for SELECT to authenticated using (true);
create policy "manage zones" on public.zones as PERMISSIVE for ALL to public using (is_admin_or_opm()) with check (is_admin_or_opm());
create policy "read zones" on public.zones as PERMISSIVE for SELECT to public using ((auth.role() = 'authenticated'::text));

-- ===================== units_master =====================
-- في النظام الأصلي كان RLS مقفول على الجدول ده (أي حد معاه الـ anon key كان يقدر يقرا ويعدّل).
-- هنا اتفعّل: القراءة للمسجّلين، والتعديل للإدارة/OPM بس. الاستيراد من SQL Editor/Table Editor بيشتغل عادي.
alter table public.units_master enable row level security;
create policy units_master_read on public.units_master as permissive for select to authenticated using (true);
create policy units_master_write on public.units_master as permissive for all to authenticated
  using (is_admin_or_opm()) with check (is_admin_or_opm());
