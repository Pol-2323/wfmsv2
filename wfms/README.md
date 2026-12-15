# Workforce Management System (WFMS)

WFMS is a single-page workforce management web application for Travel & Tours. It brings together employee schedules, leave requests, time punches, weekly timesheets, and workforce analytics. The app is built as a standalone `index.html` file and uses Supabase for authentication and selected shared records.

This README describes the implementation in this workspace. Some visible prototype features are still browser-local; check [Current limitations](#current-limitations) before treating them as shared or production-ready behavior.

## Contents

- [Project files](#project-files)
- [Features](#features)
- [User roles](#user-roles)
- [Typical workflows](#typical-workflows)
- [Data and architecture](#data-and-architecture)
- [Run and deploy](#run-and-deploy)
- [Supabase setup](#supabase-setup)
- [Current limitations](#current-limitations)

## Project files

```text
wfms/
├── index.html                 # Complete frontend application
└── supabase/
    ├── schema.sql             # Fresh-project database schema, RPCs, grants, and RLS
    ├── README.md              # Supabase setup and migration notes
    ├── link-fresh-auth-users.template.sql
    └── historical migration and account-link scripts
```

There is no package manager or build step in the current version. The UI, styles, and JavaScript are contained in `index.html`.

## Features

### Dashboard

Shows role-scoped roster size, shifts scheduled today, pending leave requests, weekly hours, late and absent counts, overtime, today's schedule, recent leave activity, and the next scheduled day.

### Time and Attendance

- Displays weekly scheduled shifts, clock-in/out times, and attendance status.
- An Employee can clock in and clock out for their own linked employee profile.
- Supabase records punch timestamps on the server and derives the work date using `Asia/Manila`.
- A unique employee/work-date rule allows one daily punch row. Clock out closes the open punch.
- Admin and Staff have a Present/Late/Absent status override in the UI; these overrides are local to the current browser.

### Shift and Schedule Management

- Weekly schedule grid with employee, date, start/end time, and tour/duty label.
- Authorized users can add, remove, and save shifts. Future shifts can be moved by drag and drop.
- Approved leave blocks a shift on that date; overlapping shifts are checked.
- Shared schedule records are stored in Supabase.

### Timesheet Management

Shows daily worked time and weekly worked, leave, total, and overtime hours for the signed-in user's visible employees. Overtime is calculated above 40 worked hours per week. Approved leave contributes standard leave hours.

### Leave Management

- Employee can file a Paid, Unpaid, or Sick leave request for their linked profile, with a date range, reason, and optional attachment (up to 750 KB).
- Requests have Pending, Approved, or Denied status.
- Admin and Staff can review requests within their permitted scope.
- Approval appears in schedule and attendance views and contributes leave hours to timesheets and analytics.
- Authorized reviewers can move requests to Recently Deleted, restore them, or permanently delete them.
- Shared leave request records are stored in Supabase.

### Workforce Analytics

- Weekly scorecards for attendance rate, logged hours, overtime, late incidents, absences, leave utilization, and estimated labor cost.
- Six-week attendance trend, hours-by-employee chart, and approved leave by type.
- Workforce performance table with a selectable date range.
- CSV export for Excel-compatible spreadsheet use and browser print.
- The date range applies to the performance table and CSV. Scorecards and charts stay on the selected week.
- Estimated labor cost uses configured employee hourly rates and a 1.25 overtime multiplier. It is a management estimate, not payroll.

### User Accounts and My Account

- The User Accounts navigation is visible to Super Admin.
- Super Admin can create, deactivate/reactivate, reset passwords, and permanently
  delete linked Supabase accounts through protected Edge Functions.
- My Account displays the current profile and allows a user to change their own password through Supabase Auth.
- The first Super Admin is bootstrapped through Supabase Auth and the profile-link SQL template.

### Notifications and Workforce Assistant

- In-app notifications cover schedule and leave events.
- The optional Workforce Assistant supports demo mode or direct requests to an external AI provider. It can parse supported schedule, attendance-status, and leave actions when permitted by app role checks.

## User roles

| Role | Data visibility | Current WFMS actions |
| --- | --- | --- |
| **Super Admin** | Full roster and records | System-wide viewing and User Accounts navigation. The current UI does not provide operational schedule, attendance-override, or leave-decision controls for this role. |
| **Admin** | Full roster and records | Create/edit schedules, set browser-local attendance status overrides, and review/manage leave for the full roster. Actual cloud Auth account administration is performed in Supabase. |
| **Staff** | Assigned employees only | Create/edit schedules, set browser-local attendance status overrides, and review/manage leave for assigned employees. Staff assignments are stored in `wfms_staff_assignments`. |
| **Employee** | Own linked employee profile | View own records, submit own leave request, and clock in/out through the Supabase clock functions. |

The frontend role gates and database policies both matter. For example, database policies permit Super Admin access to schedules and leave, but the current UI's edit controls are granted to Admin and Staff. Account buttons shown in User Accounts change local prototype state and do not administer cloud Auth users.

## Typical workflows

### Sign in

1. The user signs in with the email and password registered in Supabase Auth.
2. WFMS looks up the matching `wfms_profiles` row using the Auth user ID.
3. An inactive or unlinked profile is denied access.
4. For Staff, WFMS loads assigned employee IDs and uses them to scope the interface and permitted records.
5. The current app has a frontend authenticator-code enrollment/verification step, then opens the role-scoped dashboard.

### Record time

1. Employee opens Time and Attendance and chooses Clock in.
2. WFMS calls `wfms_clock_in()` with the authenticated session.
3. The database checks the active Employee profile and linked employee ID, then stores the punch with server time.
4. Employee chooses Clock out; `wfms_clock_out()` closes the open punch.
5. WFMS reloads the authorized records from Supabase and displays the time in Philippine time.

### Manage a shift

1. Admin chooses an employee from the full roster, or Staff chooses an assigned employee.
2. User adds the shift date, start/end time, and tour/duty label.
3. WFMS checks approved leave and overlapping shifts.
4. User saves; the schedule is synchronized to `wfms_schedules` in Supabase.

### Process leave

1. Employee submits a request for their own linked employee profile.
2. The request is saved as Pending in `wfms_leave_requests`.
3. Admin or assigned Staff reviews and approves or denies it.
4. Approval appears in schedule and attendance views and updates timesheet/analytics calculations.

## Data and architecture

### Supabase tables

| Table | Purpose |
| --- | --- |
| `wfms_profiles` | Maps a Supabase Auth user ID to username, display name, role, linked employee ID, and active status. |
| `wfms_staff_assignments` | Defines which employee records a Staff profile may access. |
| `attendance_punches` | Server-timestamped employee time-in/time-out rows; one row per employee per Manila work date. |
| `wfms_schedules` | Shared employee shifts. |
| `wfms_leave_requests` | Shared leave requests, decisions, attachment data, and deleted/restored state. |

There is no employee master table in the current schema. The six roster entries and hourly rates (`e1`–`e6`) are defined in `index.html`; the employee ID is used to connect those entries to profiles, assignments, punches, schedules, and leave.

### Access control

- Row Level Security (RLS) is enabled on WFMS tables.
- Employee reads are limited to the linked employee ID.
- Staff reads and writes are limited through their assignment rows.
- Admin and Super Admin have system-wide read access in the database policies.
- Browser clients do not receive direct write grants for `attendance_punches`; time punches must go through the authenticated clock RPCs.
- The browser uses a Supabase **publishable** key. Never place a Supabase secret or `service_role` key in frontend code.

### Browser storage

The current app also uses browser storage for local state. See [Current limitations](#current-limitations) for which records and settings are not shared through Supabase.

## Run and deploy

1. Serve `index.html` from a local HTTP server for local review, or host the file on a static web host.
2. Configure a Supabase project as described in [supabase/README.md](supabase/README.md).
3. Set the project's URL and publishable key in the Supabase configuration constants near the top of the Supabase integration section in `index.html`.
4. Deploy the updated `index.html` to the static host.
5. Sign in with the email/password for each Auth user and check profile linking and role scope.

No separate custom backend server or frontend compilation command is required for this single-file version. Supabase provides the hosted database and Auth API.

## Supabase setup

For complete fresh-project instructions, use [supabase/README.md](supabase/README.md). In short:

1. Run `supabase/schema.sql` in the new project's SQL Editor.
2. Create the Auth users in Supabase Authentication.
3. Link each new Auth UID to a WFMS profile using `link-fresh-auth-users.template.sql` and assign Staff employees.
4. Configure the Project URL and publishable key in `index.html`.
5. Deploy and verify each role.

Do not run the historical Super Admin, Manager-to-Staff, or schedules/leave migrations on a fresh project that already used the final `schema.sql`. Do not reuse old project's Auth UIDs.

## Current limitations

- **No biometric device integration:** the current attendance feature is a web clock for Employee profiles. The database RPCs reject other roles; no fingerprint/face device, USB importer, or hardware connector is implemented.
- **Manual attendance overrides are local:** Admin/Staff status changes are stored in browser state and are not shared as Supabase punch records.
- **Roster is frontend-defined:** six employee records are hard-coded; there is no employee CRUD screen or employee master table.
- **User Accounts requires deployed Edge Functions:** account create, status changes, password resets, and deletion use protected Supabase functions. The first Super Admin is still bootstrapped through Supabase Auth and SQL.
- **Two-factor verification is app-local:** the TOTP flow and its enrollment state are managed by the frontend/browser; it is not a Supabase Auth MFA challenge in this version.
- **Notifications are browser-local:** they do not sync between devices and are not sent by email or push.
- **Leave attachments are not in Supabase Storage:** attachment data is stored with the leave request record.
- **AI key is browser-local:** optional provider calls are made directly from the browser; production deployment should move provider access behind a secure server.
- **Analytics are not payroll:** labor cost is only an estimate. Reports can be printed from the browser or downloaded as CSV; there is no separate PDF report generator.
- **Fresh project data:** old attendance, schedules, and leave records do not automatically transfer to a new Supabase project.

## Verification checklist

- [ ] Confirm `wfms_profiles`, `wfms_staff_assignments`, `attendance_punches`, `wfms_schedules`, and `wfms_leave_requests` exist.
- [ ] Confirm the `wfms_clock_in()` and `wfms_clock_out()` functions and RLS policies are present.
- [ ] Sign in with each profile and confirm its intended employee visibility.
- [ ] Test Employee clock-in and clock-out and verify the new row in `attendance_punches`.
- [ ] Test schedule create/update and leave submit/decision, then confirm shared records in Supabase.
- [ ] Confirm that manual attendance overrides and notifications remain local to the browser.

