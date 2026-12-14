-- update_v69_siblings_admin_extend_task.sql  (Zed East + Silversands)
-- Admin / OPM can add time and reopen a TODAY task for the senior supervisor.
-- OPM SV only gets an information notification: no decision, no confirmation, no new due row.
-- It also cancels the doubled deduction (task_reclosed) of that task.
-- Requires update_v65_siblings_opm_missed_tasks.sql to be run first on the same database.
-- Zed East: run it on BOTH databases (Residential and ZEC). ASCII-only comments. Safe to re-run.
-- If a pattern is not found it raises an exception and NOTHING is changed.

-- 1) the "already handled" check also covers an admin extension (no OPM SV confirmation afterwards)
create or replace function public.opm_was_returned(p_kind text, p_ref text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.opm_reviews r
     where r.ref_id = p_ref
       and ( (r.status = 'returned' and (r.kind = p_kind or (p_kind = 'task' and r.kind = 'task_missed')))
          or (r.kind = 'task_admin_ext' and p_kind in ('task','task_missed')) )
  )
$$;
revoke all on function public.opm_was_returned(text,text) from public, anon, authenticated;

-- 2) the sweep must not create a new "missed" item for a task the admin already extended
do $do$
declare d text;
begin
  select pg_get_functiondef('public.opm_missed_sweep()'::regprocedure) into d;
  if position('task_admin_ext' in d) = 0 then
    if position($p$x.kind = 'task_missed' and x.ref_id = tr.id$p$ in d) = 0 then
      raise exception 'opm_missed_sweep: pattern not found (run the v65 siblings file first)';
    end if;
    d := replace(d, $p$x.kind = 'task_missed' and x.ref_id = tr.id$p$, $p$x.kind in ('task_missed','task_admin_ext') and x.ref_id = tr.id$p$);
    execute d;
  end if;
end $do$;

-- 3) the RPC
create or replace function public.admin_extend_task(p_run text, p_minutes int, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid(); v_role text; v_name text;
  v_run record; v_list record; v_pid uuid; v_min int := coalesce(p_minutes, 30);
  v_cairo timestamp := now() at time zone 'Africa/Cairo';
  v_note text := nullif(btrim(coalesce(p_note,'')),'');
begin
  select role, full_name into v_role, v_name from public.profiles where id = v_uid and active is not false;
  if v_role is null or v_role not in ('admin','opm') then raise exception 'not allowed'; end if;
  if v_min < 5 or v_min > 240 then raise exception 'minutes must be between 5 and 240'; end if;
  select * into v_run from public.task_runs where id = p_run; if not found then raise exception 'task not found'; end if;
  if v_run.date <> v_cairo::date then raise exception 'تزويد الوقت لمهام النهارده بس'; end if;
  select * into v_list from public.task_lists where id = v_run.list_id;

  perform set_config('app.opm_reopen','1',true);
  update public.task_runs set
      status = 'incomplete', supervisor_marked_done = false, supervisor_marked_done_at = null,
      completed_at = null, review_status = null, reviewed_by = null,
      review_note = 'الإدارة زوّدت الوقت' || coalesce(': ' || v_note, ''),
      extend_until = greatest(now(), coalesce(extend_until, now())) + make_interval(mins => v_min)
    where id = p_run;

  -- Adham is out of the loop for this task: no due row, no decision row needed
  delete from public.opm_due where ref_id = p_run and kind in ('task','task_missed');
  -- cancel the doubled deduction: the task goes back to a normal single deduction
  delete from public.opm_reviews where ref_id = p_run and kind = 'task_reclosed';
  insert into public.opm_reviews (id, kind, ref_id, date, status, note, decided_by, decided_by_name)
  values ('opr_' || substr(md5(random()::text || clock_timestamp()::text), 1, 12), 'task_admin_ext', p_run, v_run.date, 'extended',
          v_min::text || ' دقيقة' || coalesce(' — ' || v_note, ''), v_uid, v_name);

  for v_pid in select * from public.zw_task_people(p_run) loop
    insert into public.notifications (user_id, title, body, tab, kind, ref_id)
    values (v_pid, 'الإدارة زوّدت وقت مهمة وفتحتها تاني', v_list.name || ' — معاك ' || v_min || ' دقيقة زيادة تنفذوها وتقفلوها' || coalesce(' — ' || v_note, ''), 'distribution', 'admin_extend', p_run);
  end loop;
  perform public.zw_notify_role(array['opm_sv'], 'للعلم: الإدارة زوّدت وقت مهمة', v_list.name || ' — ' || v_name || ' زوّد ' || v_min || ' دقيقة وفتحها للمشرف الأول. مفيش قرار مطلوب منك على المهمة دي.', 'home', 'admin_extend_info', p_run);

  return jsonb_build_object('ok', true, 'minutes', v_min);
end $$;
revoke all on function public.admin_extend_task(text,int,text) from public, anon;
grant execute on function public.admin_extend_task(text,int,text) to authenticated, service_role;

-- 4) check (should return true / true)
select
  position('task_admin_ext' in pg_get_functiondef('public.opm_missed_sweep()'::regprocedure)) > 0 as sweep_ok,
  exists (select 1 from pg_proc where proname = 'admin_extend_task') as rpc_ok;
