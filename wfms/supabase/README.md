# WFMS Supabase setup

This folder contains the final schema and setup scripts for WFMS. The schema
stores attendance punches, schedules, and leave requests in Supabase. Manual
attendance status overrides and other prototype-only data remain browser-local.

## Create a fresh project

1. Create a Supabase project in an account you can access and open its SQL
   Editor.
2. Run `schema.sql`. It creates the final roles (`Super Admin`, `Admin`,
   `Staff`, and `Employee`), profile and assignment tables, server-timestamped
   clock functions, shared schedules and leave tables, and RLS policies.
3. Under **Authentication → Users**, create four Auth users with unique,
   accessible email addresses. Set their passwords in Supabase and ensure each
   account is confirmed before testing sign-in. Do not put passwords in SQL or
   source files.
4. Copy each new Auth user's UID. Make a copy of
   `link-fresh-auth-users.template.sql`, replace all four UUID placeholders with
   the new UIDs, then run the completed script. It creates the WFMS profile
   links and assigns `e1`–`e6` to `jbautista` as Staff.
5. In the project API settings, copy the Project URL and publishable key. Set
   those two values in `index.html`. Never use the secret/service-role key in
   browser code.
6. Deploy the updated `index.html` and sign in to check each role.
7. For account creation and administration from the User Accounts page, deploy
   the `create-wfms-account`, `delete-wfms-account`, and
   `manage-wfms-account` Edge Functions. The first Super Admin profile must
   still be bootstrapped through Auth and the profile-link SQL template.

The fresh database starts without old punches, schedules, or leave requests.
Only Marisol (`e1`) has an Employee Auth profile in this setup; the other five
roster employees are assigned to Staff but do not have individual login
accounts yet.

## Existing-project migrations

The following files are historical migrations for an existing project; do not
run them on a fresh project whose `schema.sql` has already created the final
schema:

- `add-super-admin-role.sql`
- `replace-manager-with-staff.sql`
- `add-shared-schedules-and-leave.sql`
- `import-f01h-attendance.sql` adds the F01H attendance import function and raw punch table for an existing project.
- `create-wfms-accounts.sql` adds the profile email field used by live account creation.

`link-auth-users.sql` and `link-super-admin.sql` contain Auth UIDs from the old
project. Do not run them in a new project. Use the fresh-project template after
creating the new Auth users.

## Data and access notes

- Employees can clock in/out through the database RPCs; Supabase sets the
  punch timestamps and prevents duplicate daily punches.
- Admin and assigned Staff can import F01H's tab-separated `Attendance Logs.txt` from the Attendance page. For an existing project, run `import-f01h-attendance.sql` once in Supabase SQL Editor; fresh projects already get this from `schema.sql`.
- To enable live account administration on an existing project, run `create-wfms-accounts.sql` once in the Supabase SQL Editor. Then deploy `create-wfms-account`, `delete-wfms-account`, and `manage-wfms-account` from this folder (`supabase functions deploy create-wfms-account`, `supabase functions deploy delete-wfms-account`, and `supabase functions deploy manage-wfms-account`). Sign in to the CLI with an account that can deploy functions and link the appropriate project if prompted.
- The Edge Function checks the caller's active Super Admin profile, creates the Supabase Auth user, adds the `wfms_profiles` row, and stores Staff employee assignments. It uses Supabase's server-side service role key; that key must stay in the Edge Function environment and must never be added to `index.html`.
- The new account gets a generated temporary password shown once to the Super Admin. The user must change it on first sign-in and complete the existing two-factor setup. Use the user's real email address; account email is marked confirmed so the temporary password can be used immediately.
- Map each device user ID to a WFMS employee before importing. F01H logs are deduplicated; earliest punch is time-in and latest punch is time-out. A single punch stays open until another punch is imported.
- Do not upload `001_UserInfo.dat`: it may contain biometric enrollment data and is not needed. The device export's names are not sent to Supabase.
- Super Admin and Admin can read the full roster and records. Staff access is
  limited to assigned employee profiles, punches, schedules, and leave.
- Employee access is limited to the employee's own records. Staff status
  overrides remain browser-local.
- Super Admin account creation is backed by the `create-wfms-account` Edge
  Function. Permanent deletion is backed by `delete-wfms-account`; it removes
  the Supabase Auth user and cascades the WFMS profile and Staff assignments.
  The function prevents self-deletion and deletion of the last active Super
  Admin. Attendance records remain, with deleted-user references cleared.
- Account activation/deactivation and temporary password resets are backed by
  `manage-wfms-account`. It checks for an active Super Admin, prevents
  self-deactivation and deactivation of the last active Super Admin, and shows a
  generated reset password only once. Keep the service-role key exclusively in
  the Edge Function environment.
