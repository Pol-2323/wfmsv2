-- Apply to an existing WFMS database (fresh projects should run schema.sql).
alter table public.attendance_punches add column if not exists source text not null default 'web';
do $$ begin
  if not exists (select 1 from pg_constraint where conname='attendance_punches_source_check') then
    alter table public.attendance_punches add constraint attendance_punches_source_check check (source in ('web','f01h'));
  end if;
end $$;
create table if not exists public.f01h_attendance_events (
  id uuid primary key default gen_random_uuid(),
  device_id text not null,
  device_user_id text not null,
  employee_id text not null,
  punched_at timestamptz not null,
  imported_by uuid references auth.users(id) on delete set null,
  imported_at timestamptz not null default now(),
  unique (device_id, device_user_id, punched_at)
);
create index if not exists f01h_attendance_events_employee_time_idx
  on public.f01h_attendance_events (employee_id, punched_at);
alter table public.f01h_attendance_events enable row level security;

create or replace function public.wfms_import_f01h_attendance(p_events jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.wfms_profiles;
  v_event jsonb;
  v_inserted integer := 0;
  v_count integer := 0;
  v_duplicates integer := 0;
  v_min_date date;
  v_max_date date;
  v_group record;
  v_existing public.attendance_punches;
begin
  v_profile := public.wfms_current_profile();
  if v_profile.user_id is null or v_profile.role not in ('Super Admin','Admin','Staff') then
    raise exception 'Only Admin or assigned Staff can import F01H attendance';
  end if;
  if jsonb_typeof(p_events) <> 'array' or jsonb_array_length(p_events) < 1 or jsonb_array_length(p_events) > 5000 then
    raise exception 'Import must contain between 1 and 5000 attendance logs';
  end if;

  for v_event in select value from jsonb_array_elements(p_events)
  loop
    if coalesce(v_event->>'device_user_id','') = '' or coalesce(v_event->>'device_id','') = ''
       or coalesce(v_event->>'employee_id','') = '' or coalesce(v_event->>'punched_at','') = '' then
      raise exception 'An attendance log is missing a required field';
    end if;
    if v_profile.role = 'Staff' and not exists (
      select 1 from public.wfms_staff_assignments a
      where a.staff_user_id = (select auth.uid()) and a.employee_id = v_event->>'employee_id'
    ) then
      raise exception 'Staff can import attendance only for assigned employees';
    end if;
    insert into public.f01h_attendance_events(device_id,device_user_id,employee_id,punched_at,imported_by)
    values (v_event->>'device_id',v_event->>'device_user_id',v_event->>'employee_id',(v_event->>'punched_at')::timestamptz,(select auth.uid()))
    on conflict (device_id,device_user_id,punched_at) do nothing;
    get diagnostics v_count = row_count;
    v_inserted := v_inserted + v_count;
  end loop;
  v_duplicates := jsonb_array_length(p_events) - v_inserted;

  select min((punched_at at time zone 'Asia/Manila')::date), max((punched_at at time zone 'Asia/Manila')::date)
    into v_min_date,v_max_date
    from public.f01h_attendance_events e
    where exists (select 1 from jsonb_array_elements(p_events) x
      where x.value->>'device_id'=e.device_id and x.value->>'device_user_id'=e.device_user_id
        and (x.value->>'punched_at')::timestamptz=e.punched_at);

  for v_group in
    select e.employee_id,(e.punched_at at time zone 'Asia/Manila')::date as work_date,
           min(e.punched_at) as clock_in, max(e.punched_at) as last_punch, count(*) as punch_count
    from public.f01h_attendance_events e
    where (e.punched_at at time zone 'Asia/Manila')::date between v_min_date and v_max_date
      and exists (select 1 from jsonb_array_elements(p_events) x where x.value->>'employee_id'=e.employee_id)
    group by e.employee_id,(e.punched_at at time zone 'Asia/Manila')::date
  loop
    select * into v_existing from public.attendance_punches p
      where p.employee_id=v_group.employee_id and p.work_date=v_group.work_date;
    if found and v_existing.source <> 'f01h' then
      raise exception 'Attendance already exists for employee % on %; resolve the existing record before importing',v_group.employee_id,v_group.work_date;
    end if;
    insert into public.attendance_punches as current_punch(employee_id,work_date,clock_in,clock_out,source)
    values(v_group.employee_id,v_group.work_date,v_group.clock_in,
      case when v_group.punch_count > 1 then v_group.last_punch else null end,'f01h')
    on conflict(employee_id,work_date) do update set
      clock_in=excluded.clock_in,clock_out=excluded.clock_out,updated_at=now()
    where current_punch.source='f01h';
  end loop;
  return jsonb_build_object('inserted_events',v_inserted,'duplicate_events',v_duplicates,'start_date',v_min_date,'end_date',v_max_date);
end
$$;
revoke all on public.f01h_attendance_events from anon, authenticated;
revoke all on function public.wfms_import_f01h_attendance(jsonb) from public, anon;
grant execute on function public.wfms_import_f01h_attendance(jsonb) to authenticated;
