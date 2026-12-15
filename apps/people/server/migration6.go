package main

import (
	"fmt"
	"strings"
)

// leaveCountries are the countries that have leave policies; Denmark follows Norway.
var leaveCountries = []string{"NO", "SE", "GB", "DK"}

// policySeed is one row of leave_policies before the country is known.
type policySeed struct {
	typ, method                                                string
	annual, extraFromAge, extra, carryCap                      int
	carryExpiry                                                string
	halfDays                                                   bool
	notice, maxDays, negative, statutory                       int
	chain                                                      string
	hrOver, selfDays, selfSpells, employer, followup, dialogue int
}

// policySeeds lists the default policies of plan 3.2, by country.
func policySeeds(country string) []policySeed {
	vac := policySeed{typ: "vacation", method: "grant", annual: 2500, extraFromAge: 60, extra: 500, carryCap: 1200, halfDays: true, statutory: 2100, chain: "manager", hrOver: 10}
	sick := policySeed{typ: "sick", method: "none", chain: "none", selfDays: 3, selfSpells: 4, employer: 16, followup: 28, dialogue: 49}
	switch country {
	case "SE":
		vac = policySeed{typ: "vacation", method: "grant", annual: 2500, carryCap: 500, halfDays: true, statutory: 2500, chain: "manager"}
		sick = policySeed{typ: "sick", method: "none", chain: "none", selfDays: 7}
	case "GB":
		vac = policySeed{typ: "vacation", method: "monthly", annual: 2500, carryCap: 500, carryExpiry: "03-31", halfDays: true, statutory: 2000, chain: "manager"}
		sick = policySeed{typ: "sick", method: "none", chain: "none", selfDays: 7}
	}
	return []policySeed{
		vac, sick,
		{typ: "care", method: "grant", annual: 1000, halfDays: true, chain: "none"},
		{typ: "parental", method: "none", notice: 28, chain: "hr"},
		{typ: "unpaid", method: "none", chain: "manager_hr"},
	}
}

// migration6 is S9a (plan 3.1): leave types and policies, the ledger, approval
// tables (filled by S9b), delegations, comments and notifications (S16), and the
// new columns of leave_requests and leave_days. The old kind names move to codes.
func migration6() string {
	var b strings.Builder
	b.WriteString(`
CREATE TABLE leave_types(
	code TEXT PRIMARY KEY,
	name_en TEXT NOT NULL,
	name_nb TEXT NOT NULL,
	has_balance INTEGER NOT NULL,
	private INTEGER NOT NULL,
	tone TEXT NOT NULL,
	position INTEGER NOT NULL);
INSERT INTO leave_types(code,name_en,name_nb,has_balance,private,tone,position) VALUES
	('vacation','Vacation','Ferie',1,0,'info',1),
	('sick','Sick leave','Sykefravær',0,1,'danger',2),
	('care','Care leave','Omsorgspermisjon',1,1,'warning',3),
	('parental','Parental leave','Foreldrepermisjon',0,1,'success',4),
	('unpaid','Unpaid leave','Ulønnet permisjon',0,0,'neutral',5);
CREATE TABLE leave_policies(
	id INTEGER PRIMARY KEY,
	type_code TEXT NOT NULL REFERENCES leave_types(code),
	country TEXT NOT NULL,
	method TEXT NOT NULL CHECK(method IN ('grant','monthly','none')),
	annual_c INTEGER NOT NULL DEFAULT 0,
	extra_from_age INTEGER NOT NULL DEFAULT 0,
	extra_c INTEGER NOT NULL DEFAULT 0,
	carry_cap_c INTEGER NOT NULL DEFAULT 0,
	carry_expiry TEXT,
	half_days INTEGER NOT NULL DEFAULT 0,
	min_notice_days INTEGER NOT NULL DEFAULT 0,
	max_days INTEGER NOT NULL DEFAULT 0,
	negative_limit_c INTEGER NOT NULL DEFAULT 0,
	statutory_min_c INTEGER NOT NULL DEFAULT 0,
	chain TEXT NOT NULL CHECK(chain IN ('none','manager','manager_hr','hr')),
	hr_step_over_days INTEGER NOT NULL DEFAULT 0,
	selfcert_max_days INTEGER NOT NULL DEFAULT 0,
	selfcert_max_spells INTEGER NOT NULL DEFAULT 0,
	employer_period_days INTEGER NOT NULL DEFAULT 0,
	followup_plan_day INTEGER NOT NULL DEFAULT 0,
	dialogue_meeting_day INTEGER NOT NULL DEFAULT 0,
	version INTEGER NOT NULL DEFAULT 1,
	UNIQUE(type_code, country));
`)
	for _, country := range leaveCountries {
		src := country
		if country == "DK" {
			src = "NO"
		}
		for _, p := range policySeeds(src) {
			expiry := "NULL"
			if p.carryExpiry != "" {
				expiry = "'" + p.carryExpiry + "'"
			}
			fmt.Fprintf(&b, "INSERT INTO leave_policies(type_code,country,method,annual_c,extra_from_age,extra_c,carry_cap_c,carry_expiry,half_days,min_notice_days,max_days,negative_limit_c,statutory_min_c,chain,hr_step_over_days,selfcert_max_days,selfcert_max_spells,employer_period_days,followup_plan_day,dialogue_meeting_day) VALUES('%s','%s','%s',%d,%d,%d,%d,%s,%d,%d,%d,%d,%d,'%s',%d,%d,%d,%d,%d,%d);\n",
				p.typ, country, p.method, p.annual, p.extraFromAge, p.extra, p.carryCap, expiry, boolInt(p.halfDays), p.notice, p.maxDays, p.negative, p.statutory, p.chain, p.hrOver, p.selfDays, p.selfSpells, p.employer, p.followup, p.dialogue)
		}
	}
	b.WriteString(`
CREATE TABLE leave_ledger(
	id INTEGER PRIMARY KEY,
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	type_code TEXT NOT NULL REFERENCES leave_types(code),
	leave_year INTEGER NOT NULL,
	effective TEXT NOT NULL,
	kind TEXT NOT NULL CHECK(kind IN ('opening','grant','accrual','carry_over','taken','reversal','expired','carry_expired','adjustment')),
	amount_c INTEGER NOT NULL,
	request_id INTEGER,
	note TEXT NOT NULL DEFAULT '',
	created_by INTEGER NOT NULL DEFAULT 0,
	created_at TEXT NOT NULL);
CREATE INDEX leave_ledger_person ON leave_ledger(employee_id, type_code, leave_year, effective);
CREATE INDEX leave_ledger_year ON leave_ledger(leave_year, type_code, employee_id);
CREATE INDEX leave_ledger_request ON leave_ledger(request_id);
CREATE INDEX leave_ledger_effective ON leave_ledger(effective, id);
ALTER TABLE leave_requests ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE leave_requests ADD COLUMN half_start INTEGER NOT NULL DEFAULT 0;
ALTER TABLE leave_requests ADD COLUMN half_end INTEGER NOT NULL DEFAULT 0;
ALTER TABLE leave_requests ADD COLUMN amount_c INTEGER NOT NULL DEFAULT 0;
ALTER TABLE leave_requests ADD COLUMN needs_certificate INTEGER NOT NULL DEFAULT 0;
ALTER TABLE leave_requests ADD COLUMN is_open INTEGER NOT NULL DEFAULT 0;
ALTER TABLE leave_requests ADD COLUMN grade_percent INTEGER NOT NULL DEFAULT 100;
ALTER TABLE leave_requests ADD COLUMN registered_by INTEGER;
ALTER TABLE leave_requests ADD COLUMN updated_at TEXT NOT NULL DEFAULT '';
UPDATE leave_requests SET kind='vacation' WHERE kind='annual';
UPDATE leave_requests SET kind='care' WHERE kind='study';
UPDATE leave_requests SET amount_c=days*100, updated_at=created_at;
CREATE INDEX leave_requests_created ON leave_requests(created_at, id);
ALTER TABLE leave_days ADD COLUMN type_code TEXT NOT NULL DEFAULT '';
ALTER TABLE leave_days ADD COLUMN department_id INTEGER NOT NULL DEFAULT 0;
ALTER TABLE leave_days ADD COLUMN part_c INTEGER NOT NULL DEFAULT 100;
UPDATE leave_days SET type_code=(SELECT r.kind FROM leave_requests r WHERE r.id=leave_days.request_id),
	department_id=(SELECT e.department_id FROM employees e WHERE e.id=leave_days.employee_id);
CREATE INDEX leave_days_report ON leave_days(day, department_id, type_code);
CREATE TABLE leave_comments(
	id INTEGER PRIMARY KEY,
	request_id INTEGER NOT NULL REFERENCES leave_requests(id),
	author_id INTEGER NOT NULL,
	body TEXT NOT NULL,
	created_at TEXT NOT NULL);
CREATE INDEX leave_comments_request ON leave_comments(request_id, id);
CREATE TABLE approval_steps(
	id INTEGER PRIMARY KEY,
	subject TEXT NOT NULL CHECK(subject IN ('leave','change','bank','merit')),
	subject_id INTEGER NOT NULL,
	position INTEGER NOT NULL,
	label TEXT NOT NULL,
	quorum TEXT NOT NULL CHECK(quorum IN ('any','all')),
	due TEXT NOT NULL DEFAULT '');
CREATE INDEX approval_steps_subject ON approval_steps(subject, subject_id, position);
CREATE TABLE approval_approvers(
	step_id INTEGER NOT NULL REFERENCES approval_steps(id),
	employee_id INTEGER NOT NULL,
	decision TEXT NOT NULL DEFAULT 'pending' CHECK(decision IN ('pending','approved','rejected')),
	decided_at TEXT,
	comment TEXT NOT NULL DEFAULT '',
	acting_for INTEGER,
	PRIMARY KEY(step_id, employee_id));
CREATE INDEX approval_approvers_person ON approval_approvers(employee_id, decision);
CREATE TABLE delegations(
	id INTEGER PRIMARY KEY,
	manager_id INTEGER NOT NULL,
	delegate_id INTEGER NOT NULL,
	from_date TEXT NOT NULL,
	to_date TEXT NOT NULL,
	created_at TEXT NOT NULL);
CREATE INDEX delegations_manager ON delegations(manager_id, from_date);
CREATE TABLE notifications(
	id INTEGER PRIMARY KEY,
	employee_id INTEGER NOT NULL,
	kind TEXT NOT NULL,
	params TEXT NOT NULL DEFAULT '{}',
	entity TEXT NOT NULL DEFAULT '',
	entity_id INTEGER NOT NULL DEFAULT 0,
	created_at TEXT NOT NULL,
	read_at TEXT,
	dismissed_at TEXT);
CREATE INDEX notifications_person ON notifications(employee_id, id);
`)
	return b.String()
}
