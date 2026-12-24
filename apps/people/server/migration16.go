package main

// migration16 is S22: the yearly pay round. A line belongs to one active employee; the guide
// says how much to suggest for a rating and a place in the band (basis points).
const migration16 = `
CREATE TABLE merit_rounds(
	id INTEGER PRIMARY KEY,
	name TEXT NOT NULL,
	effective_date TEXT NOT NULL,
	budget_bp INTEGER NOT NULL,
	status TEXT NOT NULL DEFAULT 'draft' CHECK(status IN ('draft','submitted','approved','rejected','applied')),
	created_by INTEGER NOT NULL,
	created_at TEXT NOT NULL,
	version INTEGER NOT NULL DEFAULT 1);
CREATE TABLE merit_lines(
	round_id INTEGER NOT NULL REFERENCES merit_rounds(id),
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	department_id INTEGER NOT NULL,
	manager_id INTEGER,
	current_minor INTEGER NOT NULL,
	currency TEXT NOT NULL,
	proposed_minor INTEGER NOT NULL,
	rating INTEGER NOT NULL DEFAULT 0,
	suggested_bp INTEGER,
	note TEXT NOT NULL DEFAULT '',
	version INTEGER NOT NULL DEFAULT 1,
	PRIMARY KEY(round_id, employee_id)) WITHOUT ROWID;
CREATE INDEX merit_lines_department ON merit_lines(round_id, department_id);
CREATE TABLE merit_guide(
	rating INTEGER NOT NULL,
	ratio_band TEXT NOT NULL CHECK(ratio_band IN ('low','mid','high')),
	suggested_bp INTEGER NOT NULL,
	PRIMARY KEY(rating, ratio_band)) WITHOUT ROWID;
INSERT INTO merit_guide(rating,ratio_band,suggested_bp) VALUES
	(1,'low',0),(1,'mid',0),(1,'high',0),
	(2,'low',150),(2,'mid',100),(2,'high',0),
	(3,'low',350),(3,'mid',300),(3,'high',150),
	(4,'low',500),(4,'mid',400),(4,'high',250),
	(5,'low',650),(5,'mid',550),(5,'high',400);
`
