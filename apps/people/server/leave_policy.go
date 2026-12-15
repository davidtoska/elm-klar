package main

import (
	"database/sql"
	"errors"
)

// Leave types, policies and the person the rules are about.

type leaveType struct {
	Code       string `json:"code"`
	NameEn     string `json:"nameEn"`
	NameNb     string `json:"nameNb"`
	HasBalance bool   `json:"hasBalance"`
	Private    bool   `json:"private"`
	Tone       string `json:"tone"`
	Position   int    `json:"position"`
}

type leavePolicy struct {
	ID                 int64  `json:"id"`
	TypeCode           string `json:"type"`
	Country            string `json:"country"`
	Method             string `json:"method"`
	AnnualC            int    `json:"annualC"`
	ExtraFromAge       int    `json:"extraFromAge"`
	ExtraC             int    `json:"extraC"`
	CarryCapC          int    `json:"carryCapC"`
	CarryExpiry        string `json:"carryExpiry"`
	HalfDays           bool   `json:"halfDays"`
	MinNoticeDays      int    `json:"minNoticeDays"`
	MaxDays            int    `json:"maxDays"`
	NegativeLimitC     int    `json:"negativeLimitC"`
	StatutoryMinC      int    `json:"statutoryMinC"`
	Chain              string `json:"chain"`
	HrStepOverDays     int    `json:"hrStepOverDays"`
	SelfcertMaxDays    int    `json:"selfcertMaxDays"`
	SelfcertMaxSpells  int    `json:"selfcertMaxSpells"`
	EmployerPeriodDays int    `json:"employerPeriodDays"`
	FollowupPlanDay    int    `json:"followupPlanDay"`
	DialogueMeetingDay int    `json:"dialogueMeetingDay"`
	Version            int    `json:"version"`
}

const policySelect = `SELECT id,type_code,country,method,annual_c,extra_from_age,extra_c,carry_cap_c,COALESCE(carry_expiry,''),half_days,min_notice_days,max_days,negative_limit_c,statutory_min_c,chain,hr_step_over_days,selfcert_max_days,selfcert_max_spells,employer_period_days,followup_plan_day,dialogue_meeting_day,version FROM leave_policies`

func scanPolicy(row interface{ Scan(...any) error }) (*leavePolicy, error) {
	var p leavePolicy
	var half int
	err := row.Scan(&p.ID, &p.TypeCode, &p.Country, &p.Method, &p.AnnualC, &p.ExtraFromAge, &p.ExtraC, &p.CarryCapC, &p.CarryExpiry, &half, &p.MinNoticeDays, &p.MaxDays,
		&p.NegativeLimitC, &p.StatutoryMinC, &p.Chain, &p.HrStepOverDays, &p.SelfcertMaxDays, &p.SelfcertMaxSpells, &p.EmployerPeriodDays, &p.FollowupPlanDay, &p.DialogueMeetingDay, &p.Version)
	p.HalfDays = half == 1
	return &p, err
}

// policyFor finds the policy of a type in a country; a country without one follows Norway.
func policyFor(db DB, typ, country string) (*leavePolicy, error) {
	p, err := scanPolicy(db.QueryRow(policySelect+` WHERE type_code=? AND country=?`, typ, country))
	if errors.Is(err, sql.ErrNoRows) {
		p, err = scanPolicy(db.QueryRow(policySelect+` WHERE type_code=? AND country='NO'`, typ))
	}
	return p, err
}

func loadTypes(db DB) ([]leaveType, error) {
	rows, err := db.Query(`SELECT code,name_en,name_nb,has_balance,private,tone,position FROM leave_types ORDER BY position`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []leaveType{}
	for rows.Next() {
		var t leaveType
		var hb, pr int
		if err := rows.Scan(&t.Code, &t.NameEn, &t.NameNb, &hb, &pr, &t.Tone, &t.Position); err != nil {
			return nil, err
		}
		t.HasBalance, t.Private = hb == 1, pr == 1
		out = append(out, t)
	}
	return out, rows.Err()
}

func typeCodes(db DB) []string {
	ts, _ := loadTypes(db)
	out := make([]string, len(ts))
	for i, t := range ts {
		out[i] = t.Code
	}
	return out
}

func typeHasBalance(db DB, code string) bool {
	return count(db, `SELECT COUNT(*) FROM leave_types WHERE code=? AND has_balance=1`, code) == 1
}

// leaveEmployee is what the leave rules need to know about a person.
type leaveEmployee struct {
	ID, DepartmentID, ManagerID int64
	Name, Status, Country       string
	BirthDate, HireDate         string
	WorkDays, TerminationDate   string
}

func loadLeaveEmployee(db DB, id int64) (*leaveEmployee, error) {
	var e leaveEmployee
	var manager sql.NullInt64
	err := db.QueryRow(`SELECT id,first_name||' '||last_name,status,country,birth_date,hire_date,work_days,termination_date,department_id,manager_id FROM employees WHERE id=?`, id).
		Scan(&e.ID, &e.Name, &e.Status, &e.Country, &e.BirthDate, &e.HireDate, &e.WorkDays, &e.TerminationDate, &e.DepartmentID, &manager)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The employee")
	}
	e.ManagerID = manager.Int64
	return &e, err
}
