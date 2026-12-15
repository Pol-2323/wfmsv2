-- WFMS time and attendance backend (Supabase / PostgreSQL)
-- Run this in Supabase SQL Editor after creating the Supabase Auth users.
-- A profile row links each auth.users.id to a WFMS role and employee id.

create table if not exists public.wfms_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  username text not null unique,
  email text,
  display_name text not null,
  role text not null check (role in ('Super Admin', 'Admin', 'Staff', 'Employee')),
  employee_id text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint wfms_profile_employee_role check (
    (role = 'Employee' and employee_id is not null) or role in ('Super Admin', 'Admin', 'Staff')
  )
);
create unique index if not exists wfms_profiles_email_lower_uidx
  on public.wfms_profiles (lower(email)) where email is not null;
create unique index if not exists wfms_profiles_username_lower_uidx
  on public.wfms_profiles (lower(username));

create table if not exists public.wfms_staff_assignments (
  staff_user_id uuid not null references public.wfms_profiles(user_id) on delete cascade,
  employee_id text not null,
  created_at timestamptz not null default now(),
  primary key (staff_user_id, employee_id)
);

create table if not exists public.wfms_schedules (
  id text primary key,
  employee_id text not null,
  work_date date not null,
  start_time time not null,
  end_time time not null,
  tour text not null default 'General Duty',
  created_by uuid references public.wfms_profiles(user_id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint wfms_schedule_time_order check (end_time > start_time)
);

create table if not exists public.wfms_leave_requests (
  id text primary key,
  employee_id text not null,
  start_date date not null,
  end_date date not null,
  leave_type text not null default 'Paid',
  reason text not null default 'No reason provided',
  attachment jsonb,
  status text not null default 'Pending' check (status in ('Pending', 'Approved', 'Denied')),
  deleted_at timestamptz,
  deleted_by text,
  created_by uuid references public.wfms_profiles(user_id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint wfms_leave_date_order check (end_date >= start_date)
);

create table if not exists public.attendance_punches (
  id uuid primary key default gen_random_uuid(),
  employee_id text not null,
  work_date date not null default (timezone('Asia/Manila', now()))::date,
  clock_in timestamptz not null default now(),
  clock_out timestamptz,
  source text not null default 'web' check (source in ('web','f01h')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (employee_id, work_date),
  constraint attendance_clock_order check (clock_out is null or clock_out >= clock_in)
);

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

create index if not exists attendance_punches_work_date_idx
  on public.attendance_punches (work_date desc);
create index if not exists attendance_punches_employee_date_idx
  on public.attendance_punches (employee_id, work_date desc);
create index if not exists wfms_staff_assignments_employee_idx
  on public.wfms_staff_assignments (employee_id);
create index if not exists wfms_schedules_employee_date_idx
  on public.wfms_schedules (employee_id, work_date);
create index if not exists wfms_leave_employee_start_idx
  on public.wfms_leave_requests (employee_id, start_date);

create or replace function public.wfms_current_profile()
returns public.wfms_profiles
language sql
stable
security definer
set search_path = ''
as $$
  select p from public.wfms_profiles p
  where p.user_id = (select auth.uid()) and p.active = true
$$;

create or replace function public.wfms_clock_in()
returns public.attendance_punches
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.wfms_profiles;
  v_punch public.attendance_punches;
begin
  v_profile := public.wfms_current_profile();
  if v_profile.user_id is null then
    raise exception 'No active WFMS profile is linked to this account';
  end if;
  if v_profile.role <> 'Employee' or v_profile.employee_id is null then
    raise exception 'Only employee accounts can clock in';
  end if;

  insert into public.attendance_punches (employee_id)
  values (v_profile.employee_id)
  returning * into v_punch;
  return v_punch;
exception when unique_violation then
  raise exception 'A time record already exists for today';
end
$$;

create or replace function public.wfms_clock_out()
returns public.attendance_punches
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.wfms_profiles;
  v_punch public.attendance_punches;
begin
  v_profile := public.wfms_current_profile();
  if v_profile.user_id is null then
    raise exception 'No active WFMS profile is linked to this account';
  end if;
  if v_profile.role <> 'Employee' or v_profile.employee_id is null then
    raise exception 'Only employee accounts can clock out';
  end if;

  update public.attendance_punches p
  set clock_out = now(), updated_at = now()
  where p.id = (
    select open_punch.id
    from public.attendance_punches open_punch
    where open_punch.employee_id = v_profile.employee_id
      and open_punch.clock_out is null
    order by open_punch.work_date desc, open_punch.clock_in desc
    limit 1
  )
  returning * into v_punch;

  if v_punch.id is null then
    raise exception 'No open time-in record found for today';
  end if;
  return v_punch;
end
$$;

alter table public.wfms_profiles enable row level security;
alter table public.wfms_staff_assignments enable row level security;
alter table public.attendance_punches enable row level security;
alter table public.wfms_schedules enable row level security;
alter table public.wfms_leave_requests enable row level security;

drop policy if exists "Users can read own WFMS profile" on public.wfms_profiles;
create policy "Users can read own WFMS profile"
  on public.wfms_profiles for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists "Managers can read WFMS profiles" on public.wfms_profiles;
drop policy if exists "Admins can read all WFMS profiles" on public.wfms_profiles;
create policy "Admins can read all WFMS profiles"
  on public.wfms_profiles for select to authenticated
  using ((select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin'));

drop policy if exists "Staff can read assigned employee profiles" on public.wfms_profiles;
create policy "Staff can read assigned employee profiles"
  on public.wfms_profiles for select to authenticated
  using (
    role = 'Employee' and employee_id in (
      select a.employee_id from public.wfms_staff_assignments a
      where a.staff_user_id = (select auth.uid())
    )
  );

drop policy if exists "Users can read permitted staff assignments" on public.wfms_staff_assignments;
create policy "Users can read permitted staff assignments"
  on public.wfms_staff_assignments for select to authenticated
  using (
    staff_user_id = (select auth.uid())
    or (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin')
  );

drop policy if exists "Employees and assigned Staff read attendance" on public.attendance_punches;
drop policy if exists "Employees read own attendance; managers read all" on public.attendance_punches;
create policy "Employees and assigned Staff read attendance"
  on public.attendance_punches for select to authenticated
  using (
    employee_id = (select (public.wfms_current_profile()).employee_id)
    or (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin')
    or exists (
      select 1 from public.wfms_staff_assignments a
      where a.staff_user_id = (select auth.uid()) and a.employee_id = attendance_punches.employee_id
    )
  );

drop policy if exists "Users read permitted WFMS schedules" on public.wfms_schedules;
create policy "Users read permitted WFMS schedules"
  on public.wfms_schedules for select to authenticated
  using (
    employee_id = (select (public.wfms_current_profile()).employee_id)
    or (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin')
    or exists (
      select 1 from public.wfms_staff_assignments a
      where a.staff_user_id = (select auth.uid()) and a.employee_id = wfms_schedules.employee_id
    )
  );

drop policy if exists "Admins and assigned Staff manage WFMS schedules" on public.wfms_schedules;
create policy "Admins and assigned Staff manage WFMS schedules"
  on public.wfms_schedules for all to authenticated
  using (
    (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin')
    or exists (
      select 1 from public.wfms_staff_assignments a
      where a.staff_user_id = (select auth.uid()) and a.employee_id = wfms_schedules.employee_id
    )
  )
  with check (
    (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin')
    or exists (
      select 1 from public.wfms_staff_assignments a
      where a.staff_user_id = (select auth.uid()) and a.employee_id = wfms_schedules.employee_id
    )
  );

drop policy if exists "Users read permitted WFMS leave" on public.wfms_leave_requests;
create policy "Users read permitted WFMS leave"
  on public.wfms_leave_requests for select to authenticated
  using (
    employee_id = (select (public.wfms_current_profile()).employee_id)
    or (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin')
    or exists (
      select 1 from public.wfms_staff_assignments a
      where a.staff_user_id = (select auth.uid()) and a.employee_id = wfms_leave_requests.employee_id
    )
  );

drop policy if exists "Employees and managers create permitted WFMS leave" on public.wfms_leave_requests;
create policy "Employees and managers create permitted WFMS leave"
  on public.wfms_leave_requests for insert to authenticated
  with check (
    (
      (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin')
      or exists (
        select 1 from public.wfms_staff_assignments a
        where a.staff_user_id = (select auth.uid()) and a.employee_id = wfms_leave_requests.employee_id
      )
    )
    or (
      (select (public.wfms_current_profile()).role) = 'Employee'
      and employee_id = (select (public.wfms_current_profile()).employee_id)
      and status = 'Pending' and deleted_at is null
    )
  );

drop policy if exists "Admins and assigned Staff update WFMS leave" on public.wfms_leave_requests;
create policy "Admins and assigned Staff update WFMS leave"
  on public.wfms_leave_requests for update to authenticated
  using (
    (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin')
    or exists (
      select 1 from public.wfms_staff_assignments a
      where a.staff_user_id = (select auth.uid()) and a.employee_id = wfms_leave_requests.employee_id
    )
  )
  with check (
    (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin')
    or exists (
      select 1 from public.wfms_staff_assignments a
      where a.staff_user_id = (select auth.uid()) and a.employee_id = wfms_leave_requests.employee_id
    )
  );

drop policy if exists "Admins and assigned Staff delete WFMS leave" on public.wfms_leave_requests;
create policy "Admins and assigned Staff delete WFMS leave"
  on public.wfms_leave_requests for delete to authenticated
  using (
    (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin')
    or exists (
      select 1 from public.wfms_staff_assignments a
      where a.staff_user_id = (select auth.uid()) and a.employee_id = wfms_leave_requests.employee_id
    )
  );

revoke all on public.wfms_profiles from anon, authenticated;
grant select on public.wfms_profiles to authenticated;
revoke all on public.wfms_staff_assignments from anon, authenticated;
grant select on public.wfms_staff_assignments to authenticated;
revoke all on public.attendance_punches from anon, authenticated;
grant select on public.attendance_punches to authenticated;
revoke all on public.f01h_attendance_events from anon, authenticated;
revoke all on public.wfms_schedules from anon, authenticated;
grant select, insert, update, delete on public.wfms_schedules to authenticated;
revoke all on public.wfms_leave_requests from anon, authenticated;
grant select, insert, update, delete on public.wfms_leave_requests to authenticated;
revoke all on function public.wfms_clock_in() from public, anon;
revoke all on function public.wfms_clock_out() from public, anon;
grant execute on function public.wfms_clock_in() to authenticated;
grant execute on function public.wfms_clock_out() to authenticated;
revoke all on function public.wfms_import_f01h_attendance(jsonb) from public, anon;
grant execute on function public.wfms_import_f01h_attendance(jsonb) to authenticated;

comment on table public.attendance_punches is
  'Server-timestamped WFMS employee time-in and time-out records. Writes are restricted to the clock RPCs.';
