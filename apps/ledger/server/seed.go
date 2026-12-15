package main

import (
	"fmt"
	"math/rand"
	"sort"
	"strings"
	"time"
)

// demoUser is a seeded sign-in. The passwords are demo values documented in the README.
type demoUser struct {
	Email, Name, Role, Password string
	Inactive                    bool
}

var demoUsers = []demoUser{
	{"anna.accountant@ledger.example", "Anna Berg", "accountant", "ledger-accountant-1", false},
	{"ola.accountant@ledger.example", "Ola Nilsen", "accountant", "ledger-accountant-2", false},
	{"kari.controller@ledger.example", "Kari Hansen", "controller", "ledger-controller-1", false},
	{"jonas.controller@ledger.example", "Jonas Lie", "controller", "ledger-controller-2", false},
	{"ingrid.admin@ledger.example", "Ingrid Solheim", "admin", "ledger-admin-1", false},
	{"henrik.admin@ledger.example", "Henrik Aas", "admin", "ledger-admin-2", false},
	{"sara.sales@ledger.example", "Sara Dahl", "sales", "ledger-sales-1", false},
	{"vera.auditor@ledger.example", "Vera Lund", "auditor", "ledger-auditor-1", false},
	{"rolf.former@ledger.example", "Rolf Moen", "accountant", "ledger-accountant-3", true},
}

type seedAccount struct {
	code, name, kind, parent string
	header                   bool
}

var seedAccounts = []seedAccount{
	{"1000", "Assets", "asset", "", true},
	{"1100", "Fixed assets", "asset", "1000", true},
	{"1110", "Equipment", "asset", "1100", false},
	{"1120", "Vehicles", "asset", "1100", false},
	{"1400", "Current assets", "asset", "1000", true},
	{"1500", "Accounts receivable", "asset", "1400", false},
	{"1570", "Prepaid expenses", "asset", "1400", false},
	{"1900", "Cash and bank", "asset", "1400", true},
	{"1920", "Operating bank account", "asset", "1900", false},
	{"1930", "Savings account", "asset", "1900", false},
	{"2000", "Equity", "equity", "", true},
	{"2050", "Share capital", "equity", "2000", false},
	{"2080", "Retained earnings", "equity", "2000", false},
	{"2300", "Liabilities", "liability", "", true},
	{"2400", "Accounts payable", "liability", "2300", false},
	{"2600", "Payroll liabilities", "liability", "2300", true},
	{"2610", "Employer's tax payable", "liability", "2600", false},
	{"2620", "Withheld tax payable", "liability", "2600", false},
	{"2700", "Output VAT", "liability", "2300", false},
	{"2710", "Input VAT", "liability", "2300", false},
	{"3000", "Operating revenue", "revenue", "", true},
	{"3100", "Sales of services", "revenue", "3000", false},
	{"3200", "Sales of goods", "revenue", "3000", false},
	{"3900", "Other revenue", "revenue", "3000", false},
	{"4000", "Cost of goods sold", "expense", "", true},
	{"4300", "Purchase of goods", "expense", "4000", false},
	{"4500", "Subcontractors", "expense", "4000", false},
	{"5000", "Payroll expenses", "expense", "", true},
	{"5010", "Salaries", "expense", "5000", false},
	{"5400", "Employer's tax", "expense", "5000", false},
	{"5900", "Other staff costs", "expense", "5000", false},
	{"6000", "Operating expenses", "expense", "", true},
	{"6300", "Rent", "expense", "6000", false},
	{"6340", "Electricity", "expense", "6000", false},
	{"6540", "Software subscriptions", "expense", "6000", false},
	{"6700", "Accounting and audit", "expense", "6000", false},
	{"6800", "Office supplies", "expense", "6000", false},
	{"6900", "Telephone and internet", "expense", "6000", false},
	{"7140", "Travel", "expense", "6000", false},
	{"7320", "Advertising", "expense", "6000", false},
	{"8000", "Financial items", "expense", "", true},
	{"8060", "Currency gain and loss", "expense", "8000", false},
	{"8150", "Interest expense", "expense", "8000", false},
}

var firstWords = []string{"Nordic", "Fjord", "Arctic", "Bergen", "Oslo", "Aurora", "Viking", "Polar", "Coastal", "Summit", "Birch", "Harbor", "Granite", "Cedar", "Alpine", "Lofoten", "Trondheim", "Baltic", "Skagen", "Vestland"}
var secondWords = []string{"Consulting", "Software", "Logistics", "Fisheries", "Energy", "Design", "Construction", "Foods", "Marine", "Analytics", "Capital", "Media", "Transport", "Labs", "Systems", "Retail", "Health", "Education", "Materials", "Studio"}
var companySuffix = []string{"AS", "AS", "AS", "ASA", "Group"}
var countryCurrency = []struct{ country, currency string }{
	{"NO", "NOK"}, {"NO", "NOK"}, {"NO", "NOK"}, {"NO", "NOK"}, {"NO", "NOK"}, {"NO", "NOK"}, {"NO", "NOK"},
	{"SE", "SEK"}, {"DK", "DKK"}, {"DE", "EUR"}, {"GB", "GBP"}, {"US", "USD"}, {"FI", "EUR"},
}
var baseRates = map[string]int64{"NOK": ppm, "EUR": 11_650_000, "USD": 10_800_000, "SEK": 1_010_000, "GBP": 13_600_000, "DKK": 1_560_000}
var lineTexts = []string{"Consulting hours", "Software license", "Support agreement", "Implementation workshop", "Hardware delivery", "Training day", "Hosting (monthly)", "Design services", "Data migration", "Security review"}
var vendors = []string{"Telenor", "Kontorbutikken", "Statkraft", "SAS Travel", "Google Workspace", "Microsoft 365", "Revisjon Nord", "Eiendom Sentrum", "Elkjop Business", "Posten", "Adobe", "Atlassian", "AWS", "Bankgiro fees"}

func rateOn(currency string, day time.Time, rng *rand.Rand) int64 {
	base := baseRates[currency]
	if currency == "NOK" {
		return ppm
	}
	// A slow wave plus a little noise keeps rates plausible and deterministic.
	wave := float64((day.YearDay()%90)-45) / 45.0 * 0.03
	return base + int64(float64(base)*wave) + int64(rng.Intn(20001)-10000)
}

type seedEntry struct {
	date, memo, currency string
	lines                []lineInput
}

// seedSize is the volume of a seed (COMMON 1.4). scale divides the full volumes; empty
// stops after users, accounts and periods, so no document exists.
type seedSize struct {
	name  string
	scale int
	empty bool
}

var (
	emptySeed = seedSize{name: "empty", scale: 25, empty: true}
	smallSeed = seedSize{name: "small", scale: 25}
	fullSeed  = seedSize{name: "full", scale: 1}
)

func parseSeedSize(s string) (seedSize, error) {
	for _, z := range []seedSize{emptySeed, smallSeed, fullSeed} {
		if z.name == s {
			return z, nil
		}
	}
	return seedSize{}, fmt.Errorf("--seed-size must be empty, small or full, not %q", s)
}

// seedDemo fills an empty database with a deterministic company of the given size
// (full is well over 10 000 journal lines).
func seedDemo(store *Store, today time.Time, size seedSize) error {
	if size.scale < 1 {
		size.scale = 1
	}
	var n int
	if err := store.db.QueryRow(`SELECT COUNT(*) FROM users`).Scan(&n); err != nil {
		return err
	}
	if n > 0 {
		return nil
	}
	tx, err := store.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := seedAll(newStmtTx(tx), today, size); err != nil {
		return err
	}
	return tx.Commit()
}

func seedAll(db DB, today time.Time, size seedSize) error {
	scale := size.scale
	rng := rand.New(rand.NewSource(20260101))
	day := func(t time.Time) string { return t.Format("2006-01-02") }
	today = time.Date(today.Year(), today.Month(), today.Day(), 0, 0, 0, 0, time.UTC)

	// Users.
	for _, u := range demoUsers {
		_, err := db.Exec(`INSERT INTO users(email,name,role,password,active,created_at) VALUES(?,?,?,?,?,?)`, u.Email, u.Name, u.Role, hashPassword(u.Password), boolInt(!u.Inactive), now())
		if err != nil {
			return err
		}
	}
	var anna, ola int64
	_ = db.QueryRow(`SELECT id FROM users WHERE email=?`, demoUsers[0].Email).Scan(&anna)
	_ = db.QueryRow(`SELECT id FROM users WHERE email=?`, demoUsers[1].Email).Scan(&ola)
	actors := []int64{anna, ola}

	// Chart of accounts.
	ids := map[string]int64{}
	for _, a := range seedAccounts {
		var parent any
		if a.parent != "" {
			parent = ids[a.parent]
		}
		res, err := db.Exec(`INSERT INTO accounts(code,name,kind,parent_id,postable,created_at) VALUES(?,?,?,?,?,?)`, a.code, a.name, a.kind, parent, boolInt(!a.header), now())
		if err != nil {
			return err
		}
		ids[a.code], _ = res.LastInsertId()
	}

	// Periods: 24 months back to 3 months ahead.
	first := monthStart(today).AddDate(0, -23, 0)
	periodIDs := map[string]int64{}
	for m := 0; m < 27; m++ {
		start := first.AddDate(0, m, 0)
		end := start.AddDate(0, 1, -1)
		label := start.Format("2006-01")
		res, err := db.Exec(`INSERT INTO periods(label,start_date,end_date) VALUES(?,?,?)`, label, day(start), day(end))
		if err != nil {
			return err
		}
		periodIDs[label], _ = res.LastInsertId()
	}
	if size.empty {
		return nil
	}
	span := int(today.Sub(first).Hours() / 24)
	randomDay := func() time.Time { return first.AddDate(0, 0, rng.Intn(span+1)) }

	// Customers.
	type cust struct {
		id       int64
		name     string
		currency string
		country  string
		days     int
	}
	customers := []cust{}
	for i := 0; i < 150/scale+8; i++ {
		cc := countryCurrency[rng.Intn(len(countryCurrency))]
		name := fmt.Sprintf("%s %s %s", firstWords[rng.Intn(len(firstWords))], secondWords[rng.Intn(len(secondWords))], companySuffix[rng.Intn(len(companySuffix))])
		days := []int{14, 20, 30, 30, 45}[rng.Intn(5)]
		number, err := nextNumber(db, "customer", "C", 5)
		if err != nil {
			return err
		}
		vat := ""
		if cc.country == "NO" {
			vat = fmt.Sprintf("%09d", 900000000+rng.Intn(99999999))
		}
		email := fmt.Sprintf("accounts%d@example.com", i+1)
		res, err := db.Exec(`INSERT INTO customers(number,name,email,country,currency,vat_no,payment_days,created_at) VALUES(?,?,?,?,?,?,?,?)`,
			number, name, email, cc.country, cc.currency, vat, days, now())
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		customers = append(customers, cust{id, name, cc.currency, cc.country, days})
	}
	// Edge cases with stable numbers (README): a 120-character name, æøå, an apostrophe,
	// every optional field empty, and a name that starts with "=" (the CSV guard).
	edge := map[string]string{
		"C-00001": strings.Repeat("Nordvik Marine Supply and Offshore Services ", 3)[:119] + "A",
		"C-00002": "Bjørnsgård Sjømat & Fiskeri AS",
		"C-00003": "O'Brien Marine Ltd",
		"C-00004": "=SUM(A1:A9) Shipping AS",
	}
	for number, name := range edge {
		if _, err := db.Exec(`UPDATE customers SET name=? WHERE number=?`, name, number); err != nil {
			return err
		}
	}
	if _, err := db.Exec(`UPDATE customers SET email='',vat_no='' WHERE number='C-00004'`); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE customers SET language = CASE WHEN country='NO' THEN 'nb' ELSE 'en' END`); err != nil {
		return err
	}

	post := func(e seedEntry, source string, sourceID *int64, userID int64) (int64, error) {
		d := parseDay(e.date)
		rate := rateOn(e.currency, d, rng)
		id, _, err := postEntry(db, entryHeader{Date: e.date, PeriodID: periodIDs[e.date[:7]], Memo: e.memo, Currency: e.currency,
			RatePpm: rate, Source: source, SourceID: sourceID, UserID: userID}, baseLines(e.lines, rate))
		return id, err
	}

	// Manual entries, in date order.
	entries := []seedEntry{}
	round := func(n int64) int64 { return n / 100 * 100 }
	for i := 0; i < 4200/scale+20; i++ {
		d := randomDay()
		net := round(20000 + rng.Int63n(1_800_000))
		vat := net / 4
		exp := []string{"6300", "6340", "6540", "6700", "6800", "6900", "7140", "7320", "4300", "4500"}[rng.Intn(10)]
		vendor := vendors[rng.Intn(len(vendors))]
		switch rng.Intn(10) {
		case 0, 1, 2, 3, 4:
			entries = append(entries, seedEntry{day(d), vendor + " invoice", "NOK", []lineInput{
				{AccountID: ids[exp], Debit: net}, {AccountID: ids["2710"], Debit: vat}, {AccountID: ids["1920"], Credit: net + vat}}})
		case 5, 6:
			net2 := round(10000 + rng.Int63n(500_000))
			entries = append(entries, seedEntry{day(d), vendor + " split purchase", "NOK", []lineInput{
				{AccountID: ids[exp], Debit: net}, {AccountID: ids["6800"], Debit: net2}, {AccountID: ids["2710"], Debit: (net + net2) / 4}, {AccountID: ids["2400"], Credit: net + net2 + (net+net2)/4}}})
		case 7:
			cur := []string{"USD", "EUR", "GBP"}[rng.Intn(3)]
			amt := round(5000 + rng.Int63n(300_000))
			entries = append(entries, seedEntry{day(d), vendor + " (" + cur + ")", cur, []lineInput{
				{AccountID: ids["6540"], Debit: amt}, {AccountID: ids["1920"], Credit: amt}}})
		case 8:
			amt := round(100_000 + rng.Int63n(2_000_000))
			entries = append(entries, seedEntry{day(d), "Transfer to savings", "NOK", []lineInput{{AccountID: ids["1930"], Debit: amt}, {AccountID: ids["1920"], Credit: amt}}})
		default:
			amt := round(2000 + rng.Int63n(60_000))
			entries = append(entries, seedEntry{day(d), "Bank fees and interest", "NOK", []lineInput{{AccountID: ids["8150"], Debit: amt}, {AccountID: ids["1920"], Credit: amt}}})
		}
	}
	for m := 0; m < 24; m++ {
		d := first.AddDate(0, m, 24)
		if d.After(today) {
			break
		}
		gross := int64(95_000_00 + rng.Intn(5_000_00))
		tax := gross * 14 / 100
		withheld := gross * 30 / 100
		entries = append(entries, seedEntry{day(d), "Payroll " + d.Format("2006-01"), "NOK", []lineInput{
			{AccountID: ids["5010"], Debit: gross}, {AccountID: ids["5400"], Debit: tax},
			{AccountID: ids["1920"], Credit: gross - withheld}, {AccountID: ids["2620"], Credit: withheld}, {AccountID: ids["2610"], Credit: tax}}})
		rent := int64(32_500_00)
		entries = append(entries, seedEntry{day(first.AddDate(0, m, 1)), "Office rent " + d.Format("2006-01"), "NOK", []lineInput{
			{AccountID: ids["6300"], Debit: rent}, {AccountID: ids["2710"], Debit: rent / 4}, {AccountID: ids["1920"], Credit: rent + rent/4}}})
	}
	sort.SliceStable(entries, func(i, j int) bool { return entries[i].date < entries[j].date })
	for i, e := range entries {
		if e.date > day(today) {
			continue
		}
		if _, err := post(e, "manual", nil, actors[i%2]); err != nil {
			return err
		}
	}

	// Invoices.
	type spec struct {
		customer int
		date     time.Time
		lines    []invoiceLineInput
	}
	specs := make([]spec, 0, 2600/scale+10)
	for i := 0; i < 2600/scale+10; i++ {
		ci := rng.Intn(len(customers))
		c := customers[ci]
		var lines []invoiceLineInput
		for k := 0; k < 1+rng.Intn(4); k++ {
			bp := 2500
			switch {
			case c.country != "NO":
				bp = 0
			case rng.Intn(10) == 0:
				bp = []int{0, 1200, 1500}[rng.Intn(3)]
			}
			price := round(50_000 + rng.Int63n(2_500_000))
			if c.currency != "NOK" {
				price = round(price / 10)
			}
			lines = append(lines, invoiceLineInput{Description: lineTexts[rng.Intn(len(lineTexts))], Quantity: int64(1 + rng.Intn(40)), UnitPrice: price, VatBp: bp})
		}
		specs = append(specs, spec{ci, randomDay(), lines})
	}
	sort.SliceStable(specs, func(i, j int) bool { return specs[i].date.Before(specs[j].date) })

	ar, rev, vatAcc, bank := ids["1500"], ids["3100"], ids["2700"], ids["1920"]
	drafts := 0
	for i, sp := range specs {
		c := customers[sp.customer]
		actor := actors[i%2]
		rate := rateOn(c.currency, sp.date, rng)
		lines, net, vat := priced(sp.lines)
		due := sp.date.AddDate(0, 0, c.days)
		recent := sp.date.After(monthStart(today).AddDate(0, -1, -1))
		if recent && drafts < 8+4/scale && rng.Intn(25) == 0 {
			drafts++
			res, err := db.Exec(`INSERT INTO invoices(kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,created_by,created_at,updated_at)
VALUES('invoice',?,?,?,?,?,'draft',?,?,?,?,?,?)`, c.id, day(sp.date), day(due), c.currency, rate, net, vat, net+vat, actor, now(), now())
			if err != nil {
				return err
			}
			id, _ := res.LastInsertId()
			if err := saveLines(db, id, lines); err != nil {
				return err
			}
			if err := writeAudit(db, &User{ID: actor, Name: nameOf(actor, anna, ola)}, today, "invoice.draft", "invoice", id, "seed"); err != nil {
				return err
			}
			continue
		}
		number, err := nextNumber(db, "invoice", "INV", 6)
		if err != nil {
			return err
		}
		res, err := db.Exec(`INSERT INTO invoices(number,kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,created_by,created_at,updated_at)
VALUES(?,'invoice',?,?,?,?,?,'issued',?,?,?,?,?,?)`, number, c.id, day(sp.date), day(due), c.currency, rate, net, vat, net+vat, actor, now(), now())
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		if err := saveLines(db, id, lines); err != nil {
			return err
		}
		el := []lineInput{{AccountID: ar, Debit: net + vat}, {AccountID: rev, Credit: net}}
		if vat > 0 {
			el = append(el, lineInput{AccountID: vatAcc, Credit: vat})
		}
		entryID, _, err := postEntry(db, entryHeader{Date: day(sp.date), PeriodID: periodIDs[day(sp.date)[:7]], Memo: "Invoice " + number + " " + c.name,
			Currency: c.currency, RatePpm: rate, Source: "invoice", SourceID: &id, UserID: actor}, baseLines(el, rate))
		if err != nil {
			return err
		}
		if _, err := db.Exec(`UPDATE invoices SET entry_id=? WHERE id=?`, entryID, id); err != nil {
			return err
		}
		if err := writeAudit(db, &User{ID: actor, Name: nameOf(actor, anna, ola)}, today, "invoice.issue", "invoice", id, number); err != nil {
			return err
		}

		age := int(today.Sub(due).Hours() / 24)
		pPaid := 20
		if age > 60 {
			pPaid = 92
		} else if age > 0 {
			pPaid = 65
		}
		payDay := func(base time.Time, add int) time.Time {
			d := base.AddDate(0, 0, add)
			if d.After(today) {
				d = today
			}
			if d.Before(sp.date) {
				d = sp.date
			}
			return d
		}
		switch {
		case rng.Intn(100) < pPaid && rng.Intn(100) < 6:
			// Money arrived but nobody matched it yet: a bank line only.
			d := payDay(due, rng.Intn(20))
			if _, err := db.Exec(`INSERT INTO bank_transactions(txn_date,description,reference,amount,currency) VALUES(?,?,?,?,?)`,
				day(d), "Incoming payment "+c.name, number+" "+c.name, net+vat, c.currency); err != nil {
				return err
			}
		case rng.Intn(100) < pPaid:
			remaining := net + vat
			parts := 1
			if remaining > 200_000 && rng.Intn(5) == 0 {
				parts = 2
			}
			d := payDay(due, rng.Intn(28)-3)
			for p := 0; p < parts; p++ {
				amount := remaining
				if p < parts-1 {
					amount = round(remaining / 2)
				}
				if p > 0 {
					d = payDay(d, 5+rng.Intn(25))
				}
				if amount <= 0 {
					break
				}
				bres, err := db.Exec(`INSERT INTO bank_transactions(txn_date,description,reference,amount,currency) VALUES(?,?,?,?,?)`,
					day(d), "Incoming payment "+c.name, number+" "+c.name, amount, c.currency)
				if err != nil {
					return err
				}
				bid, _ := bres.LastInsertId()
				pres, err := db.Exec(`INSERT INTO payments(invoice_id,pay_date,amount,currency,bank_txn_id,created_by,created_at) VALUES(?,?,?,?,?,?,?)`,
					id, day(d), amount, c.currency, bid, actor, now())
				if err != nil {
					return err
				}
				pid, _ := pres.LastInsertId()
				pe, _, err := postEntry(db, entryHeader{Date: day(d), PeriodID: periodIDs[day(d)[:7]], Memo: "Payment of " + number + " " + c.name,
					Currency: c.currency, RatePpm: rate, Source: "payment", SourceID: &pid, UserID: actor},
					baseLines([]lineInput{{AccountID: bank, Debit: amount}, {AccountID: ar, Credit: amount}}, rate))
				if err != nil {
					return err
				}
				status := "issued"
				if remaining == amount {
					status = "paid"
				}
				if _, err := db.Exec(`UPDATE payments SET entry_id=? WHERE id=?`, pe, pid); err != nil {
					return err
				}
				if _, err := db.Exec(`UPDATE bank_transactions SET payment_id=? WHERE id=?`, pid, bid); err != nil {
					return err
				}
				if _, err := db.Exec(`UPDATE invoices SET paid_amount=paid_amount+?,status=? WHERE id=?`, amount, status, id); err != nil {
					return err
				}
				remaining -= amount
			}
		case rng.Intn(100) < 4 && sp.date.Before(today.AddDate(0, 0, -25)):
			cnDate := payDay(sp.date, 5+rng.Intn(15))
			cn, err := nextNumber(db, "credit", "CN", 6)
			if err != nil {
				return err
			}
			cres, err := db.Exec(`INSERT INTO invoices(number,kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,credit_of,note,created_by,created_at,updated_at)
VALUES(?,'credit_note',?,?,?,?,?,'issued',?,?,?,?,?,?,?,?)`, cn, c.id, day(cnDate), day(cnDate), c.currency, rate, -net, -vat, -(net + vat), id, "Agreed reduction", actor, now(), now())
			if err != nil {
				return err
			}
			cid, _ := cres.LastInsertId()
			neg := make([]InvoiceLine, len(lines))
			for k, l := range lines {
				neg[k] = InvoiceLine{Description: l.Description, Quantity: -l.Quantity, UnitPrice: l.UnitPrice, VatBp: l.VatBp, Net: -l.Net, Vat: -l.Vat}
			}
			if err := saveLines(db, cid, neg); err != nil {
				return err
			}
			mirror := make([]lineInput, len(el))
			for k, l := range el {
				mirror[k] = lineInput{AccountID: l.AccountID, Debit: l.Credit, Credit: l.Debit}
			}
			ce, _, err := postEntry(db, entryHeader{Date: day(cnDate), PeriodID: periodIDs[day(cnDate)[:7]], Memo: "Credit note " + cn + " for " + number,
				Currency: c.currency, RatePpm: rate, Source: "credit_note", SourceID: &cid, UserID: actor}, baseLines(mirror, rate))
			if err != nil {
				return err
			}
			if _, err := db.Exec(`UPDATE invoices SET entry_id=? WHERE id=?`, ce, cid); err != nil {
				return err
			}
			if _, err := db.Exec(`UPDATE invoices SET status='credited' WHERE id=?`, id); err != nil {
				return err
			}
		}
	}

	// Bank noise: card payments and fees that match no invoice.
	for i := 0; i < 1200/scale+5; i++ {
		d := randomDay()
		if _, err := db.Exec(`INSERT INTO bank_transactions(txn_date,description,reference,amount,currency) VALUES(?,?,?,?,?)`,
			day(d), "Card payment "+vendors[rng.Intn(len(vendors))], fmt.Sprintf("CARD-%06d", rng.Intn(999999)), -round(5000+rng.Int63n(400_000)), "NOK"); err != nil {
			return err
		}
	}

	// Period states: old months closed, the one before last waiting for approval.
	closedUntil := monthStart(today).AddDate(0, -3, 0).Format("2006-01")
	closing := monthStart(today).AddDate(0, -2, 0).Format("2006-01")
	kari := int64(0)
	_ = db.QueryRow(`SELECT id FROM users WHERE role='controller'`).Scan(&kari)
	if _, err := db.Exec(`UPDATE periods SET status='closed',requested_by=?,requested_at=?,closed_by=?,closed_at=? WHERE label<=?`, anna, now(), kari, now(), closedUntil); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE periods SET status='closing',requested_by=?,requested_at=?,note='All bank lines matched.' WHERE label=?`, anna, now(), closing); err != nil {
		return err
	}
	return writeAudit(db, nil, today, "seed", "system", 0, "Demo data created")
}

func nameOf(id, anna, ola int64) string {
	if id == anna {
		return demoUsers[0].Name
	}
	return demoUsers[1].Name
}
