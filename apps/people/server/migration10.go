package main

// migration10 is S19 (plan 3.1): review cycles with forms, ratings and results. The old
// reviews table (one row per person and period) is dropped; it has no children.
const migration10 = `
DROP TABLE reviews;
CREATE TABLE review_cycles(
	id INTEGER PRIMARY KEY,
	name TEXT NOT NULL,
	period_from TEXT NOT NULL,
	period_to TEXT NOT NULL,
	self_due TEXT NOT NULL,
	manager_due TEXT NOT NULL,
	calibration_due TEXT NOT NULL,
	audience TEXT NOT NULL DEFAULT '',
	status TEXT NOT NULL CHECK(status IN ('draft','self','manager','calibration','shared','closed')),
	version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE review_forms(
	id INTEGER PRIMARY KEY,
	cycle_id INTEGER NOT NULL REFERENCES review_cycles(id),
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	kind TEXT NOT NULL CHECK(kind IN ('self','manager')),
	author_id INTEGER NOT NULL REFERENCES employees(id),
	status TEXT NOT NULL CHECK(status IN ('not_started','draft','submitted')),
	overall INTEGER NOT NULL DEFAULT 0,
	summary TEXT NOT NULL DEFAULT '',
	strengths TEXT NOT NULL DEFAULT '',
	growth TEXT NOT NULL DEFAULT '',
	submitted_at TEXT NOT NULL DEFAULT '',
	version INTEGER NOT NULL DEFAULT 1,
	UNIQUE(cycle_id, employee_id, kind));
CREATE INDEX review_forms_author ON review_forms(author_id, status);
CREATE TABLE review_ratings(
	form_id INTEGER NOT NULL REFERENCES review_forms(id),
	competency TEXT NOT NULL,
	rating INTEGER NOT NULL,
	comment TEXT NOT NULL DEFAULT '',
	PRIMARY KEY(form_id, competency));
CREATE TABLE review_results(
	cycle_id INTEGER NOT NULL REFERENCES review_cycles(id),
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	department_id INTEGER NOT NULL,
	manager_id INTEGER NOT NULL DEFAULT 0,
	proposed INTEGER NOT NULL DEFAULT 0,
	final INTEGER NOT NULL DEFAULT 0,
	potential TEXT NOT NULL DEFAULT '',
	note TEXT NOT NULL DEFAULT '',
	calibrated_by INTEGER NOT NULL DEFAULT 0,
	calibrated_at TEXT NOT NULL DEFAULT '',
	shared_at TEXT NOT NULL DEFAULT '',
	acknowledged_at TEXT NOT NULL DEFAULT '',
	version INTEGER NOT NULL DEFAULT 1,
	PRIMARY KEY(cycle_id, employee_id));
CREATE INDEX review_results_department ON review_results(cycle_id, department_id);
`
