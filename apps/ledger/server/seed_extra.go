package main

import (
	"fmt"
)

// allocationNumber is the journal number the README names: JE-000240, a payroll allocation of
// 240 lines (S17). The seed posts it when the journal counter says the next number is 240, from
// whichever stage of the seed that happens in (tick below), so the numbering has no gap.
const allocationNumber = 240

// tick posts the payroll allocation as JE-000240 when the next journal entry would get that
// number. ahead is how many entries the next step posts; a step of two at 238 is preceded by one
// small accrual so the allocation still gets its number.
func (e *seedEnv) tick(date string, ahead int) error {
	if e.allocated {
		return nil
	}
	var cur int
	if err := e.db.QueryRow(`SELECT COALESCE((SELECT value FROM counters WHERE name='journal'),0)`).Scan(&cur); err != nil {
		return err
	}
	switch {
	case cur == allocationNumber-1:
	case cur == allocationNumber-2 && ahead > 1:
		if _, _, err := postEntry(e.db, entryHeader{At: e.at, Date: date, PeriodID: e.periodIDs[date[:7]], Memo: "Accrued bank interest", Currency: "NOK", RatePpm: ppm,
			Source: "manual", UserID: e.actors[0]}, baseLines([]lineInput{{AccountID: e.ids["1920"], Debit: 1_00}, {AccountID: e.ids["8050"], Credit: 1_00}}, ppm)); err != nil {
			return err
		}
	default:
		return nil
	}
	e.allocated = true
	return e.postAllocation(date)
}

// postAllocation moves 120 employees' pay between two payroll accounts: 120 debit lines and 120
// credit lines, so the entry has 240 lines and changes no total of the payroll class.
func (e *seedEnv) postAllocation(date string) error {
	var lines []lineInput
	for i := 0; i < 120; i++ {
		amount := int64(8_000_00 + (i*7919%50)*100_00)
		memo := fmt.Sprintf("Allocation, employee %03d, %s", i+1, departments[i%len(departments)])
		lines = append(lines, lineInput{AccountID: e.ids["5020"], Debit: amount, Memo: memo}, lineInput{AccountID: e.ids["5010"], Credit: amount, Memo: memo})
	}
	_, number, err := postEntry(e.db, entryHeader{At: e.at, Date: date, PeriodID: e.periodIDs[date[:7]], Memo: "Payroll allocation by department", Currency: "NOK", RatePpm: ppm,
		Source: "manual", UserID: e.actors[0]}, baseLines(lines, ppm))
	if err != nil {
		return err
	}
	if number != fmt.Sprintf("JE-%06d", allocationNumber) {
		return fmt.Errorf("seed: the payroll allocation got %s, want JE-%06d", number, allocationNumber)
	}
	return nil
}

var departments = []string{"Sales", "Warehouse", "Procurement", "Finance", "Logistics", "Service"}

// seedEdgeInvoices adds the two invoices of the README's edge list: a complimentary one of zero
// (a 100 % discount) and one that fell due yesterday. The first is new; the second moves the due
// date of an open invoice, so no revenue is added to the months the ratios test reads.
func (e *seedEnv) seedEdgeInvoices(customers []seedCustomer, dueYesterday *Invoice) error {
	yesterday := e.day(e.today.AddDate(0, 0, -1))
	if dueYesterday.IssueDate >= yesterday {
		return fmt.Errorf("seed: the invoice due yesterday was issued %s", dueYesterday.IssueDate)
	}
	if _, err := e.db.Exec(`UPDATE invoices SET due_date=? WHERE id=?`, yesterday, dueYesterday.ID); err != nil {
		return err
	}
	var c seedCustomer
	for _, k := range customers[8:] {
		if k.country == "NO" {
			c = k
			break
		}
	}
	date := e.weekday(e.today.AddDate(0, 0, -3))
	if err := e.tick(e.day(date), 1); err != nil {
		return err
	}
	lines, net, vat := priceLines([]resolvedLine{{Description: "Introductory workshop (complimentary)", Quantity: 1, UnitPrice: 18_000_00, VatBp: 2500, VatCode: vatCodeForBp(2500), DiscountBp: 10000}})
	rate, _, _, err := rateOnOrBefore(e.db, c.currency, e.day(date))
	if err != nil {
		return err
	}
	res, err := e.db.Exec(`INSERT INTO invoices(kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,created_by,created_at,updated_at)
VALUES('invoice',?,?,?,?,?,'draft',?,?,?,?,?,?)`, c.id, e.day(date), e.day(date.AddDate(0, 0, c.days)), c.currency, rate, net, vat, net+vat, e.anna, e.at, e.at)
	if err != nil {
		return err
	}
	id, _ := res.LastInsertId()
	if err := saveLines(e.db, id, lines); err != nil {
		return err
	}
	inv, err := loadInvoice(e.db, id, "")
	if err != nil {
		return err
	}
	number, err := issueCore(e.db, e.anna, e.at, inv, e.periodIDs[e.day(date)[:7]])
	if err != nil {
		return err
	}
	// Nothing is owed on it, so it is paid on the day it is issued.
	if _, err := e.db.Exec(`UPDATE invoices SET status='paid' WHERE id=?`, id); err != nil {
		return err
	}
	return writeAudit(e.db, &User{ID: e.anna, Name: demoUsers[0].Name}, e.today, "invoice.issue", "invoice", id, number)
}
