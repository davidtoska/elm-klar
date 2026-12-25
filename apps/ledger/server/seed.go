package main

import (
	"context"
	"fmt"
	"math/rand"
	"runtime/debug"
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
	{"tone.former@ledger.example", "Tone Vik", "sales", "ledger-sales-2", true},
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
	// The seed runs on a connection of its own with three settings for bulk work, put back
	// before the connection returns to the pool: a 64 MB page cache (the full seed's working
	// set is larger than the default 2 MB) and statement journals in memory (every UPDATE of
	// a table with a UNIQUE column wrote one to a temporary file). S17 speed. Foreign keys are not
	// looked up row by row: the ids come from the rows just written, and TestSeedForeignKeys runs
	// SQLite's own check over a finished seed.
	// The Go heap of a seed is a few megabytes, so at the default setting it was collected all the time.
	defer debug.SetGCPercent(debug.SetGCPercent(400))
	ctx := context.Background()
	conn, err := store.db.Conn(ctx)
	if err != nil {
		return err
	}
	defer conn.Close()
	if _, err := conn.ExecContext(ctx, `PRAGMA cache_size=-65536; PRAGMA temp_store=MEMORY; PRAGMA foreign_keys=OFF`); err != nil {
		return err
	}
	defer func() {
		_, _ = conn.ExecContext(ctx, `PRAGMA cache_size=-2000; PRAGMA temp_store=DEFAULT; PRAGMA foreign_keys=ON`)
	}()
	if _, err := conn.ExecContext(ctx, `BEGIN IMMEDIATE`); err != nil {
		return err
	}
	db := newSeedTx(conn)
	err = seedAll(db, today, size)
	if err == nil {
		err = db.saveFacts()
	}
	db.close()
	end := `COMMIT`
	if err != nil {
		end = `ROLLBACK`
	}
	if _, e := conn.ExecContext(ctx, end); err == nil {
		err = e
	}
	return err
}

func seedAll(db *stmtTx, today time.Time, size seedSize) error {
	scale := size.scale
	rng := rand.New(rand.NewSource(20260101))
	day := func(t time.Time) string { return t.Format("2006-01-02") }
	today = time.Date(today.Year(), today.Month(), today.Day(), 0, 0, 0, 0, time.UTC)

	// The time of everything the seed writes: now, or the morning of the day the data is built
	// around when the server was started with another clock.
	at := now()
	if at[:10] != day(today) {
		at = day(today) + "T06:00:00Z"
	}

	// Users.
	for _, u := range demoUsers {
		_, err := db.Exec(`INSERT INTO users(email,name,role,password,active,created_at) VALUES(?,?,?,?,?,?)`, u.Email, u.Name, u.Role, hashPassword(u.Password), boolInt(!u.Inactive), at)
		if err != nil {
			return err
		}
	}
	var anna, ola int64
	_ = db.QueryRow(`SELECT id FROM users WHERE email=?`, demoUsers[0].Email).Scan(&anna)
	_ = db.QueryRow(`SELECT id FROM users WHERE email=?`, demoUsers[1].Email).Scan(&ola)
	actors := []int64{anna, ola}

	// Chart of accounts: migration 7 inserted it; the seed only looks the ids up.
	ids := map[string]int64{}
	{
		rows, err := db.Query(`SELECT code,id FROM accounts`)
		if err != nil {
			return err
		}
		for rows.Next() {
			var code string
			var id int64
			if err := rows.Scan(&code, &id); err != nil {
				_ = rows.Close()
				return err
			}
			ids[code] = id
		}
		if err := rows.Close(); err != nil {
			return err
		}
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
	if err := seedRates(db, first, today.AddDate(0, 0, 1)); err != nil {
		return err
	}
	if size.empty {
		return nil
	}
	if err := seedProducts(db, ids, scale, rand.New(rand.NewSource(20260213))); err != nil {
		return err
	}
	catalogue, err := loadCatalogue(db)
	if err != nil {
		return err
	}
	// Customers.
	nCustomers := 25
	if scale == 1 {
		nCustomers = 1200
	}
	for i := 0; i < nCustomers; i++ {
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
		_, err = db.Exec(`INSERT INTO customers(number,name,email,country,currency,vat_no,payment_days,created_at) VALUES(?,?,?,?,?,?,?,?)`,
			number, name, email, cc.country, cc.currency, vat, days, at)
		if err != nil {
			return err
		}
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
	// Customers 5, 6 and 7 are the named edge cases of the README: C-00005 pays two invoices with
	// one bank line, C-00006 holds an advance, C-00007 is a German customer in EUR.
	for _, q := range []string{
		`UPDATE customers SET country='NO',currency='NOK',vat_no='912345678' WHERE number IN ('C-00005','C-00006')`,
		`UPDATE customers SET name='Hansa Schiffsausrüstung GmbH',country='DE',currency='EUR',vat_no='' WHERE number='C-00007'`,
		`UPDATE customers SET country='US',currency='USD',vat_no='' WHERE number='C-00008'`,
	} {
		if _, err := db.Exec(q); err != nil {
			return err
		}
	}
	custRows, err := db.Query(`SELECT id,number,name,currency,country,payment_days FROM customers ORDER BY id`)
	if err != nil {
		return err
	}
	var customers []seedCustomer
	for custRows.Next() {
		var c seedCustomer
		if err := custRows.Scan(&c.id, &c.number, &c.name, &c.currency, &c.country, &c.days); err != nil {
			_ = custRows.Close()
			return err
		}
		c.habit = len(customers) % 5
		customers = append(customers, c)
	}
	if err := custRows.Close(); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE customers SET language = CASE WHEN country='NO' THEN 'nb' ELSE 'en' END`); err != nil {
		return err
	}

	var rolf, kari int64
	_ = db.QueryRow(`SELECT id FROM users WHERE email=?`, demoUsers[8].Email).Scan(&rolf)
	_ = db.QueryRow(`SELECT id FROM users WHERE role='controller' ORDER BY id`).Scan(&kari)
	ids["_anna"], ids["_kari"] = anna, kari
	env := &seedEnv{db: db, today: today, rng: rng, size: size, ids: ids, periodIDs: periodIDs, actors: actors,
		anna: anna, ola: ola, rolf: rolf, at: at}

	var reserve []*Invoice
	err = withoutIndexes(db, func() (err error) {
		if reserve, err = env.seedInvoices(customers, catalogue); err != nil {
			return seedErr("invoices", err)
		}
		if err := env.seedDrafts(customers, catalogue); err != nil {
			return seedErr("drafts", err)
		}
		if err := env.seedSuppliers(); err != nil {
			return seedErr("suppliers", err)
		}
		if err := env.loadBillFacts(); err != nil {
			return seedErr("bill facts", err)
		}
		if err := env.seedCosts(first); err != nil {
			return seedErr("costs", err)
		}
		return nil
	})
	if err != nil {
		return err
	}
	if err := env.seedDemoState(reserve, customers); err != nil {
		return seedErr("state", err)
	}
	// Every line has the fingerprint and status the migration gives an earlier line.
	for _, q := range strings.Split(bankLegacySQL, ";") {
		if q = strings.TrimSpace(q); q != "" {
			if _, err := db.Exec(q); err != nil {
				return err
			}
		}
	}
	if !env.allocated {
		return fmt.Errorf("seed: the journal never reached JE-%06d", allocationNumber)
	}
	if err := env.seedVat(); err != nil {
		return err
	}
	if err := env.closePeriods(); err != nil {
		return err
	}
	if err := env.seedBills(); err != nil {
		return seedErr("bills", err)
	}
	if err := env.seedReminders(); err != nil {
		return seedErr("reminders", err)
	}
	if err := env.seedRules(); err != nil {
		return seedErr("bank rules", err)
	}
	if err := env.seedBudget(); err != nil {
		return seedErr("budget", err)
	}
	return writeAudit(db, nil, today, "seed", "system", 0, "Demo data created")
}

func nameOf(id, anna, ola int64) string {
	if id == anna {
		return demoUsers[0].Name
	}
	if id == ola {
		return demoUsers[1].Name
	}
	return demoUsers[8].Name
}
