package main

import (
	"context"
	"fmt"
	"log"
	"math/rand"
	"time"
)

// Simulated activity (COMMON 1.17, plan section 6). One step is one event a real company has:
// a customer pays an open invoice into the bank (60 %), a web-shop order is issued as an invoice
// (20 %), a card purchase appears on the bank (15 %), the day's exchange rates arrive (5 %).
// A step calls the same cores the handlers call (issueCore, matchCore, payCore), so every rule
// holds, and writes an audit row by "System". It spares an invoice changed in the last ten
// minutes, never touches a closed period or a filed term, never deletes, and while 20 or more
// bank lines are open it issues an invoice instead of adding a line.

const (
	systemEmail   = "system@ledger.example"
	maxOpenLines  = 20
	freshInvoices = 10 * time.Minute
)

// systemUser is the ticker's actor: a deactivated user without a password, made on first use.
func systemUser(db DB, at string) (*User, error) {
	u := &User{Email: systemEmail, Name: "System", Role: "auditor"}
	err := db.QueryRow(`SELECT id FROM users WHERE email=?`, systemEmail).Scan(&u.ID)
	if err == nil {
		return u, nil
	}
	res, err := db.Exec(`INSERT INTO users(email,name,role,password,active,created_at) VALUES(?,?,?,?,0,?)`, systemEmail, "System", "auditor", "", at)
	if err != nil {
		return nil, err
	}
	u.ID, _ = res.LastInsertId()
	return u, nil
}

type simulation struct {
	db    DB
	now   time.Time
	rng   *rand.Rand
	at    string
	today string
	sys   *User
}

// simulateStep makes one event happen in the caller's transaction. now comes from the server
// clock. A step that finds nothing to do does nothing.
func simulateStep(db DB, now time.Time, rng *rand.Rand) error {
	at := now.UTC().Format(time.RFC3339)
	sys, err := systemUser(db, at)
	if err != nil {
		return err
	}
	s := &simulation{db: db, now: now, rng: rng, at: at, today: osloDay(now).Format("2006-01-02"), sys: sys}
	if err := s.daily(); err != nil {
		return err
	}
	open, err := scalar(db, `SELECT COUNT(*) FROM bank_transactions WHERE status='open'`)
	if err != nil {
		return err
	}
	switch n := rng.Intn(100); {
	case n < 60:
		if open >= maxOpenLines {
			return s.order()
		}
		return s.payment()
	case n < 76:
		return s.order()
	case n < 80:
		return s.bill()
	case n < 95:
		if open >= maxOpenLines {
			return s.order()
		}
		return s.card()
	default:
		return s.rates()
	}
}

// daily runs the once-a-day steps: the "became overdue" notifications.
func (s *simulation) daily() error {
	day := int64(0)
	for _, r := range s.today {
		if r >= '0' && r <= '9' {
			day = day*10 + int64(r-'0')
		}
	}
	var last int64
	_ = s.db.QueryRow(`SELECT value FROM counters WHERE name='sim-overdue'`).Scan(&last)
	if last >= day {
		return nil
	}
	if _, err := s.db.Exec(`INSERT INTO counters(name,value) VALUES('sim-overdue',?) ON CONFLICT(name) DO UPDATE SET value=excluded.value`, day); err != nil {
		return err
	}
	_, err := overdueStep(s.db, s.today, s.at)
	return err
}

func (s *simulation) postable() bool {
	return checkPostableDay(s.db, s.today)
}

// checkPostableDay is whether today's period takes postings (open, not closing or closed).
func checkPostableDay(db DB, day string) bool {
	tmp := fieldErrors{}
	id, err := checkPostingDate(db, day, tmp)
	return err == nil && id != 0 && len(tmp) == 0
}

func (s *simulation) audit(action, entity string, id int64, detail string) error {
	return writeAudit(s.db, s.sys, s.now, action, entity, id, detail)
}

// notifyOnce notifies a person unless they got a simulated notification in the last 90 seconds.
func (s *simulation) notifyOnce(users []int64, kind string, params map[string]any, entity string, id int64) error {
	cut := s.now.Add(-90 * time.Second).UTC().Format(time.RFC3339)
	for _, u := range users {
		var n int64
		_ = s.db.QueryRow(`SELECT COUNT(*) FROM notifications WHERE user_id=? AND at>?`, u, cut).Scan(&n)
		if n > 0 {
			continue
		}
		if err := notifyUsers(s.db, s.at, []int64{u}, kind, params, entity, id); err != nil {
			return err
		}
	}
	return nil
}

func (s *simulation) addLine(amount int64, desc, ref, kid, who string) (*lineCtx, error) {
	var n int64
	_ = s.db.QueryRow(`SELECT COALESCE(MAX(id),0)+1 FROM bank_transactions`).Scan(&n)
	var account int64
	if err := s.db.QueryRow(`SELECT id FROM bank_accounts WHERE active=1 ORDER BY id LIMIT 1`).Scan(&account); err != nil {
		return nil, err
	}
	res, err := s.db.Exec(`INSERT INTO bank_transactions(txn_date,description,reference,amount,currency,bank_account_id,kid,counterparty,fingerprint) VALUES(?,?,?,?,'NOK',?,?,?,?)`,
		s.today, desc, ref, amount, account, kid, who, fmt.Sprintf("sim-%d-%d", n, s.now.Unix()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	return loadLine(s.db, id)
}

// payment: a customer pays the whole of an open NOK invoice. With the KID (85 %) System matches
// the line at once; without it the line waits for a person on the reconciliation screen.
func (s *simulation) payment() error {
	if !s.postable() {
		return nil
	}
	cut := s.now.Add(-freshInvoices).UTC().Format(time.RFC3339)
	const from = ` FROM invoices WHERE kind='invoice' AND status='issued' AND currency='NOK' AND issue_date<=? AND gross-paid_amount>0 AND updated_at<?`
	var n int
	if err := s.db.QueryRow(`SELECT COUNT(*)`+from, s.today, cut).Scan(&n); err != nil || n == 0 {
		return err
	}
	var id int64
	if err := s.db.QueryRow(`SELECT id`+from+` ORDER BY id LIMIT 1 OFFSET ?`, s.today, cut, s.rng.Intn(n)).Scan(&id); err != nil {
		return err
	}
	inv, err := loadInvoiceHead(s.db, id, s.today)
	if err != nil {
		return err
	}
	withKID := s.rng.Intn(100) < 85
	kid, ref := "", inv.Number
	if withKID {
		kid, ref = inv.Kid, ""
	}
	ln, err := s.addLine(inv.Outstanding, "Incoming payment "+inv.CustomerName, ref, kid, inv.CustomerName)
	if err != nil {
		return err
	}
	if withKID {
		if err := matchCore(s.db, s.sys.ID, s.at, ln, []matchPart{{Kind: "payment", InvoiceID: inv.ID, Amount: ln.Amount}}, 0); err != nil {
			return err
		}
		if err := s.audit("invoice.payment", "invoice", inv.ID, inv.Number+" "+minor(ln.Amount)+" NOK"); err != nil {
			return err
		}
		var creator int64
		var active int
		if err := s.db.QueryRow(`SELECT i.created_by,u.active FROM invoices i JOIN users u ON u.id=i.created_by WHERE i.id=?`, inv.ID).Scan(&creator, &active); err == nil && active == 1 {
			if err := s.notifyOnce([]int64{creator}, "invoice.paid", map[string]any{"number": inv.Number, "customer": inv.CustomerName, "amount": ln.Amount}, "invoice", inv.ID); err != nil {
				return err
			}
		}
	}
	return s.audit("bank.line", "bank_transaction", ln.ID, minor(ln.Amount)+" NOK "+inv.CustomerName)
}

var shopLines = []struct {
	text  string
	price int64
}{{"Web-shop order: office chair", 349000}, {"Web-shop order: standing desk", 629000}, {"Web-shop order: monitor arm", 89900},
	{"Web-shop order: headset", 129500}, {"Web-shop order: keyboard", 99000}, {"Web-shop order: webcam", 79900}}

// order: an order from the web shop is issued as an invoice by System, two or three lines.
func (s *simulation) order() error {
	if !s.postable() {
		return nil
	}
	var n int
	if err := s.db.QueryRow(`SELECT COUNT(*) FROM customers WHERE active=1 AND currency='NOK'`).Scan(&n); err != nil || n == 0 {
		return err
	}
	var customer int64
	var days int
	if err := s.db.QueryRow(`SELECT id,payment_days FROM customers WHERE active=1 AND currency='NOK' ORDER BY id LIMIT 1 OFFSET ?`, s.rng.Intn(n)).Scan(&customer, &days); err != nil {
		return err
	}
	if days <= 0 {
		days = 14
	}
	var in []invoiceLineInput
	for i := 2 + s.rng.Intn(2); i > 0; i-- {
		l := shopLines[s.rng.Intn(len(shopLines))]
		in = append(in, invoiceLineInput{Description: l.text, Quantity: int64(1 + s.rng.Intn(3)), UnitPrice: l.price, VatBp: 2500})
	}
	lines, net, vat := priced(in)
	due := parseDay(s.today).AddDate(0, 0, days).Format("2006-01-02")
	res, err := s.db.Exec(`INSERT INTO invoices(kind,customer_id,issue_date,due_date,currency,rate_ppm,status,net,vat,gross,created_by,created_at,updated_at)
VALUES('invoice',?,?,?,'NOK',?,'draft',?,?,?,?,?,?)`, customer, s.today, due, ppm, net, vat, net+vat, s.sys.ID, s.at, s.at)
	if err != nil {
		return err
	}
	id, _ := res.LastInsertId()
	if err := saveLines(s.db, id, lines); err != nil {
		return err
	}
	inv, err := loadInvoice(s.db, id, s.today)
	if err != nil {
		return err
	}
	period, _, err := periodFor(s.db, s.today)
	if err != nil {
		return err
	}
	number, err := issueCore(s.db, s.sys.ID, s.at, inv, period)
	if err != nil {
		return err
	}
	return s.audit("invoice.issue", "invoice", id, number)
}

var cardShops = []struct {
	who    string
	amount int64
}{{"Kiwi Storo", 38450}, {"Circle K Bergen", 62000}, {"Clas Ohlson", 129900}, {"Flytoget", 25000}, {"Elkjop Lagunen", 249000}, {"Posten Norge", 19900}}

// card: a card purchase appears on the bank and waits for a person.
func (s *simulation) card() error {
	shop := cardShops[s.rng.Intn(len(cardShops))]
	ln, err := s.addLine(-shop.amount, "Card purchase "+shop.who, "", "", shop.who)
	if err != nil {
		return err
	}
	users, err := usersWith(s.db, "bank.reconcile", s.sys.ID)
	if err != nil {
		return err
	}
	if err := s.notifyOnce(users, "bank.newLine", map[string]any{"text": shop.who, "amount": -shop.amount}, "bank_transaction", ln.ID); err != nil {
		return err
	}
	return s.audit("bank.line", "bank_transaction", ln.ID, minor(-shop.amount)+" NOK "+shop.who)
}

// rates: today's rate of each foreign currency, once per day, near yesterday's.
func (s *simulation) rates() error {
	rows, err := s.db.Query(`SELECT currency FROM exchange_rates GROUP BY currency HAVING MAX(rate_date)<? ORDER BY currency`, s.today)
	if err != nil {
		return err
	}
	var currencies []string
	for rows.Next() {
		var c string
		if err := rows.Scan(&c); err != nil {
			rows.Close()
			return err
		}
		currencies = append(currencies, c)
	}
	rows.Close()
	for _, cur := range currencies {
		rate, _, found, err := rateOnOrBefore(s.db, cur, s.today)
		if err != nil || !found {
			continue
		}
		next := rate + rate*int64(s.rng.Intn(61)-30)/10000
		if _, err := s.db.Exec(`INSERT OR IGNORE INTO exchange_rates(currency,rate_date,rate_ppm,source) VALUES(?,?,?,'simulated')`, cur, s.today, next); err != nil {
			return err
		}
	}
	if len(currencies) == 0 {
		return nil
	}
	return s.audit("rates.update", "rates", 0, s.today)
}

// runTicker makes one step per interval, each in its own transaction, until the context ends.
func (s *Server) runTicker(ctx context.Context, every time.Duration) {
	rng := rand.New(rand.NewSource(s.now().UnixNano()))
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			if err := s.tickOnce(rng); err != nil {
				log.Printf("simulate: %v", err)
			}
		}
	}
}

func (s *Server) tickOnce(rng *rand.Rand) error {
	tx, err := s.store.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if err := simulateStep(newStmtTx(tx), s.now(), rng); err != nil {
		return err
	}
	return tx.Commit()
}
