package main

import (
	"database/sql"
	"math/rand/v2"
	"time"
)

// The bill run and the sweeps (S21, F6): period invoices with usage in arrears, scheduled changes
// applied, the credit balance used first, closing at period end, the trial sweep and the dunning
// retries. The handler, the ticker and the tests call the same functions.

type runResult struct {
	Created, Skipped, Applied, Closed int
	Invoices                          []int64
}

type dueSub struct {
	ID, Tenant, PlanID, Balance              int64
	PlanKey, Interval, Currency, Status, End string
	Method, Sim, Country, VatID              string
	Seats, Version                           int
	Custom                                   sql.NullInt64
	CancelAtEnd                              bool
	PPlan, PSeats                            sql.NullInt64
	PInterval, PFrom                         sql.NullString
	PKey                                     sql.NullString
}

// readSubs reads subscriptions with what the bill run and the upcoming invoice need of them.
func readSubs(db DB, where string, args ...any) ([]dueSub, error) {
	rows, err := db.Query(`SELECT s.id,s.tenant_id,s.plan_id,t.credit_balance_minor,p.key,s.interval,s.currency,s.status,s.period_end,s.payment_method,s.payment_sim,t.country,t.vat_id,
s.seats,s.price_version,s.custom_price_minor,s.cancel_at_period_end,s.pending_plan_id,s.pending_seats,s.pending_interval,s.pending_from,pp.key
FROM subscriptions s JOIN plans p ON p.id=s.plan_id JOIN tenants t ON t.id=s.tenant_id LEFT JOIN plans pp ON pp.id=s.pending_plan_id
WHERE `+where+` ORDER BY s.id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var subs []dueSub
	for rows.Next() {
		var s dueSub
		var cancel int
		if err := rows.Scan(&s.ID, &s.Tenant, &s.PlanID, &s.Balance, &s.PlanKey, &s.Interval, &s.Currency, &s.Status, &s.End, &s.Method, &s.Sim, &s.Country, &s.VatID,
			&s.Seats, &s.Version, &s.Custom, &cancel, &s.PPlan, &s.PSeats, &s.PInterval, &s.PFrom, &s.PKey); err != nil {
			return nil, err
		}
		s.CancelAtEnd = cancel == 1
		subs = append(subs, s)
	}
	return subs, rows.Err()
}

// termsAt is what the period that starts on this day is priced with: the subscription as it is, or
// the scheduled change when it has come to its day (applied).
func (s dueSub) termsAt(bk *books, start time.Time) (terms subTerms, applied bool) {
	terms = subTerms{PlanKey: s.PlanKey, PlanID: s.PlanID, Version: s.Version, Interval: s.Interval, Currency: s.Currency, Seats: s.Seats, CustomMinor: nullInt(s.Custom), Country: s.Country, VatID: s.VatID}
	if !s.PPlan.Valid || !s.PFrom.Valid || s.PFrom.String > dayOf(start) {
		return terms, false
	}
	same := s.PPlan.Int64 == s.PlanID
	terms.PlanKey, terms.PlanID, terms.Interval, terms.Seats = s.PKey.String, s.PPlan.Int64, s.PInterval.String, int(s.PSeats.Int64)
	if !same {
		terms.CustomMinor, terms.Version = nil, bk.versionAt(s.PPlan.Int64, s.Currency, dayOf(start))
	}
	return terms, true
}

// periodAfter is the end of the period that starts on this day.
func periodAfter(start time.Time, interval string) time.Time {
	if interval == "year" {
		return addMonths(start, 12)
	}
	return addMonths(start, 1)
}

func billRun(db DB, now time.Time, through string) (*runResult, error) {
	res := &runResult{Invoices: []int64{}}
	for round := 0; round < 24; round++ {
		subs, err := readSubs(db, `s.period_end <= ? AND s.status IN ('active','pastDue','suspended') AND t.status IN ('active','suspended')`, through)
		if err != nil {
			return nil, err
		}
		if len(subs) == 0 {
			break
		}
		bk, err := loadBooks(db)
		if err != nil {
			return nil, err
		}
		progressed := false
		for _, s := range subs {
			if s.Status == "suspended" {
				if round == 0 {
					res.Skipped++
				}
				continue
			}
			progressed = true
			if err := billSub(db, bk, now, s, res); err != nil {
				return nil, err
			}
		}
		if !progressed {
			break
		}
	}
	return res, nil
}

// issuePeriodInvoice books the invoice of one period from its draft: the row, its lines, the credit
// balance used first, the mail, and the charge of a card that works. The bill run calls it, and a
// new organisation without a trial, whose first period starts at once.
func issuePeriodInvoice(db DB, now time.Time, s dueSub, d draft, start, end time.Time) (int64, string, error) {
	days, termDays := billingSettings(db)
	number, err := nextNumber(db, "invoice", "INV", start.Format("2006"), 6)
	if err != nil {
		return 0, "", err
	}
	owed := d.Total - d.BalanceApplied
	status, paidAt := "open", any(nil)
	var retry any
	if owed <= 0 {
		status, paidAt = "paid", stamp(now)
	} else if s.Method == "card" {
		retry = dayOf(start.AddDate(0, 0, termDays+days[0]))
	}
	r, err := db.Exec(`INSERT INTO invoices(number,tenant_id,subscription_id,kind,reason,credits_invoice_id,status,currency,net_minor,vat_rate_bp,vat_minor,total_minor,balance_applied_minor,paid_minor,credited_minor,vat_note,language,issued_on,due_on,period_start,period_end,paid_at,dunning_step,next_retry_on)
VALUES(?,?,?,'invoice','period',NULL,?,?,?,?,?,?,?,0,0,?,?,?,?,?,?,?,0,?)`,
		number, s.Tenant, s.ID, status, s.Currency, d.Net, d.VatBp, d.Vat, d.Total, d.BalanceApplied, d.VatNote, d.Lang, dayOf(start), dayOf(start.AddDate(0, 0, termDays)), dayOf(start), dayOf(end), paidAt, retry)
	if err != nil {
		return 0, "", err
	}
	id, err := r.LastInsertId()
	if err != nil {
		return 0, "", err
	}
	if err := mailInvoice(db, now, s.Tenant, id, s.Currency, d.Total, dayOf(start.AddDate(0, 0, termDays))); err != nil {
		return 0, "", err
	}
	for _, l := range d.Lines {
		if _, err := db.Exec(`INSERT INTO invoice_lines(invoice_id,kind,metric,description,quantity,unit_price_micro,amount_minor,period_start,period_end) VALUES(?,?,?,?,?,?,?,?,?)`,
			id, l.Kind, l.Metric, l.Desc, l.Quantity, l.UnitMicro, l.Amount, l.From, l.To); err != nil {
			return 0, "", err
		}
	}
	if d.BalanceApplied > 0 {
		if _, err := db.Exec(`UPDATE tenants SET credit_balance_minor=credit_balance_minor-?,version=version+1 WHERE id=?`, d.BalanceApplied, s.Tenant); err != nil {
			return 0, "", err
		}
		if _, err := db.Exec(`INSERT INTO credit_entries(tenant_id,at,amount_minor,invoice_id,note) VALUES(?,?,?,?,?)`, s.Tenant, stamp(now), -d.BalanceApplied, id, "Credit balance applied"); err != nil {
			return 0, "", err
		}
	}
	if owed > 0 && s.Method == "card" && s.Sim == "ok" {
		inv, err := loadInvRec(db, id)
		if err != nil {
			return 0, "", err
		}
		if _, err := attemptPayment(db, now, inv); err != nil {
			return 0, "", err
		}
	}
	return id, number, nil
}

func billSub(db DB, bk *books, now time.Time, s dueSub, res *runResult) error {
	start := mustDay(s.End)
	if s.CancelAtEnd {
		if _, err := db.Exec(`UPDATE subscriptions SET status='cancelled',version=version+1 WHERE id=?`, s.ID); err != nil {
			return err
		}
		if _, err := db.Exec(`UPDATE tenants SET status='cancelled',closed_at=?,delete_after=?,version=version+1 WHERE id=?`, stamp(start), dayOf(start.AddDate(0, 0, 60)), s.Tenant); err != nil {
			return err
		}
		res.Closed++
		return systemAudit(db, now, s.Tenant, "tenant.cancel", "tenant", s.Tenant, "Closed at the end of the period")
	}
	terms, applied := s.termsAt(bk, start)
	end := periodAfter(start, terms.Interval)
	var exists int
	if err := db.QueryRow(`SELECT COUNT(*) FROM invoices WHERE subscription_id=? AND kind='invoice' AND reason='period' AND period_start=?`, s.ID, dayOf(start)).Scan(&exists); err != nil {
		return err
	}
	if exists == 0 {
		d, err := periodDraft(db, bk, s, terms, start, end, true)
		if err != nil {
			return err
		}
		id, _, err := issuePeriodInvoice(db, now, s, d, start, end)
		if err != nil {
			return err
		}
		res.Created++
		res.Invoices = append(res.Invoices, id)
	} else {
		res.Skipped++
	}
	if applied {
		custom := any(nil)
		if terms.CustomMinor != nil {
			custom = *terms.CustomMinor
		}
		if _, err := db.Exec(`UPDATE subscriptions SET plan_id=?,price_version=?,seats=?,interval=?,custom_price_minor=?,pending_plan_id=NULL,pending_seats=NULL,pending_interval=NULL,pending_from=NULL,version=version+1 WHERE id=?`,
			terms.PlanID, terms.Version, terms.Seats, terms.Interval, custom, s.ID); err != nil {
			return err
		}
		if _, err := db.Exec(`UPDATE tenants SET seats=?,version=version+1 WHERE id=?`, terms.Seats, s.Tenant); err != nil {
			return err
		}
		if _, err := db.Exec(`INSERT INTO subscription_changes(subscription_id,at,kind,from_plan,to_plan,from_seats,to_seats,from_interval,to_interval,user_name) VALUES(?,?,'applied',?,?,?,?,?,?,'System')`,
			s.ID, stamp(start), s.PlanKey, terms.PlanKey, s.Seats, terms.Seats, s.Interval, terms.Interval); err != nil {
			return err
		}
		res.Applied++
		if err := systemAudit(db, now, s.Tenant, "subscription.apply", "subscription", s.ID, "Scheduled change applied: "+planTitle(db, s.PlanKey)+" to "+planTitle(db, terms.PlanKey)+billedAs(s.Interval, terms.Interval)); err != nil {
			return err
		}
	}
	if _, err := db.Exec(`UPDATE subscriptions SET period_start=?,period_end=?,version=version+1 WHERE id=?`, dayOf(start), dayOf(end), s.ID); err != nil {
		return err
	}
	return applySubscription(db, s.Tenant, now)
}

// startPeriod makes a subscription active again, or for the first time: a closed organisation that is
// restored, and a trial that staff activate. A period that is already invoiced and covers today goes on
// to its own end, with the change scheduled for that day, so that no day is given away and none is
// billed twice. Otherwise a period starts today and is billed in advance; usage goes on that invoice
// only when no period invoice has been issued since the month ended. An invoice that is void, or
// credited in full, covers nothing.
func startPeriod(db DB, now time.Time, tenant int64) error {
	subs, err := readSubs(db, `s.tenant_id=?`, tenant)
	if err != nil || len(subs) == 0 {
		return err
	}
	s, start := subs[0], today(now)
	const billedPeriods = ` FROM invoices WHERE subscription_id=? AND kind='invoice' AND reason='period' AND status<>'void' AND (total_minor=0 OR credited_minor<total_minor)`
	var from, to string
	err = db.QueryRow(`SELECT period_start,period_end`+billedPeriods+` AND period_start<=? AND period_end>? ORDER BY period_end DESC LIMIT 1`, s.ID, dayOf(start), dayOf(start)).Scan(&from, &to)
	if err == nil {
		_, err = db.Exec(`UPDATE subscriptions SET status='active',period_start=?,period_end=?,cancel_at_period_end=0,version=version+1 WHERE id=?`, from, to, s.ID)
		return err
	}
	if err != sql.ErrNoRows {
		return err
	}
	end := periodAfter(start, s.Interval)
	if _, err := db.Exec(`UPDATE subscriptions SET status='active',period_start=?,period_end=?,cancel_at_period_end=0,pending_plan_id=NULL,pending_seats=NULL,pending_interval=NULL,pending_from=NULL,version=version+1 WHERE id=?`,
		dayOf(start), dayOf(end), s.ID); err != nil {
		return err
	}
	var billed int
	if err := db.QueryRow(`SELECT COUNT(*)`+billedPeriods+` AND issued_on>=?`, s.ID, dayOf(monthStart(start))).Scan(&billed); err != nil {
		return err
	}
	bk, err := loadBooks(db)
	if err != nil {
		return err
	}
	s.PPlan = sql.NullInt64{}
	terms, _ := s.termsAt(bk, start)
	d, err := periodDraft(db, bk, s, terms, start, end, billed == 0)
	if err != nil {
		return err
	}
	_, _, err = issuePeriodInvoice(db, now, s, d, start, end)
	return err
}

// runBilling: POST /api/billing/run (billing.run).
func runBilling(c *Ctx) (any, error) {
	var in struct {
		Through string `json:"through"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	day := dayOf(today(c.Now()))
	if in.Through == "" {
		in.Through = day
	}
	if t, err := time.Parse("2006-01-02", in.Through); err != nil || in.Through > day || t.IsZero() {
		return nil, c.Invalid("through", "Give a date that is not in the future.", "Oppgi en dato som ikke ligger i fremtiden.")
	}
	res, err := billRun(c.DB, c.Now(), in.Through)
	if err != nil {
		return nil, err
	}
	if res.Created+res.Applied+res.Closed == 0 {
		c.NoAudit() // nothing had fallen due, as in stepPeriodEnd
	} else if err := c.audit("billing.run", "billing", 0, c.User.Name+" ran billing through "+in.Through+": "+plural(res.Created, "invoice created", "invoices created"),
		map[string]any{"through": in.Through, "created": res.Created, "skipped": res.Skipped, "applied": res.Applied, "closed": res.Closed}); err != nil {
		return nil, err
	}
	return map[string]any{"through": in.Through, "created": res.Created, "skipped": res.Skipped, "applied": res.Applied, "closed": res.Closed}, nil
}

const (
	kindTrialEnding     = "trialEnding"
	kindTrialMovedToFre = "trialMovedToFree"
)

// stepPeriodEnd bills what has fallen due, as the bill run does.
func stepPeriodEnd(db DB, now time.Time, _ *rand.Rand) error {
	res, err := billRun(db, now, dayOf(today(now)))
	if err != nil {
		return err
	}
	if res.Created+res.Applied+res.Closed == 0 {
		return nil
	}
	return systemAudit(db, now, 0, "billing.run", "billing", 0, "Period-end sweep: "+plural(res.Created, "invoice created", "invoices created"))
}

// stepDunning marks subscriptions past due and makes the payment attempts that are due.
func stepDunning(db DB, now time.Time, _ *rand.Rand) error {
	day := dayOf(today(now))
	if _, err := db.Exec(`UPDATE subscriptions SET status='pastDue',version=version+1 WHERE status='active' AND id IN
(SELECT subscription_id FROM invoices WHERE kind='invoice' AND status='open' AND due_on < ?)`, day); err != nil {
		return err
	}
	rows, err := db.Query(`SELECT i.id FROM invoices i JOIN tenants t ON t.id=i.tenant_id WHERE i.kind='invoice' AND i.status='open' AND i.next_retry_on IS NOT NULL AND i.next_retry_on <= ?
AND t.status IN ('trial','active','suspended') ORDER BY i.id LIMIT 20`, day)
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			_ = rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	_ = rows.Close()
	for _, id := range ids {
		inv, err := loadInvRec(db, id)
		if err != nil {
			return err
		}
		ok, err := attemptPayment(db, now, inv)
		if err != nil {
			return err
		}
		if ok {
			if err := systemAudit(db, now, inv.Tenant, "invoice.paid", "invoice", id, "Payment of "+inv.Number+" succeeded"); err != nil {
				return err
			}
		}
	}
	return nil
}

// stepTrials warns the Owners three days ahead and settles the trials that have ended: a trial
// with a payment method becomes active with its first invoice, one without moves to Free.
func stepTrials(db DB, now time.Time, _ *rand.Rand) error {
	rows, err := db.Query(`SELECT t.id,t.trial_ends_at,s.id,s.payment_method FROM tenants t JOIN subscriptions s ON s.tenant_id=t.id
WHERE t.status='trial' AND t.trial_ends_at IS NOT NULL AND t.trial_ends_at <= ? ORDER BY t.id LIMIT 50`, stamp(now.Add(3*24*time.Hour)))
	if err != nil {
		return err
	}
	type tr struct {
		tenant, sub  int64
		ends, method string
	}
	var list []tr
	for rows.Next() {
		var x tr
		if err := rows.Scan(&x.tenant, &x.ends, &x.sub, &x.method); err != nil {
			_ = rows.Close()
			return err
		}
		list = append(list, x)
	}
	_ = rows.Close()
	for _, x := range list {
		ends, _ := time.Parse(time.RFC3339, x.ends)
		if ends.After(now) {
			var n int
			if err := db.QueryRow(`SELECT COUNT(*) FROM klar_notifications WHERE entity='tenant' AND entity_id=? AND kind=? AND at >= ?`, x.tenant, kindTrialEnding, stamp(ends.Add(-3*24*time.Hour))).Scan(&n); err != nil {
				return err
			}
			if n == 0 {
				if err := notifyOwnersDB(db, now, x.tenant, kindTrialEnding, map[string]any{"reason": dayOf(ends)}, "tenant", x.tenant); err != nil {
					return err
				}
			}
			continue
		}
		if err := endTrial(db, now, x.tenant, x.sub, x.method, ends); err != nil {
			return err
		}
	}
	return nil
}

func endTrial(db DB, now time.Time, tenant, sub int64, method string, ends time.Time) error {
	day := time.Date(ends.Year(), ends.Month(), ends.Day(), 0, 0, 0, 0, time.UTC)
	if method == "none" {
		var freeID int64
		var cur string
		if err := db.QueryRow(`SELECT id FROM plans WHERE key='free'`).Scan(&freeID); err != nil {
			return err
		}
		if err := db.QueryRow(`SELECT currency FROM subscriptions WHERE id=?`, sub).Scan(&cur); err != nil {
			return err
		}
		bk, err := loadBooks(db)
		if err != nil {
			return err
		}
		if _, err := db.Exec(`UPDATE subscriptions SET plan_id=?,price_version=?,seats=MIN(seats,5),interval='month',custom_price_minor=NULL,status='active',period_start=?,period_end=?,version=version+1 WHERE id=?`,
			freeID, bk.versionAt(freeID, cur, dayOf(day)), dayOf(day), dayOf(addMonths(day, 1)), sub); err != nil {
			return err
		}
		if _, err := db.Exec(`UPDATE tenants SET status='active',trial_ends_at=NULL,seats=(SELECT seats FROM subscriptions WHERE id=?),version=version+1 WHERE id=?`, sub, tenant); err != nil {
			return err
		}
		if _, err := db.Exec(`INSERT INTO subscription_changes(subscription_id,at,kind,from_plan,to_plan,from_seats,to_seats,user_name) VALUES(?,?,'trialEnded',(SELECT plan_key FROM tenants WHERE id=?),'free',0,0,'System')`, sub, stamp(now), tenant); err != nil {
			return err
		}
		if _, err := db.Exec(`UPDATE tenants SET plan_key='free' WHERE id=?`, tenant); err != nil {
			return err
		}
		if err := applySubscription(db, tenant, now); err != nil {
			return err
		}
		if err := notifyOwnersDB(db, now, tenant, kindTrialMovedToFre, map[string]any{}, "tenant", tenant); err != nil {
			return err
		}
		return systemAudit(db, now, tenant, "subscription.trialToFree", "tenant", tenant, "Trial ended without a payment method: moved to Free")
	}
	// A payment method: the trial's end is the first period's start; the bill run's next call bills it.
	if _, err := db.Exec(`UPDATE subscriptions SET status='active',period_end=?,version=version+1 WHERE id=?`, dayOf(day), sub); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE tenants SET status='active',trial_ends_at=NULL,version=version+1 WHERE id=?`, tenant); err != nil {
		return err
	}
	if err := applySubscription(db, tenant, now); err != nil {
		return err
	}
	return systemAudit(db, now, tenant, "tenant.activate", "tenant", tenant, "Trial ended: first invoice follows")
}

// overdueTile answers the overdue amount per currency and the invoices per dunning step.
func overdueTile(c *Ctx) (any, error) {
	day := dayOf(today(c.Now()))
	type cur struct {
		Currency       string `json:"currency"`
		RemainingMinor int64  `json:"remainingMinor"`
		Count          int    `json:"count"`
	}
	byCur := []cur{}
	rows, err := c.DB.Query(`SELECT i.currency,COALESCE(SUM(`+remainingSQL+`),0),COUNT(*) FROM invoices i WHERE `+overdueSQL+` GROUP BY i.currency ORDER BY i.currency`, day)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var x cur
		if err := rows.Scan(&x.Currency, &x.RemainingMinor, &x.Count); err != nil {
			_ = rows.Close()
			return nil, err
		}
		byCur = append(byCur, x)
	}
	_ = rows.Close()
	steps := []int{0, 0, 0, 0}
	sr, err := c.DB.Query(`SELECT i.dunning_step,COUNT(*) FROM invoices i WHERE `+overdueSQL+` GROUP BY i.dunning_step`, day)
	if err != nil {
		return nil, err
	}
	defer sr.Close()
	total := 0
	for sr.Next() {
		var s, n int
		if err := sr.Scan(&s, &n); err != nil {
			return nil, err
		}
		if s >= 0 && s < 4 {
			steps[s] = n
		}
		total += n
	}
	return map[string]any{"count": total, "byCurrency": byCur, "byStep": steps}, sr.Err()
}
