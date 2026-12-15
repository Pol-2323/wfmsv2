-- Upgrade an existing WFMS Supabase project to recognize the Super Admin role.
-- This does not create a Super Admin Auth user or change the Manager role.

alter table public.wfms_profiles
  drop constraint if exists wfms_profiles_role_check;
alter table public.wfms_profiles
  add constraint wfms_profiles_role_check
  check (role in ('Super Admin', 'Admin', 'Manager', 'Employee'));

alter table public.wfms_profiles
  drop constraint if exists wfms_profile_employee_role;
alter table public.wfms_profiles
  add constraint wfms_profile_employee_role
  check (
    (role = 'Employee' and employee_id is not null)
    or role in ('Super Admin', 'Admin', 'Manager')
  );

drop policy if exists "Managers can read WFMS profiles" on public.wfms_profiles;
create policy "Managers can read WFMS profiles"
  on public.wfms_profiles for select to authenticated
  using ((select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin', 'Manager'));

drop policy if exists "Employees read own attendance; managers read all" on public.attendance_punches;
create policy "Employees read own attendance; managers read all"
  on public.attendance_punches for select to authenticated
  using (
    employee_id = (select (public.wfms_current_profile()).employee_id)
    or (select (public.wfms_current_profile()).role) in ('Super Admin', 'Admin', 'Manager')
  );
