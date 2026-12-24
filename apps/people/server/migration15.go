package main

// migration15 is S27: job and pay changes a manager proposes, and a new bank account that
// waits for Payroll. The steps are rows of approval_steps (subject 'change' and 'bank').
const migration15 = `
CREATE TABLE change_requests(
	id INTEGER PRIMARY KEY,
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	kind TEXT NOT NULL CHECK(kind IN ('change','bank')),
	payload TEXT NOT NULL,
	status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','rejected','cancelled')),
	requested_by INTEGER NOT NULL,
	created_at TEXT NOT NULL,
	decided_at TEXT NOT NULL DEFAULT '',
	version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX change_requests_employee ON change_requests(employee_id, status);
CREATE UNIQUE INDEX change_requests_one ON change_requests(employee_id, kind) WHERE status='pending';
`
