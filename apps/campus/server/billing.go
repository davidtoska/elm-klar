package main

// The billing run (S31): one draft tuition invoice for every active student who has none for the term.
// The preview and the run read the same list, and the unique index on (student, term) makes a second run
// create nothing.

import (
	"database/sql"
	"fmt"
	"sort"
)

const siblingDiscountPercent = 10

type billingIn struct {
	TermID     int64   `json:"termId"`
	YearLevels []int64 `json:"yearLevels"`
}

type billingRow struct {
	StudentID  int64  `json:"studentId"`
	Student    string `json:"student"`
	YearLevel  int64  `json:"yearLevel"`
	GuardianID int64  `json:"guardianId"`
	Guardian   string `json:"guardian"`
	Currency   string `json:"currency"`
	Tuition    int64  `json:"tuitionMinor"`
	Activity   int64  `json:"activityMinor"`
	Discount   int64  `json:"discountMinor"`
	Total      int64  `json:"totalMinor"`
	born       string
	lines      []invoiceLineIn
}

type billingPlan struct {
	term    string
	rows    []*billingRow
	already int // active students with a tuition invoice for the term
	noPayer int // active students without a billing guardian
}

// percentOf is a share of an amount in whole minor units, rounded half away from zero.
func percentOf(amount, percent int64) int64 {
	if amount < 0 {
		return -percentOf(-amount, percent)
	}
	return (amount*percent + 50) / 100
}

type feePrice struct {
	id     int64
	name   string
	amount int64
}

func (c *Ctx) billingPrices() (map[string]feePrice, error) {
	rows, err := c.DB.Query(`SELECT id,name,kind,COALESCE(year_level,0),currency,amount_minor FROM fee_items WHERE active=1 AND kind IN ('tuition','activity') ORDER BY id DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	prices := map[string]feePrice{}
	for rows.Next() {
		var p feePrice
		var kind, currency string
		var level int64
		if err = rows.Scan(&p.id, &p.name, &kind, &level, &currency, &p.amount); err != nil {
			return nil, err
		}
		prices[fmt.Sprintf("%s/%d/%s", kind, level, currency)] = p
	}
	return prices, rows.Err()
}

func (c *Ctx) billingPlan(in billingIn) (*billingPlan, error) {
	v, plan := c.Fields(), &billingPlan{}
	var status string
	err := c.DB.QueryRow(`SELECT name,status FROM terms WHERE id=?`, in.TermID).Scan(&plan.term, &status)
	if err == sql.ErrNoRows {
		v.Add("termId", "Choose a term.", "Velg en termin.")
	} else if err != nil {
		return nil, err
	} else if status == "closed" {
		v.Add("termId", "This term is closed.", "Terminen er avsluttet.")
	}
	levels := map[int64]bool{}
	for _, level := range in.YearLevels {
		levels[level] = true
		if level < 1 || level > 13 {
			v.Add("yearLevels", "Choose year levels of the school.", "Velg trinn ved skolen.")
		}
	}
	if len(levels) == 0 {
		v.Add("yearLevels", "Choose at least one year level.", "Velg minst ett trinn.")
	}
	if err = v.Err(); err != nil {
		return nil, err
	}
	prices, err := c.billingPrices()
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT s.id,s.first_name||' '||s.last_name,s.year_level,s.date_of_birth,s.billing_currency,COALESCE(g.id,0),COALESCE(g.first_name||' '||g.last_name,''),
		EXISTS(SELECT 1 FROM invoices i WHERE i.student_id=s.id AND i.term_id=? AND i.kind='tuition' AND i.status<>'void')
		FROM students s LEFT JOIN student_guardians sg ON sg.student_id=s.id AND sg.is_billing=1 LEFT JOIN guardians g ON g.id=sg.guardian_id
		WHERE s.status='active' ORDER BY s.sort_name,s.id`, in.TermID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	families := map[int64][]*billingRow{}
	for rows.Next() {
		var r billingRow
		var billed bool
		if err = rows.Scan(&r.StudentID, &r.Student, &r.YearLevel, &r.born, &r.Currency, &r.GuardianID, &r.Guardian, &billed); err != nil {
			return nil, err
		}
		switch {
		case !levels[r.YearLevel]:
			continue
		case billed:
			plan.already++
			continue
		case r.GuardianID == 0:
			plan.noPayer++
			continue
		}
		plan.rows = append(plan.rows, &r)
		families[r.GuardianID] = append(families[r.GuardianID], &r)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	for _, children := range families { // the eldest pays full
		sort.Slice(children, func(i, j int) bool {
			a, b := children[i], children[j]
			return a.born < b.born || a.born == b.born && a.StudentID < b.StudentID
		})
		for i, r := range children {
			tuition, ok := prices[fmt.Sprintf("tuition/%d/%s", r.YearLevel, r.Currency)]
			activity, also := prices["activity/0/"+r.Currency]
			if !ok || !also {
				return nil, c.Fail(422, "noPrice", fmt.Sprintf("The price list has no tuition or activity fee in %s for year %d.", r.Currency, r.YearLevel),
					fmt.Sprintf("Prislisten mangler skolepenger eller aktivitetsavgift i %s for %d. trinn.", r.Currency, r.YearLevel))
			}
			r.Tuition, r.Activity = tuition.amount, activity.amount
			r.lines = []invoiceLineIn{{&tuition.id, tuition.name + ", " + plan.term, 1, tuition.amount}, {&activity.id, activity.name + ", " + plan.term, 1, activity.amount}}
			if i > 0 {
				r.Discount = -percentOf(tuition.amount, siblingDiscountPercent)
				r.lines = append(r.lines, invoiceLineIn{nil, fmt.Sprintf("Sibling discount %d %%", siblingDiscountPercent), 1, r.Discount})
			}
			r.Total = r.Tuition + r.Activity + r.Discount
		}
	}
	return plan, nil
}

func (s *Server) billingPreview(c *Ctx) (any, error) {
	var in billingIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	plan, err := c.billingPlan(in)
	if err != nil {
		return nil, err
	}
	totals, siblings, rows := map[string][2]int64{}, 0, plan.rows
	for _, r := range rows {
		t := totals[r.Currency]
		totals[r.Currency] = [2]int64{t[0] + 1, t[1] + r.Total}
		if r.Discount != 0 {
			siblings++
		}
	}
	list := []map[string]any{}
	for _, currency := range feeCurrencies {
		if t, ok := totals[currency]; ok {
			list = append(list, map[string]any{"currency": currency, "invoices": t[0], "totalMinor": t[1]})
		}
	}
	if rows == nil {
		rows = []*billingRow{}
	}
	return map[string]any{"term": plan.term, "toInvoice": len(rows), "alreadyInvoiced": plan.already, "withoutPayer": plan.noPayer,
		"siblingDiscounts": siblings, "totals": list, "rows": rows}, nil
}

func (s *Server) billingRun(c *Ctx) (any, error) {
	var in billingIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	plan, err := c.billingPlan(in)
	if err != nil {
		return nil, err
	}
	for _, r := range plan.rows {
		res, err := c.DB.Exec(`INSERT INTO invoices(student_id,guardian_id,term_id,kind,currency,total_minor) VALUES(?,?,?,'tuition',?,?)`, r.StudentID, r.GuardianID, in.TermID, r.Currency, r.Total)
		if err != nil {
			return nil, err
		}
		id, err := res.LastInsertId()
		if err != nil {
			return nil, err
		}
		if err = c.writeLines(id, r.lines); err != nil {
			return nil, err
		}
		if err = c.Audit("invoice.create", "invoice", id, fmt.Sprintf("Draft from the billing run of %s: %s %s", plan.term, minor(r.Total), r.Currency), nil); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("billing.run", "term", in.TermID, fmt.Sprintf("Billing run of %s: %d created, %d already invoiced", plan.term, len(plan.rows), plan.already), nil); err != nil {
		return nil, err
	}
	return map[string]any{"created": len(plan.rows), "alreadyInvoiced": plan.already}, nil
}
