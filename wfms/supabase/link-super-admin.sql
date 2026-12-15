-- Link the new Supabase Auth user to the WFMS Super Admin role.
insert into public.wfms_profiles (user_id, username, display_name, role, employee_id)
values
  ('953f9231-2e67-4376-8356-1302e5ae6c77', 'superadmin', 'Super Admin', 'Super Admin', null)
on conflict (user_id) do update set
  username = excluded.username,
  display_name = excluded.display_name,
  role = excluded.role,
  employee_id = null,
  active = true;
