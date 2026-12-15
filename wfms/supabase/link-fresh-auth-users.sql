-- Link the four newly-created Auth users to their WFMS profiles.
-- Run this after schema.sql and after all four users exist in Authentication -> Users.

begin;

insert into public.wfms_profiles (user_id, username, display_name, role, employee_id)
values
  ('40db996d-19e8-47da-a02c-a170c4108244', 'superadmin', 'Super Admin', 'Super Admin', null),
  ('e69f98df-f0e6-461b-942a-4754fc0e3c94', 'admin', 'System Administrator', 'Admin', null),
  ('8ff89338-2381-40b1-8e11-694b14922963', 'jbautista', 'Jill Bautista', 'Staff', null),
  ('2845bda3-d4e7-4b27-a767-7402d035c29e', 'marisol.ibarra', 'Marisol Ibarra', 'Employee', 'e1')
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
