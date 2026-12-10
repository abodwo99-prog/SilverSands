-- =====================================================================
-- Silversands — Supabase schema (EMPTY: no units, clients, tasks or data)
-- شغّله مرة واحدة في Supabase → SQL Editor على مشروع جديد فاضي.
-- Tables are ordered so every foreign key resolves.
-- NOTE: columns like has_photo / has_pay_photo / has_contract are
-- GENERATED columns (the dump you sent showed them as DEFAULT).
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------- core
create table if not exists public.locations (
  id text primary key,
  name text not null,
  building text
);

create table if not exists public.profiles (
  id uuid primary key references auth.users(id),
  email text,
  full_name text,
  role text default 'supervisor' check (role = any (array['admin','opm','opm_sv','fm_dispatcher','supervisor','hk_manager','hk_admin','hk_senior_supervisor','facade_sv','pest_sv','waste_sv'])),
  active boolean default true,
  allowed_locations jsonb default '[]'::jsonb,
  created_at timestamptz default now(),
  -- الـ Edge Function admin-users بتكتب العمودين دول عند إنشاء مستخدم (مش ظاهرين في ملف الـ schema الأصلي)
  shift text default 'both',
  supervisor_type text default 'housekeeping'
);

create table if not exists public.availability_exceptions (
  id text primary key,
  supervisor_id uuid references public.profiles(id),
  date date not null,
  note text,
  created_at timestamptz default now()
);

-- ---------------------------------------------------------------- deliveries
create table if not exists public.delivery_units (
  id text primary key,
  unit_code text not null,
  date date not null,
  assigned_supervisor_id uuid references public.profiles(id),
  status text default 'scheduled' check (status = any (array['scheduled','in_progress','completed','postponed','cancelled'])),
  notes text,
  created_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  postpone_reason text,
  client_arrival_time text,
  special_instructions text
);

create table if not exists public.unit_notes (
  id text primary key,
  delivery_unit_id text references public.delivery_units(id),
  note text not null,
  photo text,
  created_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  has_photo boolean generated always as (coalesce(length(photo),0) > 0) stored
);

-- ---------------------------------------------------------------- paid services
create table if not exists public.paid_service_orders (
  id text primary key,
  order_type text not null check (order_type = any (array['soft_cleaning','deep_cleaning'])),
  scheduled_date date not null,
  scheduled_time text,
  client_info text,
  status text default 'scheduled' check (status = any (array['scheduled','in_progress','completed','postponed','cancelled'])),
  assigned_supervisor_id uuid references public.profiles(id),
  opm_notes text,
  created_by uuid references public.profiles(id),
  assigned_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  unit_code text,
  postpone_reason text,
  price numeric,
  payment_status text default 'unpaid',
  payment_photo text,
  approval_status text default 'approved',
  extra_reason text,
  approved_by uuid,
  approved_at timestamptz,
  cancel_reason text,
  has_pay_photo boolean generated always as (coalesce(length(payment_photo),0) > 0) stored,
  csat_score smallint check (csat_score is null or (csat_score >= 1 and csat_score <= 5)),
  csat_comment text,
  csat_by uuid,
  csat_at timestamptz,
  csat_q1 smallint check (csat_q1 is null or (csat_q1 >= 1 and csat_q1 <= 5)),
  csat_q2 smallint check (csat_q2 is null or (csat_q2 >= 1 and csat_q2 <= 5)),
  csat_q3 smallint check (csat_q3 is null or (csat_q3 >= 1 and csat_q3 <= 5)),
  csat_q4 smallint check (csat_q4 is null or (csat_q4 >= 1 and csat_q4 <= 5)),
  csat_q5 smallint check (csat_q5 is null or (csat_q5 >= 1 and csat_q5 <= 5)),
  csat_q6 smallint check (csat_q6 is null or (csat_q6 >= 1 and csat_q6 <= 5)),
  csat_avg numeric
);

create table if not exists public.installation_works (
  id text primary key,
  date date not null,
  shift text not null check (shift = any (array['morning','evening','emergency'])),
  description text not null,
  status text default 'scheduled' check (status = any (array['scheduled','completed','postponed'])),
  postpone_reason text,
  created_by uuid references public.profiles(id),
  updated_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

-- ---------------------------------------------------------------- checklists
create table if not exists public.checklist_definitions (
  id text primary key,
  name text not null,
  location_id text references public.locations(id),
  shift text not null default 'both' check (shift = any (array['morning','evening','both','emergency'])),
  valid_from time,
  valid_to time,
  active boolean default true,
  created_at timestamptz default now()
);

create table if not exists public.checklist_instances (
  id text primary key,
  date date not null,
  checklist_definition_id text references public.checklist_definitions(id),
  location_id text references public.locations(id),
  shift text not null,
  status text default 'incomplete' check (status = any (array['incomplete','completed'])),
  supervisor_id uuid references public.profiles(id),
  completed_at timestamptz,
  notes text,
  photo text,
  scanned boolean default false,
  supervisor_marked_done boolean default false,
  supervisor_marked_done_at timestamptz
);

-- ---------------------------------------------------------------- attendance
create table if not exists public.attendance_records (
  id text primary key,
  date date not null,
  shift text not null check (shift = any (array['morning','evening','emergency'])),
  site_manager_count integer default 0,
  site_admin_count integer default 0,
  senior_supervisor_count integer default 0,
  supervisor_count integer default 0,
  worker_count integer default 0,
  entered_by uuid references public.profiles(id),
  status text default 'approved' check (status = any (array['approved','pending'])),
  approved_by uuid references public.profiles(id),
  approved_at timestamptz,
  notes text,
  created_at timestamptz default now(),
  phase text default 'المرحلة 1'
);

create table if not exists public.attendance_edit_requests (
  id text primary key,
  record_id text not null,
  requested_by uuid,
  requester_name text,
  changes jsonb not null default '{}'::jsonb,
  reason text,
  status text not null default 'pending',
  created_at timestamptz not null default now(),
  decided_by uuid,
  decided_at timestamptz
);

-- ---------------------------------------------------------------- pest / facade / waste
create table if not exists public.pest_control_requests (
  id text primary key,
  unit_code text not null,
  service_type text not null check (service_type = any (array['full_service','inspection','flying_spray','crawling_spray','specialized_spray','rodent_control'])),
  scheduled_date date not null,
  scheduled_time text,
  status text default 'scheduled' check (status = any (array['scheduled','in_progress','completed'])),
  assigned_supervisor_id uuid references public.profiles(id),
  notes text,
  created_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  price numeric,
  payment_status text default 'unpaid',
  payment_photo text,
  has_pay_photo boolean generated always as (coalesce(length(payment_photo),0) > 0) stored
);

create table if not exists public.facade_works (
  id text primary key,
  date date not null,
  location_id text references public.locations(id),
  description text,
  status text default 'scheduled' check (status = any (array['scheduled','completed'])),
  photo text,
  completed_by uuid references public.profiles(id),
  completed_at timestamptz,
  created_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  has_photo boolean generated always as (coalesce(length(photo),0) > 0) stored
);

create table if not exists public.waste_removal_jobs (
  id text primary key,
  date date not null,
  description text not null,
  status text default 'scheduled' check (status = any (array['scheduled','completed','not_done'])),
  reason text,
  assigned_supervisor_id uuid references public.profiles(id),
  created_by uuid references public.profiles(id),
  updated_at timestamptz default now(),
  created_at timestamptz default now()
);

create table if not exists public.svc_lists (
  id text primary key,
  service text not null check (service = any (array['facade','pest','waste'])),
  name text not null,
  unit_label text,
  position integer not null default 0,
  created_by uuid,
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  completed_by uuid,
  last_reset_at timestamptz,
  cycle_days integer
);

create table if not exists public.svc_items (
  id text primary key,
  list_id text not null references public.svc_lists(id),
  service text not null check (service = any (array['facade','pest','waste'])),
  label text not null,
  position integer not null default 0,
  done boolean not null default false,
  done_at timestamptz,
  done_by uuid,
  done_by_name text,
  done_shift text,
  created_at timestamptz not null default now()
);

create table if not exists public.svc_presence (
  id text primary key,
  date date not null,
  service text not null check (service = any (array['facade','pest','waste'])),
  user_id uuid not null,
  person_name text not null,
  shift text not null,
  created_at timestamptz not null default now(),
  workers integer
);

create table if not exists public.svc_item_log (
  id bigint generated always as identity primary key,
  log_date date not null,
  service text not null,
  list_id text,
  list_name text,
  item_id text,
  label text,
  done_at timestamptz,
  done_by text,
  done_by_name text,
  done_shift text,
  created_at timestamptz not null default now()
);

create table if not exists public.pest_schedule_rows (
  id text primary key,
  phase text not null,
  weekday smallint not null,
  shift text not null,
  start_time text not null,
  end_time text not null,
  task text not null,
  position integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.pest_schedule_done (
  row_id text not null references public.pest_schedule_rows(id),
  date date not null,
  done_by uuid,
  done_by_name text,
  done_at timestamptz not null default now(),
  primary key (row_id, date)
);

-- ---------------------------------------------------------------- zones / distribution
create table if not exists public.zones (
  id text primary key,
  name text not null,
  location_ids jsonb default '[]'::jsonb,
  created_by uuid references public.profiles(id),
  created_at timestamptz default now()
);

create table if not exists public.distribution_sessions (
  id text primary key,
  date date not null unique,
  status text not null default 'presence' check (status = any (array['presence','zones','locations','done'])),
  started_by uuid references public.profiles(id),
  started_at timestamptz default now()
);

create table if not exists public.daily_presence (
  id text primary key,
  date date not null,
  user_id uuid references public.profiles(id),
  present boolean default true,
  marked_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  scope text default 'general_areas' check (scope = any (array['units','general_areas'])),
  actual_name text,
  shift text not null default 'morning',
  moved_to_evening boolean not null default false
);

create table if not exists public.zone_assignments (
  id text primary key,
  date date not null,
  zone_id text references public.zones(id),
  senior_supervisor_id uuid references public.profiles(id),
  assigned_by uuid references public.profiles(id),
  created_at timestamptz default now()
);

create table if not exists public.location_assignments (
  id text primary key,
  date date not null,
  location_id text references public.locations(id),
  supervisor_id uuid references public.profiles(id),
  assigned_by uuid references public.profiles(id),
  created_at timestamptz default now()
);

create table if not exists public.location_audit_visits (
  id text primary key,
  location_id text references public.locations(id),
  senior_supervisor_id uuid references public.profiles(id),
  visited_at timestamptz default now(),
  note text
);

-- ---------------------------------------------------------------- complaints
create table if not exists public.complaints (
  id text primary key,
  unit_code text not null,
  description text not null,
  date date not null,
  channel text not null check (channel = any (array['email','cm','phone','callcenter','other'])),
  status text default 'pending' check (status = any (array['pending','resolved'])),
  resolution_notes text,
  created_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  resolved_at timestamptz
);

-- ---------------------------------------------------------------- suppliers
create table if not exists public.suppliers (
  id text primary key,
  name text not null,
  category text not null check (category = any (array['housekeeping','pest_control','waste_mgt','facade_cleaning','scent_diffusers','yd_operator'])),
  service_description text,
  contract_photo text,
  budget numeric default 0,
  created_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  has_contract boolean generated always as (coalesce(length(contract_photo),0) > 0) stored
);

create table if not exists public.supplier_kpi (
  id text primary key,
  supplier_id text references public.suppliers(id),
  month text not null,
  score numeric not null,
  notes text,
  created_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  items jsonb,
  overall_score numeric,
  company_name text,
  phase text default 'عام'
);

create table if not exists public.supplier_invoices (
  id text primary key,
  supplier_id text references public.suppliers(id),
  amount numeric not null,
  discount numeric default 0,
  invoice_date date not null,
  status text default 'pending' check (status = any (array['pending','submitted','paid'])),
  created_by uuid references public.profiles(id),
  created_at timestamptz default now(),
  paid_at timestamptz,
  photo text,
  phase text default 'عام',
  invoice_no text,
  has_photo boolean generated always as (coalesce(length(photo),0) > 0) stored
);

-- ---------------------------------------------------------------- units master (EMPTY — you will import Silversands units later)
create table if not exists public.units_master (
  unit_code text primary key,
  project text,
  phase_name text,
  zone text,
  building_name text,
  floor_number text,
  bua numeric not null,
  unit_type text
);

-- ---------------------------------------------------------------- auth helpers
create table if not exists public.user_qr_tokens (
  user_id uuid primary key references auth.users(id),
  token text not null unique,
  created_at timestamptz not null default now(),
  last_used_at timestamptz
);

create table if not exists public.login_events (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  method text,
  created_at timestamptz not null default now()
);

create table if not exists public.card_handover (
  user_id uuid primary key,
  holder_name text not null,
  updated_by uuid,
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------- task lists (scheduled tasks — EMPTY)
create table if not exists public.task_lists (
  id text primary key,
  name text not null,
  shift text not null default 'both',
  active boolean not null default true,
  created_by uuid,
  created_at timestamptz not null default now(),
  frequency text not null default 'daily',
  repeat_day integer,
  open_time text,
  close_time text
);

create table if not exists public.task_items (
  id text primary key,
  list_id text not null references public.task_lists(id),
  name text not null,
  position integer not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.task_runs (
  id text primary key,
  date date not null,
  list_id text not null references public.task_lists(id),
  status text not null default 'incomplete',
  supervisor_marked_done boolean not null default false,
  supervisor_marked_done_at timestamptz,
  verified_by uuid,
  completed_at timestamptz,
  notes text,
  photo text,
  assigned_to uuid,
  marked_by uuid,
  review_status text,
  review_note text,
  reviewed_by uuid,
  rework_count integer not null default 0,
  assigned_at timestamptz
);

create table if not exists public.task_run_items (
  run_id text not null references public.task_runs(id),
  item_id text not null references public.task_items(id),
  done boolean not null default false,
  done_by uuid,
  done_at timestamptz,
  primary key (run_id, item_id)
);

-- ---------------------------------------------------------------- emergency / notifications
create table if not exists public.emergency_alerts (
  id text primary key,
  created_at timestamptz not null default now(),
  created_by uuid,
  sender_name text,
  type text,
  location text,
  details text,
  message text,
  sent boolean not null default false,
  error text
);

create table if not exists public.urgent_tasks (
  id text primary key,
  date date not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  creator_name text,
  kind text,
  title text,
  details text,
  target_shift text,
  status text not null default 'pending',
  status_by uuid,
  status_by_name text,
  status_at timestamptz,
  status_note text,
  status_photo text,
  has_photo boolean not null default false
);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  title text not null,
  body text,
  tab text,
  kind text,
  ref_id text,
  read boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  endpoint text not null unique,
  p256dh text not null,
  auth text not null,
  user_agent text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------- housekeeping zones
create table if not exists public.hk_zones (
  id text primary key,
  number integer not null unique,
  name text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.hk_zone_tasks (
  zone_id text not null references public.hk_zones(id),
  list_id text not null unique references public.task_lists(id),
  primary key (zone_id, list_id)
);

create table if not exists public.hk_zone_assignments (
  id text primary key,
  date date not null,
  shift text not null,
  zone_id text not null references public.hk_zones(id),
  senior_id uuid not null,
  assigned_by uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.hk_supervisor_assignments (
  id text primary key,
  date date not null,
  shift text not null,
  supervisor_id uuid not null,
  kind text not null check (kind = any (array['zone','units'])),
  zone_id text references public.hk_zones(id),
  assigned_by uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.hk_worker_counts (
  id text primary key,
  date date not null,
  supervisor_id uuid not null,
  workers integer not null default 0,
  updated_at timestamptz not null default now()
);

create table if not exists public.hk_labor_distribution (
  id text primary key,
  date date not null,
  place text not null,
  workers integer not null default 0,
  notes text,
  created_by uuid,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------- client violations
create table if not exists public.client_violations (
  id text primary key,
  created_by uuid,
  created_at timestamptz not null default now(),
  phase text,
  building text,
  floor_no text,
  apartment text,
  note text,
  photo_count integer not null default 0
);

create table if not exists public.client_violation_photos (
  id text primary key,
  violation_id text not null references public.client_violations(id),
  photo text not null,
  caption text,
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------- reports / settings
create table if not exists public.daily_reports (
  id uuid primary key default gen_random_uuid(),
  report_date date not null,
  slot text not null,
  subject text,
  html text,
  email_status text not null default 'not_sent',
  created_at timestamptz not null default now()
);

create table if not exists public.manpower_settings (
  key text primary key,
  value numeric not null,
  updated_by uuid,
  updated_at timestamptz not null default now()
);

create table if not exists public.fm_monthly_inputs (
  month text primary key,
  data jsonb not null default '{}'::jsonb,
  updated_by uuid,
  updated_at timestamptz not null default now()
);

create table if not exists public.finance_monthly_settings (
  month text primary key,
  data jsonb not null default '{}'::jsonb,
  updated_by uuid,
  updated_at timestamptz not null default now()
);

create table if not exists public.budget (
  user_id uuid primary key references auth.users(id),
  data jsonb not null,
  updated_at timestamptz default now()
);

create table if not exists public.rfp_drafts (
  user_id uuid not null references auth.users(id),
  service text not null,
  data jsonb,
  updated_at timestamptz default now(),
  primary key (user_id, service)
);

-- ---------------------------------------------------------------- side services / modification requests
create table if not exists public.side_service_units (
  id text primary key,
  service_type text not null check (service_type = any (array['integrated','modifications'])),
  unit_code text not null,
  date date not null,
  status text not null default 'scheduled' check (status = any (array['scheduled','in_progress','completed','postponed','pending_review','cancelled'])),
  postpone_reason text,
  notes text,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.modification_requests (
  id text primary key,
  ref_no bigint generated always as identity,
  title text,
  req_date date not null,
  status text not null default 'pending' check (status = any (array['pending','waitlist','approved','rejected','cancelled'])),
  unit_code text not null,
  requester_name text not null,
  phone text not null,
  has_works boolean not null default false,
  works text[] not null default '{}'::text[],
  works_note text,
  preferred_time text,
  reject_reason text,
  side_unit_id text,
  decided_by uuid,
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  want_text text,
  key_bring boolean,
  extra_notes text,
  suggested_date date,
  cancel_reason text,
  edit_data jsonb,
  edit_at timestamptz,
  edit_count integer not null default 0,
  edit_payload jsonb,
  edit_result text,
  edit_result_note text
);

create table if not exists public.opm_reviews (
  id text primary key,
  kind text not null,
  ref_id text not null,
  date date,
  status text not null,
  note text,
  photos jsonb,
  decided_by uuid references public.profiles(id),
  decided_by_name text,
  decided_at timestamptz not null default now()
);

-- ---------------------------------------------------------------- clients (EMPTY — client data will be added later)
create table if not exists public.unit_clients (
  unit_key text primary key,
  unit_code text not null,
  client_name text,
  phone text,
  updated_at timestamptz not null default now(),
  updated_by uuid
);

create table if not exists public.client_call_log (
  id bigint generated always as identity primary key,
  unit_code text,
  order_id text,
  called_by uuid references public.profiles(id),
  called_at timestamptz not null default now()
);

create table if not exists public.client_edit_log (
  id bigint generated always as identity primary key,
  unit_code text,
  old_phone_masked text,
  new_phone_masked text,
  name_changed boolean,
  edited_by uuid references public.profiles(id),
  edited_at timestamptz not null default now()
);

-- ---------------------------------------------------------------- face verification
create table if not exists public.verify_settings (
  id text primary key default 'zone',
  lat double precision not null,
  lng double precision not null,
  radius_m double precision not null default 300,
  updated_by uuid,
  updated_at timestamptz not null default now()
);

create table if not exists public.verify_sessions (
  id text primary key,
  date date not null unique,
  status text not null default 'enrolling' check (status = any (array['enrolling','enrolled','calling','closed'])),
  workers_count integer not null default 0,
  supervisors_count integer not null default 0,
  enrolled_by uuid,
  enrolled_at timestamptz,
  call_started_by uuid,
  call_started_at timestamptz,
  call_deadline timestamptz,
  summary jsonb,
  closed_at timestamptz
);

create table if not exists public.verify_faces (
  id text primary key,
  session_id text not null references public.verify_sessions(id),
  date date not null,
  kind text not null check (kind = any (array['worker','supervisor'])),
  label_user_id uuid,
  emb jsonb not null,
  thumb text,
  created_at timestamptz not null default now(),
  owner_id uuid,
  gender text
);

create table if not exists public.verify_checks (
  id text primary key,
  session_id text not null references public.verify_sessions(id),
  date date not null,
  supervisor_id uuid not null,
  supervisor_name text,
  status text not null default 'pending' check (status = any (array['pending','acknowledged','selfie_ok','submitted','matched','mismatch','no_response'])),
  ack_at timestamptz,
  selfie_emb jsonb,
  selfie_thumb text,
  selfie_lat double precision,
  selfie_lng double precision,
  selfie_at timestamptz,
  scan_faces jsonb,
  scan_lat double precision,
  scan_lng double precision,
  submitted_at timestamptz,
  worker_count integer not null default 0,
  result jsonb
);

-- ---------------------------------------------------------------- audit log
create table if not exists public.audit_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  day date not null default ((now() at time zone 'Africa/Cairo'))::date,
  user_id uuid,
  user_name text,
  user_role text,
  table_name text not null,
  row_id text,
  row_label text,
  action text not null check (action = any (array['insert','update','delete'])),
  changes jsonb,
  parent_table text,
  parent_id text
);

-- ---------------------------------------------------------------- indexes (نفس الـ indexes الأصلية)
-- ملاحظة: بعض الـ unique indexes اتعملت أصلًا من UNIQUE جوه تعريف الجداول فوق، و IF NOT EXISTS بيتخطاها.
-- mod_req_one_per_day: طلب Modifications واحد (pending/approved) في اليوم — الدوال معتمدة عليه.
CREATE INDEX IF NOT EXISTS idx_attendance_date ON public.attendance_records USING btree (date);
CREATE INDEX IF NOT EXISTS audit_log_day_idx ON public.audit_log USING btree (day, at DESC);
CREATE INDEX IF NOT EXISTS audit_log_parent_idx ON public.audit_log USING btree (parent_table, parent_id, at);
CREATE INDEX IF NOT EXISTS audit_log_row_idx ON public.audit_log USING btree (table_name, row_id, at);
CREATE INDEX IF NOT EXISTS audit_log_user_idx ON public.audit_log USING btree (user_id, day);
CREATE INDEX IF NOT EXISTS idx_checklist_instances_date ON public.checklist_instances USING btree (date);
CREATE UNIQUE INDEX IF NOT EXISTS uq_checklist_instance_per_day ON public.checklist_instances USING btree (checklist_definition_id, date);
CREATE INDEX IF NOT EXISTS client_violation_photos_violation_idx ON public.client_violation_photos USING btree (violation_id);
CREATE INDEX IF NOT EXISTS idx_complaints_date ON public.complaints USING btree (date);
CREATE UNIQUE INDEX IF NOT EXISTS daily_presence_date_user_id_shift_key ON public.daily_presence USING btree (date, user_id, shift);
-- (نسخة مكررة في الأصل، اتشالت): CREATE UNIQUE INDEX daily_presence_date_user_shift_key ON public.daily_presence USING btree (date, user_id, shift);
CREATE UNIQUE INDEX IF NOT EXISTS daily_reports_date_slot_key ON public.daily_reports USING btree (report_date, slot);
CREATE INDEX IF NOT EXISTS idx_delivery_units_date ON public.delivery_units USING btree (date);
CREATE UNIQUE INDEX IF NOT EXISTS distribution_sessions_date_key ON public.distribution_sessions USING btree (date);
CREATE INDEX IF NOT EXISTS idx_facade_date ON public.facade_works USING btree (date);
CREATE UNIQUE INDEX IF NOT EXISTS hk_supervisor_assignments_date_shift_supervisor_id_key ON public.hk_supervisor_assignments USING btree (date, shift, supervisor_id);
CREATE UNIQUE INDEX IF NOT EXISTS hk_worker_counts_date_supervisor_id_key ON public.hk_worker_counts USING btree (date, supervisor_id);
CREATE UNIQUE INDEX IF NOT EXISTS hk_zone_assignments_date_shift_zone_id_key ON public.hk_zone_assignments USING btree (date, shift, zone_id);
CREATE UNIQUE INDEX IF NOT EXISTS hk_zone_tasks_list_id_key ON public.hk_zone_tasks USING btree (list_id);
CREATE UNIQUE INDEX IF NOT EXISTS hk_zones_number_key ON public.hk_zones USING btree (number);
CREATE INDEX IF NOT EXISTS idx_installs_date ON public.installation_works USING btree (date);
CREATE INDEX IF NOT EXISTS login_events_user_idx ON public.login_events USING btree (user_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS mod_req_one_per_day ON public.modification_requests USING btree (req_date) WHERE (status = ANY (ARRAY['pending'::text, 'approved'::text]));
CREATE INDEX IF NOT EXISTS mod_req_phone_idx ON public.modification_requests USING btree (phone, status);
CREATE INDEX IF NOT EXISTS mod_req_status_idx ON public.modification_requests USING btree (status, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS notifications_double_shift_uq ON public.notifications USING btree (user_id, ref_id) WHERE (kind = 'double_shift'::text);
CREATE UNIQUE INDEX IF NOT EXISTS notifications_task_missed_uq ON public.notifications USING btree (user_id, ref_id) WHERE (kind = 'task_missed'::text);
CREATE INDEX IF NOT EXISTS notifications_user_idx ON public.notifications USING btree (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS opm_reviews_date_idx ON public.opm_reviews USING btree (date);
CREATE INDEX IF NOT EXISTS opm_reviews_ref_idx ON public.opm_reviews USING btree (kind, ref_id, decided_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_date ON public.paid_service_orders USING btree (scheduled_date);
CREATE INDEX IF NOT EXISTS idx_pest_date ON public.pest_control_requests USING btree (scheduled_date);
CREATE INDEX IF NOT EXISTS pest_schedule_rows_phase_day_idx ON public.pest_schedule_rows USING btree (phase, weekday);
CREATE UNIQUE INDEX IF NOT EXISTS push_subscriptions_endpoint_key ON public.push_subscriptions USING btree (endpoint);
CREATE INDEX IF NOT EXISTS side_service_units_date_idx ON public.side_service_units USING btree (date);
CREATE INDEX IF NOT EXISTS svc_item_log_service_date_idx ON public.svc_item_log USING btree (service, log_date);
CREATE INDEX IF NOT EXISTS svc_items_list_idx ON public.svc_items USING btree (list_id);
CREATE INDEX IF NOT EXISTS svc_presence_idx ON public.svc_presence USING btree (date, service);
CREATE UNIQUE INDEX IF NOT EXISTS task_runs_list_id_date_key ON public.task_runs USING btree (list_id, date);
CREATE INDEX IF NOT EXISTS idx_unit_notes_unit ON public.unit_notes USING btree (delivery_unit_id);
CREATE UNIQUE INDEX IF NOT EXISTS user_qr_tokens_token_key ON public.user_qr_tokens USING btree (token);
CREATE UNIQUE INDEX IF NOT EXISTS verify_checks_session_id_supervisor_id_key ON public.verify_checks USING btree (session_id, supervisor_id);
CREATE INDEX IF NOT EXISTS verify_faces_owner_idx ON public.verify_faces USING btree (owner_id);
CREATE INDEX IF NOT EXISTS verify_faces_session_idx ON public.verify_faces USING btree (session_id, kind);
CREATE UNIQUE INDEX IF NOT EXISTS verify_sessions_date_key ON public.verify_sessions USING btree (date);
CREATE INDEX IF NOT EXISTS idx_waste_date ON public.waste_removal_jobs USING btree (date);
