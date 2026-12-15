-- Fresh-project profile setup.
-- 1. Create four Auth users in Supabase Authentication -> Users first.
-- 2. Replace every UUID placeholder below with that user's NEW Auth UID.
-- 3. Run this after schema.sql. Do not use Auth UIDs from the previous project.

begin;

insert into public.wfms_profiles (user_id, username, display_name, role, employee_id)
values
  ('REPLACE_WITH_SUPER_ADMIN_AUTH_UID'::uuid, 'superadmin', 'Super Admin', 'Super Admin', null),
  ('REPLACE_WITH_ADMIN_AUTH_UID'::uuid, 'admin', 'System Administrator', 'Admin', null),
  ('REPLACE_WITH_STAFF_AUTH_UID'::uuid, 'jbautista', 'Jill Bautista', 'Staff', null),
  ('REPLACE_WITH_EMPLOYEE_AUTH_UID'::uuid, 'marisol.ibarra', 'Marisol Ibarra', 'Employee', 'e1')
on conflict (user_id) do update set
  username = excluded.username,
  display_name = excluded.display_name,
  role = excluded.role,
  employee_id = excluded.employee_id,
  active = true;

insert into public.wfms_staff_assignments (staff_user_id, employee_id)
select p.user_id, roster.employee_id
from public.wfms_profiles p
cross join (values ('e1'), ('e2'), ('e3'), ('e4'), ('e5'), ('e6')) as roster(employee_id)
where p.username = 'jbautista' and p.role = 'Staff'
on conflict (staff_user_id, employee_id) do nothing;

commit;
