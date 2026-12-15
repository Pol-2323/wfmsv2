-- Apply once to an existing WFMS database before deploying create-wfms-account.
alter table public.wfms_profiles
  add column if not exists email text;

create unique index if not exists wfms_profiles_email_lower_uidx
  on public.wfms_profiles (lower(email))
  where email is not null;

create unique index if not exists wfms_profiles_username_lower_uidx
  on public.wfms_profiles (lower(username));

-- The create-wfms-account Edge Function uses the service_role client for its
-- privileged profile checks and account writes. RLS bypass does not replace
-- PostgreSQL table grants, so grant only the operations this flow needs.
grant usage on schema public to service_role;
grant select, insert, delete on public.wfms_profiles to service_role;
grant select, insert, delete on public.wfms_staff_assignments to service_role;
