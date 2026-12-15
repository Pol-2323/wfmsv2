-- Link the three Supabase Auth users to their WFMS identities.
-- Run after schema.sql has completed successfully.
insert into public.wfms_profiles (user_id, username, display_name, role, employee_id)
values
  ('44e42211-f220-4e01-8609-4d9ccaed4a0c', 'admin', 'System Administrator', 'Admin', null),
  ('3450df14-e509-4649-a379-cc0b43c07287', 'jbautista', 'Jill Bautista', 'Staff', null),
  ('860b48f6-aa65-43ed-a686-46c39907ef25', 'marisol.ibarra', 'Marisol Ibarra', 'Employee', 'e1')
on conflict (user_id) do update set
  username = excluded.username,
  display_name = excluded.display_name,
  role = excluded.role,
  employee_id = excluded.employee_id,
  active = true;
