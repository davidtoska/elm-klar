package main

import (
	"fmt"
	"strings"
)

// bandFamilies are the job families of the salary bands (plan 3.1: 8 x 7 x 3).
var bandFamilies = []string{"engineering", "product", "design", "sales", "support", "operations", "finance", "people"}

// migration5 is S5 (plan 3.1): organisation reference data, effective-dated job
// and pay records, and the backfill that gives every employee of an older
// database one open record of each kind.
func migration5() string {
	return `
CREATE TABLE locations(
	id INTEGER PRIMARY KEY,
	name TEXT NOT NULL UNIQUE,
	country TEXT NOT NULL,
	currency TEXT NOT NULL);
CREATE TABLE holidays(
	country TEXT NOT NULL,
	day TEXT NOT NULL,
	name_en TEXT NOT NULL,
	name_nb TEXT NOT NULL,
	PRIMARY KEY(country, day));
ALTER TABLE employees ADD COLUMN country TEXT NOT NULL DEFAULT 'NO';
ALTER TABLE employees ADD COLUMN location_id INTEGER;
ALTER TABLE employees ADD COLUMN job_family TEXT NOT NULL DEFAULT '';
ALTER TABLE employees ADD COLUMN level INTEGER NOT NULL DEFAULT 3;
ALTER TABLE employees ADD COLUMN fte_percent INTEGER NOT NULL DEFAULT 100;
ALTER TABLE employees ADD COLUMN work_days TEXT NOT NULL DEFAULT '12345';
ALTER TABLE employees ADD COLUMN probation_end TEXT NOT NULL DEFAULT '';
ALTER TABLE employees ADD COLUMN notice_months INTEGER NOT NULL DEFAULT 3;
ALTER TABLE employees ADD COLUMN termination_date TEXT NOT NULL DEFAULT '';
ALTER TABLE employees ADD COLUMN termination_reason TEXT NOT NULL DEFAULT '';
ALTER TABLE employees ADD COLUMN gender TEXT NOT NULL DEFAULT '';
ALTER TABLE employees ADD COLUMN national_id TEXT NOT NULL DEFAULT '';
ALTER TABLE employees ADD COLUMN bank_account TEXT NOT NULL DEFAULT '';
ALTER TABLE employees ADD COLUMN private_phone TEXT NOT NULL DEFAULT '';
ALTER TABLE employees ADD COLUMN preferred_name TEXT NOT NULL DEFAULT '';
ALTER TABLE employees ADD COLUMN salary_minor INTEGER NOT NULL DEFAULT 0;
CREATE INDEX employees_location ON employees(location_id, id);
CREATE INDEX employees_termination ON employees(termination_date);
CREATE INDEX employees_level ON employees(level, id);
CREATE TABLE emergency_contacts(
	id INTEGER PRIMARY KEY,
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	position INTEGER NOT NULL,
	name TEXT NOT NULL,
	relation TEXT NOT NULL DEFAULT '',
	phone TEXT NOT NULL DEFAULT '');
CREATE INDEX emergency_contacts_employee ON emergency_contacts(employee_id, position);
ALTER TABLE departments ADD COLUMN hr_partner_id INTEGER;
ALTER TABLE departments ADD COLUMN min_coverage_percent INTEGER NOT NULL DEFAULT 50;
ALTER TABLE departments ADD COLUMN active INTEGER NOT NULL DEFAULT 1;
ALTER TABLE departments ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE departments ADD COLUMN updated_at TEXT NOT NULL DEFAULT '';
CREATE INDEX departments_parent ON departments(parent_id, id);
CREATE TABLE employment_records(
	id INTEGER PRIMARY KEY,
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	effective_from TEXT NOT NULL,
	effective_to TEXT,
	department_id INTEGER NOT NULL,
	title TEXT NOT NULL,
	job_family TEXT NOT NULL DEFAULT '',
	level INTEGER NOT NULL DEFAULT 3,
	manager_id INTEGER,
	location_id INTEGER,
	employment_type TEXT NOT NULL,
	fte_percent INTEGER NOT NULL DEFAULT 100,
	work_days TEXT NOT NULL DEFAULT '12345',
	reason TEXT NOT NULL CHECK(reason IN ('hire','promotion','transfer','reorganisation','contract','correction','termination')),
	note TEXT NOT NULL DEFAULT '',
	created_by INTEGER NOT NULL DEFAULT 0,
	created_at TEXT NOT NULL,
	cancelled_at TEXT);
CREATE INDEX employment_records_employee ON employment_records(employee_id, effective_from);
CREATE INDEX employment_records_span ON employment_records(effective_from, effective_to);
CREATE INDEX employment_records_department ON employment_records(department_id, effective_from);
CREATE INDEX employment_records_manager ON employment_records(manager_id, effective_from);
CREATE TABLE compensation_records(
	id INTEGER PRIMARY KEY,
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	effective_from TEXT NOT NULL,
	effective_to TEXT,
	salary_minor INTEGER NOT NULL,
	currency TEXT NOT NULL,
	bonus_percent INTEGER NOT NULL DEFAULT 0,
	band_id INTEGER,
	reason TEXT NOT NULL CHECK(reason IN ('hire','merit','promotion','market','correction')),
	note TEXT NOT NULL DEFAULT '',
	created_by INTEGER NOT NULL DEFAULT 0,
	created_at TEXT NOT NULL,
	cancelled_at TEXT);
CREATE INDEX compensation_records_employee ON compensation_records(employee_id, effective_from);
CREATE TABLE salary_bands(
	id INTEGER PRIMARY KEY,
	job_family TEXT NOT NULL,
	level INTEGER NOT NULL,
	currency TEXT NOT NULL,
	min_minor INTEGER NOT NULL,
	mid_minor INTEGER NOT NULL,
	max_minor INTEGER NOT NULL,
	version INTEGER NOT NULL DEFAULT 1,
	UNIQUE(job_family, level, currency));
CREATE TABLE fx_rates(
	currency TEXT PRIMARY KEY,
	nok_numerator INTEGER NOT NULL,
	nok_denominator INTEGER NOT NULL,
	as_of TEXT NOT NULL);
CREATE TABLE access_log(
	viewer_id INTEGER NOT NULL,
	employee_id INTEGER NOT NULL,
	grp TEXT NOT NULL,
	day TEXT NOT NULL,
	PRIMARY KEY(viewer_id, employee_id, grp, day));
CREATE INDEX access_log_employee ON access_log(employee_id, day);
CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO fx_rates(currency, nok_numerator, nok_denominator, as_of) VALUES('SEK',101,100,'2026-01-01'),('GBP',1350,100,'2026-01-01'),('DKK',150,100,'2026-01-01');
INSERT INTO settings(key, value) VALUES('company_name','Fjordlys AS');
` + bandInserts() + backfillSQL
}

// bandInserts writes the 168 salary bands: a midpoint that rises with the level,
// a range of 85 % to 120 % of it, the same figure in SEK and DKK, a tenth in GBP.
func bandInserts() string {
	var b strings.Builder
	for fi, family := range bandFamilies {
		for level := 1; level <= 7; level++ {
			for _, cur := range []struct {
				code   string
				factor int // percent of the NOK figure
			}{{"NOK", 100}, {"SEK", 100}, {"GBP", 10}} {
				mid := (450000 + fi*15000) * (100 + 28*(level-1)) / 100 * 100 * cur.factor / 100 // minor units
				fmt.Fprintf(&b, "INSERT INTO salary_bands(job_family,level,currency,min_minor,mid_minor,max_minor) VALUES('%s',%d,'%s',%d,%d,%d);\n",
					family, level, cur.code, mid*85/100, mid, mid*120/100)
			}
		}
	}
	return b.String()
}

// backfillSQL is idempotent: it fills locations and gives each employee that has
// none one open job record and one open pay record from the snapshot columns. The
// seed runs it too, after it has written the employees.
const backfillLocationsSQL = `
INSERT INTO locations(name, country, currency)
	SELECT DISTINCT e.location,
		CASE e.location WHEN 'Stockholm' THEN 'SE' WHEN 'Copenhagen' THEN 'DK' WHEN 'London' THEN 'GB' ELSE 'NO' END,
		CASE e.location WHEN 'Stockholm' THEN 'SEK' WHEN 'Copenhagen' THEN 'DKK' WHEN 'London' THEN 'GBP' ELSE 'NOK' END
	FROM employees e WHERE e.location NOT IN (SELECT name FROM locations);
UPDATE employees SET location_id=(SELECT l.id FROM locations l WHERE l.name=employees.location),
	country=COALESCE((SELECT l.country FROM locations l WHERE l.name=employees.location),'NO'),
	salary_minor=salary*100
	WHERE location_id IS NULL;
`

const backfillRecordsSQL = `
INSERT INTO employment_records(employee_id,effective_from,effective_to,department_id,title,job_family,level,manager_id,location_id,employment_type,fte_percent,work_days,reason,created_at)
	SELECT e.id,e.hire_date,NULL,e.department_id,e.title,e.job_family,e.level,e.manager_id,e.location_id,e.employment_type,e.fte_percent,e.work_days,'hire',e.updated_at
	FROM employees e WHERE NOT EXISTS (SELECT 1 FROM employment_records r WHERE r.employee_id=e.id);
INSERT INTO compensation_records(employee_id,effective_from,effective_to,salary_minor,currency,bonus_percent,reason,created_at)
	SELECT e.id,e.hire_date,NULL,e.salary_minor,e.currency,e.bonus_percent,'hire',e.updated_at
	FROM employees e WHERE NOT EXISTS (SELECT 1 FROM compensation_records r WHERE r.employee_id=e.id);
INSERT INTO emergency_contacts(employee_id,position,name,relation,phone)
	SELECT e.id,1,e.emergency_name,e.emergency_relation,e.emergency_phone
	FROM employees e WHERE e.emergency_name<>'' AND NOT EXISTS (SELECT 1 FROM emergency_contacts c WHERE c.employee_id=e.id);
`

const backfillSQL = backfillLocationsSQL + backfillRecordsSQL
