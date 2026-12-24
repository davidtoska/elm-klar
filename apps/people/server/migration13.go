package main

// migration13 is S19b: a person's goals, and one row for every update of the progress.
const migration13 = `
CREATE TABLE goals(
	id INTEGER PRIMARY KEY,
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	title TEXT NOT NULL,
	description TEXT NOT NULL DEFAULT '',
	status TEXT NOT NULL DEFAULT 'open' CHECK(status IN ('open','achieved','missed','dropped')),
	progress INTEGER NOT NULL DEFAULT 0 CHECK(progress BETWEEN 0 AND 100),
	due_date TEXT NOT NULL,
	version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX goals_employee ON goals(employee_id, status);
CREATE TABLE goal_updates(
	id INTEGER PRIMARY KEY,
	goal_id INTEGER NOT NULL REFERENCES goals(id),
	progress INTEGER NOT NULL,
	status TEXT NOT NULL,
	note TEXT NOT NULL DEFAULT '',
	by_id INTEGER NOT NULL,
	at TEXT NOT NULL);
CREATE INDEX goal_updates_goal ON goal_updates(goal_id, id);
`
