package main

import (
	"fmt"
	"time"
)

var domesticSuppliers = []string{"Marinegrossisten AS", "Nordhavn Rederiutstyr", "Bergen Taustaal AS", "Kystmaling Norge", "Hydraulikk-Service AS", "Skipsteknikk Vest", "Oslo Verktoy AS", "Fjordlager AS", "Sjomat Emballasje AS", "Trondheim Metall AS"}
var foreignSuppliers = []string{"Hamburg Schiffsbedarf GmbH", "Rotterdam Marine BV", "Gdansk Anchor Sp. z o.o.", "Aberdeen Offshore Ltd", "Goteborg Marin AB"}

// opex is the monthly other operating cost as per mille of the month's revenue.
var opex = []struct {
	account, vat, who string
	permille          int64
}{
	{"6300", "", "Eiendom Sentrum AS (rent)", 30},
	{"6340", "1", "Statkraft Energi AS", 15},
	{"6540", "1", "Microsoft 365", 15},
	{"6900", "1", "Telenor Norge AS", 10},
	{"6700", "1", "Revisjon Nord AS", 15},
	{"7320", "1", "Annonsebyraaet AS", 15},
	{"7140", "1", "SAS Travel", 5},
}

// grossOf is the gross of a net amount at 25 % (net rounded up to a multiple of 4 so the split is exact).
func grossOf(net int64) (int64, int64) {
	net = (net + 3) / 4 * 4
	return net, net + net/4
}

// monthRevenue is the invoiced net in NOK by month (2026-11).
func (e *seedEnv) monthRevenue() (map[string]int64, error) {
	rows, err := e.db.Query(`SELECT substr(issue_date,1,7),SUM((net*rate_ppm+500000)/1000000) FROM invoices WHERE kind='invoice' AND status<>'draft' GROUP BY 1`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]int64{}
	for rows.Next() {
		var label string
		var sum int64
		if err := rows.Scan(&label, &sum); err != nil {
			return nil, err
		}
		out[label] = sum
	}
	return out, rows.Err()
}

// seedCosts opens the bank with the opening balance and posts purchases, rent, salaries and
// fees as bank lines matched with kind entry, month by month from the revenue of that month:
// goods 62-68 %, payroll about 17 %, other operating cost about 10.5 % (plan 3.5).
func (e *seedEnv) seedCosts(first time.Time) error {
	opening := int64(6_000_000_00)
	if e.size.scale == 1 {
		opening = 30_000_000_00
	}
	user := e.actors[0]
	if err := e.bankEntry(e.day(first), opening, "Opening balance: share capital paid in", "", "2050", "", user); err != nil {
		return err
	}
	stock := int64(800_000_00)
	if _, _, err := postEntry(e.db, entryHeader{At: e.at, Date: e.day(first), PeriodID: e.periodIDs[e.day(first)[:7]], Memo: "Opening balance: stock", Currency: "NOK", RatePpm: ppm,
		Source: "opening", UserID: user}, baseLines([]lineInput{{AccountID: e.ids["1460"], Debit: stock}, {AccountID: e.ids["2080"], Credit: stock}}, ppm)); err != nil {
		return err
	}
	perMonth := 4
	if e.size.scale == 1 {
		perMonth = 600
	}
	revenue, err := e.monthRevenue()
	if err != nil {
		return err
	}
	var prevTax int64
	var prevTaxParts []matchPart
	for m := 0; m < 24; m++ {
		start := first.AddDate(0, m, 0)
		label := start.Format("2006-01")
		if start.After(e.today) {
			break
		}
		rev := revenue[label]
		date := func(d int) time.Time {
			t := e.weekday(time.Date(start.Year(), start.Month(), d, 0, 0, 0, 0, time.UTC))
			return t
		}
		// The tax of last month's payroll, on the 10th.
		if prevTax > 0 && !date(10).After(e.today) {
			if err := e.bankParts(e.day(date(10)), "Skattetrekk and employer's tax", "Skatteetaten", prevTaxParts, user); err != nil {
				return err
			}
			prevTax, prevTaxParts = 0, nil
		}
		// Goods: purchases from suppliers, domestic with code 1 and foreign with code 81.
		goods := rev * (62 + int64(e.rng.Intn(5))) / 100
		for k := 0; k < perMonth; k++ {
			d := e.weekday(start.AddDate(0, 0, e.rng.Intn(27)))
			if d.After(e.today) {
				continue
			}
			share := goods / int64(perMonth)
			net := share * int64(70+e.rng.Intn(61)) / 100
			if net < 400 {
				continue
			}
			account, who := "4300", domesticSuppliers[e.rng.Intn(len(domesticSuppliers))]
			if e.rng.Intn(5) == 0 {
				account = "4500"
			}
			code := "1"
			if e.rng.Intn(100) < 38 {
				who, code = foreignSuppliers[e.rng.Intn(len(foreignSuppliers))], "81"
			}
			n, gross := grossOf(net)
			if code == "1" && k%2 == 0 {
				if err := e.billPurchase(d, n, account, who, e.actors[k%2]); err != nil {
					return err
				}
				continue
			}
			amount, vc := -gross, code
			if code == "81" {
				// Reverse charge: the bank pays the net, the code posts and cancels the VAT.
				amount = -n
			}
			if err := e.bankEntry(e.day(d), amount, who+" invoice", who, account, vc, e.actors[k%2]); err != nil {
				return err
			}
		}
		for _, o := range opex {
			net := rev * o.permille / 1000
			if net < 400 {
				continue
			}
			d := date(2 + e.rng.Intn(20))
			if o.account == "6300" {
				d = date(1)
			}
			if d.After(e.today) {
				continue
			}
			amount := -net
			if o.vat != "" {
				_, gross := grossOf(net)
				amount = -gross
			}
			if err := e.bankEntry(e.day(d), amount, o.who, o.who, o.account, o.vat, user); err != nil {
				return err
			}
		}
		// Salaries on the 25th: the net pay leaves the bank; the withheld tax and the employer's
		// tax are booked as payable and paid on the 10th of next month.
		salary := rev * 149 / 1000
		withheld, aga := salary*30/100, salary*141/1000
		if d := date(25); !d.After(e.today) && salary > 0 {
			if err := e.bankEntry(e.day(d), -(salary - withheld), "Salaries "+label, "Payroll", "5010", "", user); err != nil {
				return err
			}
			if err := e.tick(e.day(d), 1); err != nil {
				return err
			}
			if _, _, err := postEntry(e.db, entryHeader{At: e.at, Date: e.day(d), PeriodID: e.periodIDs[label], Memo: "Payroll tax " + label, Currency: "NOK", RatePpm: ppm,
				Source: "manual", UserID: user}, baseLines([]lineInput{
				{AccountID: e.ids["5010"], Debit: withheld}, {AccountID: e.ids["5400"], Debit: aga},
				{AccountID: e.ids["2620"], Credit: withheld}, {AccountID: e.ids["2610"], Credit: aga}}, ppm)); err != nil {
				return err
			}
			prevTax = withheld + aga
			prevTaxParts = []matchPart{{AccountCode: "2620", Amount: -withheld, Memo: "Skattetrekk " + label}, {AccountCode: "2610", Amount: -aga, Memo: "Arbeidsgiveravgift " + label}}
		}
		// Bank fees (not in last month: its one open line is the demo's bank charges) and, each
		// quarter, a transfer to the savings account.
		if label != monthStart(e.today).AddDate(0, -1, 0).Format("2006-01") && label != monthStart(e.today).Format("2006-01") {
			if err := e.bankEntry(e.day(date(28)), -int64(12000+e.rng.Intn(9000)), "Bank charges "+label, "", "8150", "", user); err != nil {
				return err
			}
		}
		if m%3 == 2 {
			if d := date(15); !d.After(e.today) {
				amt := int64(200_000_00)
				if e.size.scale == 1 {
					amt = 2_000_000_00
				}
				if err := e.transfer(e.day(d), amt, user); err != nil {
					return err
				}
			}
		}
	}
	// A memo that starts with "=" (the CSV guard) and one split purchase on supplier credit.
	d := e.day(e.weekday(e.today.AddDate(0, 0, -20)))
	if _, _, err := postEntry(e.db, entryHeader{At: e.at, Date: d, PeriodID: e.periodIDs[d[:7]], Memo: "=SUM(A1:A9) correction", Currency: "NOK", RatePpm: ppm,
		Source: "manual", UserID: user}, baseLines([]lineInput{{AccountID: e.ids["6800"], Debit: 100_00}, {AccountID: e.ids["6900"], Credit: 100_00}}, ppm)); err != nil {
		return err
	}
	_ = fmt.Sprint
	return nil
}
