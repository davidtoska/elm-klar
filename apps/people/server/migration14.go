package main

// migration14 is S28: the follow-up of a long sick leave as a task of the manager. It also
// trades three indexes: two on leave_days were prefixes of leave_days_cover, and the list
// of leave requests now has an index in the order it is shown.
const migration14 = `
CREATE TABLE sick_followups(
	id INTEGER PRIMARY KEY,
	request_id INTEGER NOT NULL REFERENCES leave_requests(id),
	kind TEXT NOT NULL CHECK(kind IN ('plan','meeting')),
	assignee_id INTEGER NOT NULL,
	due_day TEXT NOT NULL,
	status TEXT NOT NULL DEFAULT 'open' CHECK(status IN ('open','done','cancelled')),
	note TEXT NOT NULL DEFAULT '',
	created_at TEXT NOT NULL,
	done_by INTEGER,
	done_at TEXT,
	UNIQUE(request_id, kind));
CREATE INDEX sick_followups_assignee ON sick_followups(assignee_id, status);
CREATE INDEX leave_requests_open ON leave_requests(employee_id) WHERE is_open=1;
DROP INDEX leave_days_report;
DROP INDEX leave_days_day;
DROP INDEX leave_range;
CREATE INDEX leave_requests_start ON leave_requests(start_date, id);
`
