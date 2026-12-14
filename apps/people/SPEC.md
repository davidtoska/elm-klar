# People: specification

People is an HR application for a company of about 3,000 employees. It is a
Klar consumer: an Elm client on public Klar modules only, a Go `net/http`
server and SQLite (`modernc.org/sqlite`). Business rules live in Go; the client
shows state and reports server problems per field.

## Users and roles

| Role | Demo user | Can do |
| --- | --- | --- |
| Employee | `employee@people.example` | Browse the directory, see own profile and compensation, edit own phone, address and emergency contact, request and cancel own leave, see own reviews and onboarding. |
| Manager | `manager@people.example` | Everything an employee can, plus: see the team's personal details, approve or reject leave of direct reports, see the team calendar, write reviews for direct reports, tick onboarding tasks of the team, see the dashboard. |
| HR admin | `hr@people.example` | Everything: create and edit employees (all sections, including compensation), departments, all leave, all reviews, the audit log, the permission overview. |

Authorization is decided on the server. The permission table is one list in Go
(`permissions.go`) used by the handlers and returned by `GET /api/permissions`
for the client's PermissionMatrix.

## Screens (client, 12+)

Built so far: 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 13, 15 and 16; marked **(built)**.

1. Sign in (demo users listed, language switch).
2. Dashboard: headcount, on leave today, pending approvals, charts (headcount by
   department, hires per month, leave by kind). **(built)**
3. Employee directory: server paging, sorting, search, department and status filters.
4. Employee detail: sections personal, job, compensation, emergency contact; change history; onboarding checklist (tick a task). **(built, `/people/:id`)**
5. Employee form (create/edit): long form in sections, server field errors, version conflict. **(built, `/people/new`, `/people/:id/edit`)**
6. Departments / org chart with Klar.Tree. **(built, `/departments`)**
7. Department detail with members. **(built, `/departments/:id`)**
8. My leave: balance, own requests (cancel), new request form. **(built, `/leave`)**
9. Leave approvals (manager/HR): pending queue with decide dialog. **(built, `/approvals`)**
10. Team calendar: month grid of absences for the team or department.
11. Performance reviews: list (mine, team, all), create a draft, submit. **(built, `/reviews`)**
12. Onboarding checklists.
13. Audit log (HR): filter by entity, action, text. **(built, `/audit`)**
14. Roles and permissions: PermissionMatrix.
15. Settings: language (English/Norwegian), mode (light/dark/system), density (compact/normal/comfortable). **(built)**
16. Search / command palette (Ctrl+K): employees, departments, screens. **(built)**

## Data model (SQLite, migrations 1 to 3)

- `departments(id, name, parent_id, head_id, cost_center)`: a tree.
- `employees(id, number, first_name, last_name, email, phone, title, department_id, manager_id, status, location, employment_type, hire_date, birth_date, address, salary, currency, bonus_percent, emergency_*, version, updated_at)`.
- `users(id, employee_id, email, role, password_hash)` and `sessions(token_hash, user_id, expires)`.
- `history(id, employee_id, at, actor, field, old_value, new_value)`: change history, 10,000+ rows.
- `leave_requests(id, employee_id, kind, start_date, end_date, days, status, reason, decided_by, decided_at, decision_comment)` and `leave_days(request_id, employee_id, day)`, the largest table.
- `reviews(id, employee_id, reviewer_id, period, rating, status, summary)`.
- `onboarding_tasks(id, employee_id, title, due_date, done, done_at)`.
- `audit(id, at, actor_id, actor_name, action, entity, entity_id, summary)`: written in the same transaction as every write.
- `idempotency(key, scope, status, body, at)` and `preferences(user_id, locale, theme, density)` (the column `theme` holds the mode; the API calls it `mode`, as `Settings.encodePreferences` writes it).

## HTTP contract

JSON under `/api`. Lists answer `{items,total,page,pageSize}` with `page`,
`pageSize`, `sort`, `dir`, `q` and list-specific filters. Errors answer
`{code,message,fields:{name:message}}`: 401 unauthenticated, 403 forbidden,
404 not found, 409 conflict (stale `version`, wrong state), 422 validation
(per-field). Extra reads for the forms: `GET /api/employee-options?q=&reports=1` (at most 20 people for a manager or review pick list) and `GET /api/employees?department=ID&direct=1` (members of one department, without sub-departments). Every POST, PUT and DELETE (except sign-in) needs an
`Idempotency-Key` header; a repeat with the same key and body returns the first
response with `Idempotent-Replay: true`; the same key with another body or path
is 422.

## Main journeys

1. HR hires someone: form with server validation, onboarding checklist appears, history and audit rows are written.
2. Employee requests leave: balance and overlap are checked on the server; the manager approves or rejects with a comment; leave days appear in the team calendar.
3. Manager writes a review for a direct report, submits it; the employee sees it.
4. Employee updates the emergency contact; HR sees it in the change history and the audit log.
5. HR searches for an employee with Ctrl+K and opens the record by keyboard.
