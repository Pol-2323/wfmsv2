-- Replace the Manager role with Staff and apply assigned-employee data scope.
-- Run after add-super-admin-role.sql on the existing WFMS project.

alter table public.wfms_profiles
  drop constraint if exists wfms_profiles_role_check;
alter table public.wfms_profiles
  drop constraint if exists wfms_profile_employee_role;

update public.wfms_profiles
set role = 'Staff'
where role = 'Manager';

alter table public.wfms_profiles
  add constraint wfms_profiles_role_check
  check (role in ('Super Admin', 'Admin', 'Staff', 'Employee'));
alter table public.wfms_profiles
  add constraint wfms_profile_employee_role
  check (
    (role = 'Employee' and employee_id is not null)
    or role in ('Super Admin', 'Admin', 'Staff')
  );

create table if not exists public.wfms_staff_assignments (
  staff_user_id uuid not null references public.wfms_profiles(user_id) on delete cascade,
  employee_id text not null,
  created_at timestamptz not null default now(),
  primary key (staff_user_id, employee_id)
);
create index if not exists wfms_staff_assignments_employee_idx
  on public.wfms_staff_assignments (employee_id);

-- There is currently one Staff account, formerly the Manager account.
-- Assign the six employees in the prototype roster to that Staff account.
insert into public.wfms_staff_assignments (staff_user_id, employee_id)
select '3450df14-e509-4649-a379-cc0b43c07287'::uuid, employee_id
from (values ('e1'),('e2'),('e3'),('e4'),('e5'),('e6')) as roster(employee_id)
on conflict (staff_user_id, employee_id) do nothing;

alter table public.wfms_staff_assignments enable row level security;
revoke all on public.wfms_staff_assignments from anon, authenticated;
grant select on public.wfms_staff_assignments to authenticated;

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

drop policy if exists "Employees read own attendance; managers read all" on public.attendance_punches;
drop policy if exists "Employees and assigned Staff read attendance" on public.attendance_punches;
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
