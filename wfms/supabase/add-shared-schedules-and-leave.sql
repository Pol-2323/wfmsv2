-- Move schedules and leave requests from browser localStorage to Supabase.
-- Run this once after the existing WFMS role/profile and Staff assignment setup.

begin;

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

create index if not exists wfms_schedules_employee_date_idx
  on public.wfms_schedules (employee_id, work_date);
create index if not exists wfms_leave_employee_start_idx
  on public.wfms_leave_requests (employee_id, start_date);

alter table public.wfms_schedules enable row level security;
alter table public.wfms_leave_requests enable row level security;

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

revoke all on public.wfms_schedules from anon, authenticated;
grant select, insert, update, delete on public.wfms_schedules to authenticated;
revoke all on public.wfms_leave_requests from anon, authenticated;
grant select, insert, update, delete on public.wfms_leave_requests to authenticated;

comment on table public.wfms_schedules is
  'Shared WFMS employee schedules. Row access is limited by Admin, Staff assignment, or employee ownership.';
comment on table public.wfms_leave_requests is
  'Shared WFMS leave requests, approvals, and soft-deleted requests. Row access is limited by role and assignment.';

commit;
