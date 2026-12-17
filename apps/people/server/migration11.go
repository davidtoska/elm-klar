package main

// migration11 is S25: indexes the full-seed measurements asked for (EXPLAIN QUERY PLAN and
// timings at 3 650 people, 21 000 leave requests and 112 000 leave days).
//
//   - leave_requests_person_kind: the balance cards of /leave/balances count a person's
//     approved requests of one kind. With only leave_status(status, start_date) the planner
//     read every approved request from the cut-off day on (60 ms a person, 2.5 s a page);
//     this index goes straight to the person.
//   - leave_days_sick: the sick-day queries of /reports/absence read the sick days of a
//     range as an index scan only (day, part and request).
//   - leave_days_cover: the by-department table of the same report reads the days of a
//     range with the department, type, part and person without touching the table.
const migration11 = `
CREATE INDEX leave_requests_person_kind ON leave_requests(employee_id, kind, status, start_date);
CREATE INDEX leave_days_sick ON leave_days(type_code, day, part_c, request_id);
CREATE INDEX leave_days_cover ON leave_days(day, department_id, type_code, part_c, employee_id);
`
