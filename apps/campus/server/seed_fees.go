package main

import (
	"fmt"
)

// fees seeds the price list and three terms of tuition (S30, F12). It runs last, so the random numbers
// of the other rows are what they were. The amounts of payments, drafts and reversals are spread by
// position: most are paid, some partly, some overdue. Named: Emma Haugen's invoice of this term is open,
// Yusuf Farah is billed in EUR, one student has a full scholarship (an invoice of 0.00, paid at once),
// one invoice was due yesterday and three are drafts.
func (sd *seeder) fees() {
	if sd.err != nil {
		return
	}
	var bursar int64
	_ = sd.tx.QueryRow(`SELECT id FROM users WHERE role='bursar'`).Scan(&bursar)
	sd.exec(`UPDATE students SET billing_currency='EUR' WHERE id IN (SELECT sg.student_id FROM student_guardians sg WHERE sg.is_billing=1 AND (sg.guardian_id%25=7
		OR sg.guardian_id=(SELECT guardian_id FROM users WHERE name='Omar Farah'))) AND id NOT IN (SELECT id FROM students WHERE last_name='Haugen')`)
	tuition, activity := map[string]int64{}, map[string]int64{}
	price := map[string]int64{}
	add := func(code, name, kind string, level any, nok, eur int64, per string) {
		for _, p := range []struct {
			currency string
			amount   int64
		}{{"NOK", nok}, {"EUR", eur}} {
			id := sd.exec(`INSERT INTO fee_items(code,name,kind,year_level,amount_minor,currency,per) VALUES(?,?,?,?,?,?,?)`, code, name, kind, level, p.amount, p.currency, per)
			price[code+p.currency] = p.amount
			if kind == "tuition" {
				tuition[code+p.currency] = id
			} else if kind == "activity" {
				activity[p.currency] = id
			}
		}
	}
	for level := int64(8); level <= 13; level++ {
		add(fmt.Sprintf("TUI%d", level), fmt.Sprintf("Tuition Year %d", level), "tuition", level, 4_500_000+(level-8)*250_000, 390_000+(level-8)*21_500, "term")
	}
	add("ACT", "Activity fee", "activity", nil, 180_000, 15_500, "term")
	add("DEP", "Admission deposit", "deposit", nil, 1_000_000, 87_000, "once")
	add("MAT", "Laptop and materials", "materials", nil, 350_000, 30_500, "year")

	billed := []termSpec{} // the latest three terms that have started
	for i := len(sd.terms) - 1; i >= 0 && len(billed) < 3; i-- {
		if !sd.terms[i].start.After(sd.today) {
			billed = append(billed, sd.terms[i])
		}
	}
	type pupil struct {
		id, payer int64
		level     int
		currency  string
		first     string
		last      string
	}
	pupils := []pupil{}
	rows, err := sd.tx.Query(`SELECT s.id,sg.guardian_id,s.year_level,s.billing_currency,s.first_name,s.last_name FROM students s
		JOIN student_guardians sg ON sg.student_id=s.id AND sg.is_billing=1 WHERE s.status='active' ORDER BY s.id`)
	if err != nil {
		sd.err = err
		return
	}
	for rows.Next() {
		var p pupil
		if err = rows.Scan(&p.id, &p.payer, &p.level, &p.currency, &p.first, &p.last); err != nil {
			sd.err = err
			break
		}
		pupils = append(pupils, p)
	}
	rows.Close()
	numbers := map[string]int{}
	for t := len(billed) - 1; t >= 0; t-- { // oldest first, so the numbers follow the days
		term := billed[t]
		issued := term.start.AddDate(0, 0, 4)
		for i, p := range pupils {
			if sd.err != nil {
				return
			}
			code := fmt.Sprintf("TUI%d", p.level)
			unit, fee := price[code+p.currency], price["ACT"+p.currency]
			total, scholarship := unit+fee, t == 0 && i == 5
			if scholarship {
				total = 0
			}
			emma := p.first == "Emma" && p.last == "Haugen"
			draft := t == 0 && i >= len(pupils)-3 && !emma
			day0 := issued
			if t == 0 && (emma || i%19 == 11) {
				day0 = sd.today.AddDate(0, 0, -20) // open, not yet due
			} else if t == 0 && i == 7 {
				day0 = sd.today.AddDate(0, 0, -31) // due yesterday
			}
			due := day0.AddDate(0, 0, invoiceDays)
			paid := total
			switch {
			case draft, t == 0 && (emma || i%19 == 11 || i == 7), i%20 == 12:
				paid = 0
			case i%14 == 9:
				paid = total / 2
			}
			var number, kid, issuedOn, dueOn any
			status := "draft"
			if !draft {
				year := day(day0)[:4]
				numbers[year]++
				n := fmt.Sprintf("INV-%s-%05d", year, numbers[year])
				number, kid, issuedOn, dueOn = n, kidOf(n), day(day0), day(due)
				status = invoiceStatus(total, 0, paid)
			}
			id := sd.exec(`INSERT INTO invoices(number,kid,student_id,guardian_id,term_id,kind,status,issued_on,due_on,currency,total_minor,paid_minor) VALUES(?,?,?,?,?,'tuition',?,?,?,?,?,?)`,
				number, kid, p.id, p.payer, term.id, status, issuedOn, dueOn, p.currency, total, paid)
			line := `INSERT INTO invoice_lines(invoice_id,position,fee_item_id,description,quantity,unit_minor,amount_minor) VALUES(?,?,?,?,1,?,?)`
			sd.exec(line, id, 1, tuition[code+p.currency], fmt.Sprintf("Tuition Year %d, %s", p.level, term.name), unit, unit)
			sd.exec(line, id, 2, activity[p.currency], "Activity fee, "+term.name, fee, fee)
			if scholarship {
				sd.exec(line, id, 3, nil, "Full scholarship", -unit-fee, -unit-fee)
			}
			if paid > 0 {
				received := day0.AddDate(0, 0, 6+i%24)
				if received.After(sd.today) {
					received = sd.today.AddDate(0, 0, -1)
				}
				sd.exec(`INSERT INTO payments(invoice_id,received_on,amount_minor,currency,method,reference,recorded_by) VALUES(?,?,?,?,?,?,?)`,
					id, day(received), paid, p.currency, []string{"bank", "bank", "bank", "card"}[i%4], fmt.Sprintf("REF %d", 40000+int(id)), bursar)
			}
		}
	}
	for year, n := range numbers {
		sd.exec(`INSERT INTO counters(name,value) VALUES(?,?)`, "invoice-"+year, n)
	}
}
