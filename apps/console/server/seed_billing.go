package main

import (
	"database/sql"
	"fmt"
	"sort"
	"time"
)

// seedBilling writes the subscriptions and 24 months of invoices of every organisation, made with the
// real priceInvoice (section 3, S19). Anchor: subscriptions. A subscription is anchored on the day
// the organisation was created; the invoice of a period is issued on its first day and due 14 days
// later. The latest invoice of 3 percent of the organisations is unpaid, at every dunning step; the
// anchors Nordlys, Vestkyst, O'Neill & Sønner (overdue), Dunning Demo (uncollectible), Fjell & Fjord
// (a trial without a card), Gamle Sagbruk (closed), Hafslund (yearly, own price, by invoice) and the
// Free plan's zero invoice are fixed.

type seedPayment struct {
	at      time.Time
	amount  int64
	status  string
	method  string
	failure string
}

type seedInvoice struct {
	tenant        int64
	sub           int64
	kind, reason  string
	creditsIdx    int // index of the credited invoice in the slice, -1 for none
	status        string
	currency      string
	d             draft
	issued, due   time.Time
	start, end    time.Time
	paidAt        *time.Time
	paid, credit  int64
	step          int
	retry         *time.Time
	lines         []invLine
	payments      []seedPayment
	entryAt       time.Time
	number        string
	id            int64
	creditedTotal int64
}

type seedEntry struct {
	tenant int64
	at     time.Time
	amount int64
	inv    *seedInvoice
	note   string
}

var forcedBilling = map[string]struct{ ago, months int }{
	"nordlys": {15, 14}, "vestkyst": {17, 12}, "oneill-sonner": {22, 12}, "big-org": {100, 24},
}

var dunningDays = []int{3, 7, 14}

var failureOf = map[string]string{"declined": "card_declined", "insufficientFunds": "insufficient_funds", "expiredCard": "expired_card"}

func dayOf(t time.Time) string { return t.Format("2006-01-02") }

func daysBetween(a, b time.Time) int { return int(b.Sub(a).Hours() / 24) }

func seedBilling(store *Store, today time.Time, size seedSize) error {
	empty, err := isEmpty(store.db, "subscriptions")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		bk, err := loadBooks(tx)
		if err != nil {
			return err
		}
		planID := map[string]int64{}
		prs, err := tx.Query(`SELECT key,id FROM plans`)
		if err != nil {
			return err
		}
		for prs.Next() {
			var k string
			var id int64
			if err := prs.Scan(&k, &id); err != nil {
				_ = prs.Close()
				return err
			}
			planID[k] = id
		}
		_ = prs.Close()
		usage := map[int64]map[string]map[string]int64{} // tenant -> month -> metric -> quantity
		urs, err := tx.Query(`SELECT tenant_id,month,metric,quantity FROM usage_monthly`)
		if err != nil {
			return err
		}
		for urs.Next() {
			var tid, q int64
			var month, metric string
			if err := urs.Scan(&tid, &month, &metric, &q); err != nil {
				_ = urs.Close()
				return err
			}
			if usage[tid] == nil {
				usage[tid] = map[string]map[string]int64{}
			}
			if usage[tid][month] == nil {
				usage[tid][month] = map[string]int64{}
			}
			usage[tid][month][metric] = q
		}
		_ = urs.Close()

		type tenant struct {
			id                                                    int64
			slug, country, vat, cur, plan, status, created, cause string
			seats                                                 int
			closed, trial                                         sql.NullString
		}
		var tenants []tenant
		trs, err := tx.Query(`SELECT id,slug,country,vat_id,currency,plan_key,seats,status,created_at,COALESCE(suspended_cause,''),closed_at,trial_ends_at FROM tenants ORDER BY id`)
		if err != nil {
			return err
		}
		for trs.Next() {
			var t tenant
			if err := trs.Scan(&t.id, &t.slug, &t.country, &t.vat, &t.cur, &t.plan, &t.seats, &t.status, &t.created, &t.cause, &t.closed, &t.trial); err != nil {
				_ = trs.Close()
				return err
			}
			tenants = append(tenants, t)
		}
		_ = trs.Close()

		rng := areaRand(19)
		var invoices []*seedInvoice
		var entries []*seedEntry
		type subRow struct {
			id                 int64
			tenant             int64
			plan               int64
			version            int
			interval, cur      string
			seats              int
			status             string
			start, end         time.Time
			custom             *int64
			method, last4, sim string
		}
		var subs []subRow
		balances := map[int64]int64{}
		type mrrRow struct {
			month string
			tid   int64
			cur   string
			plan  string
			mrr   int64
		}
		var mrrs []mrrRow
		type changeRow struct {
			sub        int64
			at         time.Time
			kind       string
			fromP, toP string
			fromS, toS int
			by         string
		}
		var changes []changeRow
		ranks := []string{"free", "starter", "growth", "scale", "enterprise"}
		windowStart := addMonths(today, -24)

		for i, t := range tenants {
			subID := int64(i + 1)
			created, _ := time.Parse(time.RFC3339, t.created)
			signedUp := created
			created = time.Date(created.Year(), created.Month(), created.Day(), 0, 0, 0, 0, time.UTC)
			pid := planID[t.plan]
			interval := "month"
			var custom *int64
			if t.plan != "free" && t.status != "trial" && rng.IntN(100) < 14 {
				interval = "year"
			}
			anchor := created
			if f, ok := forcedBilling[t.slug]; ok {
				s0 := today.AddDate(0, 0, -f.ago)
				if t.slug == "big-org" {
					interval = "year"
					v := int64(17_500_000)
					custom = &v
					anchor = addMonths(s0, -f.months)
				} else {
					interval = "month"
					anchor = addMonths(s0, -f.months)
				}
			}
			step := 1
			if interval == "year" {
				step = 12
			}
			method := "card"
			switch {
			case t.plan == "free" || t.slug == "trial-ending":
				method = "none"
			case t.slug == "big-org" || rng.IntN(100) < 8:
				method = "invoice"
			}
			last4 := ""
			if method == "card" {
				last4 = fmt.Sprintf("%04d", rng.IntN(10000))
			}
			sim := "ok"
			terms := func(version int) subTerms {
				return subTerms{PlanKey: t.plan, PlanID: pid, Version: version, Interval: interval, Currency: t.cur, Seats: t.seats, CustomMinor: custom, Country: t.country, VatID: t.vat}
			}
			// periods
			var starts []time.Time
			for k := 0; ; k++ {
				s := addMonths(anchor, k*step)
				if s.After(today) {
					break
				}
				starts = append(starts, s)
			}
			if len(starts) == 0 {
				starts = []time.Time{anchor}
			}
			closedAt := time.Time{}
			if t.closed.Valid {
				c, _ := time.Parse(time.RFC3339, t.closed.String)
				closedAt = time.Date(c.Year(), c.Month(), c.Day(), 0, 0, 0, 0, time.UTC)
			}
			last := len(starts) - 1
			dunningDemo := t.slug == "dunning-demo"
			billable := last
			if dunningDemo && last > 0 {
				billable = last - 1
			}
			status := subscriptionStatus(t.status, false)
			curStart, curEnd := starts[last], addMonths(starts[last], step)
			if t.status == "trial" {
				curStart = created
				if t.trial.Valid {
					tt, _ := time.Parse(time.RFC3339, t.trial.String)
					curEnd = time.Date(tt.Year(), tt.Month(), tt.Day(), 0, 0, 0, 0, time.UTC)
				}
			}
			if !closedAt.IsZero() {
				curEnd = closedAt
				if curEnd.Before(curStart) {
					curEnd = curStart
				}
			}
			var mine []*seedInvoice
			if t.status != "trial" {
				for k := 0; k <= billable; k++ {
					s := starts[k]
					if s.Before(windowStart) || (!closedAt.IsZero() && s.After(closedAt)) {
						continue
					}
					e := addMonths(s, step)
					um := addMonths(time.Date(s.Year(), s.Month(), 1, 0, 0, 0, 0, time.UTC), -1).Format("2006-01")
					d := priceInvoice(bk, terms(bk.versionAt(pid, t.cur, dayOf(s))), s, e, um, usage[t.id][um], balances[t.id])
					inv := &seedInvoice{tenant: t.id, sub: subID, kind: "invoice", reason: "period", creditsIdx: -1, currency: t.cur, d: d, lines: d.Lines,
						issued: s, due: s.AddDate(0, 0, 14), start: s, end: e, status: "paid"}
					if d.BalanceApplied > 0 {
						balances[t.id] -= d.BalanceApplied
						entries = append(entries, &seedEntry{tenant: t.id, at: s, amount: -d.BalanceApplied, inv: inv, note: "Credit balance applied"})
					}
					due := d.Total - d.BalanceApplied
					isLatest := k == billable
					unpaid := false
					forced := t.slug == "nordlys" || t.slug == "vestkyst" || t.slug == "oneill-sonner"
					pastDue := daysBetween(inv.due, today)
					switch {
					case due == 0:
					case dunningDemo && isLatest:
						inv.status, inv.step, unpaid = "uncollectible", 3, true
					case isLatest && forced:
						inv.status, unpaid = "open", true
					case isLatest && method != "none" && pastDue < 14 && rng.IntN(100) < 3:
						inv.status, unpaid = "open", true
					case isLatest && pastDue < -11 && rng.IntN(100) < 40:
						inv.status, unpaid = "open", true
					}
					if unpaid {
						if method == "card" {
							sim = []string{"declined", "insufficientFunds", "expiredCard"}[rng.IntN(3)]
							if dunningDemo {
								sim = "declined"
							}
							if inv.status == "open" {
								for n, dd := range dunningDays {
									if daysBetween(inv.due, today) >= dd && n < 2 {
										inv.step = n + 1
									}
								}
							}
							for n := 0; n < inv.step; n++ {
								at := notAfter(inv.due.AddDate(0, 0, dunningDays[n]).Add(9*time.Hour), today)
								inv.payments = append(inv.payments, seedPayment{at: at, amount: due, status: "failed", method: "card", failure: failureOf[sim]})
							}
						}
						if inv.status == "open" && inv.step < 3 && method == "card" {
							r := inv.due.AddDate(0, 0, dunningDays[inv.step])
							inv.retry = &r
						}
					} else {
						inv.status = "paid"
						at := notAfter(s.AddDate(0, 0, rng.IntN(4)).Add(time.Duration(8+rng.IntN(8))*time.Hour), today)
						if due > 0 {
							m := "card"
							if method != "card" {
								m = "bank"
							}
							inv.payments = append(inv.payments, seedPayment{at: at, amount: due, status: "succeeded", method: m})
							inv.paid = due
						}
						inv.paidAt = &at
					}
					invoices = append(invoices, inv)
					mine = append(mine, inv)
					// a credit note on 2 percent of the paid invoices
					if inv.status == "paid" && inv.paid > 0 && rng.IntN(100) < 2 && !s.AddDate(0, 0, 3).After(today) {
						amount := roundDiv(d.Total*int64(10+rng.IntN(31)), 100)
						if amount > 0 {
							at := s.AddDate(0, 0, 3)
							vat := roundDiv(amount*d.VatBp, 10000+d.VatBp)
							net := amount - vat
							cn := &seedInvoice{tenant: t.id, sub: subID, kind: "creditNote", reason: "manual", creditsIdx: len(invoices) - 1, currency: t.cur,
								d:      draft{Net: net, VatBp: d.VatBp, Vat: vat, Total: amount, VatNote: d.VatNote, Lang: d.Lang},
								lines:  []invLine{{Kind: "credit", Desc: lineText(d.Lang, "goodwill"), Quantity: 1, UnitMicro: net * 10000, Amount: net, From: dayOf(s), To: dayOf(e)}},
								issued: at, due: at, start: s, end: e, status: "paid", paidAt: &at}
							inv.credit += amount
							balances[t.id] += amount
							invoices = append(invoices, cn)
							entries = append(entries, &seedEntry{tenant: t.id, at: at, amount: amount, inv: cn, note: "Credit note"})
						}
					}
				}
				if len(mine) > 0 && mine[len(mine)-1].status == "open" && daysBetween(mine[len(mine)-1].due, today) > 0 {
					status = subscriptionStatus(t.status, true)
				}
			}
			price := terms(bk.versionAt(pid, t.cur, dayOf(curStart)))
			subs = append(subs, subRow{subID, t.id, pid, price.Version, interval, t.cur, t.seats, status, curStart, curEnd, custom, method, last4, sim})
			// the monthly recurring revenue per month while the organisation was a customer
			if t.status != "trial" {
				for m := -23; m <= 0; m++ {
					ms := addMonths(time.Date(today.Year(), today.Month(), 1, 0, 0, 0, 0, time.UTC), m)
					me := addMonths(ms, 1).AddDate(0, 0, -1)
					if created.After(me) || (!closedAt.IsZero() && closedAt.Before(ms)) {
						continue
					}
					plan, seats := bk.periodPrice(terms(bk.versionAt(pid, t.cur, dayOf(ms))))
					mrr := plan + seats
					if interval == "year" {
						mrr = roundDiv(mrr, 12)
					}
					mrrs = append(mrrs, mrrRow{ms.Format("2006-01"), t.id, t.cur, t.plan, mrr})
				}
			}
			// history of changes
			changes = append(changes, changeRow{subID, signedUp, "create", "", t.plan, 0, t.seats, "System"})
			if t.seats > 3 && rng.IntN(100) < 60 {
				at := created.AddDate(0, 0, 20+rng.IntN(300))
				if at.Before(today) {
					changes = append(changes, changeRow{subID, at.Add(10 * time.Hour), "seats", t.plan, t.plan, max(1, t.seats-1-rng.IntN(4)), t.seats, "Jonas Berg"})
				}
			}
			if t.plan != "free" && t.plan != "starter" && rng.IntN(100) < 30 {
				at := created.AddDate(0, 0, 30+rng.IntN(300))
				if at.Before(today) {
					from := "free"
					for n, r := range ranks {
						if r == t.plan && n > 0 {
							from = ranks[n-1]
						}
					}
					changes = append(changes, changeRow{subID, at.Add(11 * time.Hour), "plan", from, t.plan, t.seats, t.seats, "Jonas Berg"})
				}
			}
		}

		// numbers: gapless per series in the order of issue
		sort.SliceStable(invoices, func(a, b int) bool {
			x, y := invoices[a], invoices[b]
			if !x.issued.Equal(y.issued) {
				return x.issued.Before(y.issued)
			}
			if x.tenant != y.tenant {
				return x.tenant < y.tenant
			}
			return x.kind < y.kind
		})
		// credited-invoice indexes were taken before sorting: rebuild them by pointer
		byPtr := map[*seedInvoice]int64{}
		var nInv, nCn int
		for i, inv := range invoices {
			inv.id = int64(i + 1)
			byPtr[inv] = inv.id
			year := fmt.Sprint(inv.issued.Year())
			if inv.kind == "invoice" {
				nInv++
				inv.number = fmt.Sprintf("INV-%s-%06d", year, nInv)
			} else {
				nCn++
				inv.number = fmt.Sprintf("CN-%s-%06d", year, nCn)
			}
		}
		// a credit note points at the invoice of the same tenant and period start
		credits := map[string]*seedInvoice{}
		for _, inv := range invoices {
			if inv.kind == "invoice" {
				credits[fmt.Sprint(inv.tenant, "/", dayOf(inv.start))] = inv
			}
		}

		for _, s := range subs {
			if _, err := tx.Exec(`INSERT INTO subscriptions(id,tenant_id,plan_id,price_version,interval,currency,seats,status,period_start,period_end,custom_price_minor,payment_method,card_last4,payment_sim)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)`, s.id, s.tenant, s.plan, s.version, s.interval, s.cur, s.seats, s.status, dayOf(s.start), dayOf(s.end), s.custom, s.method, s.last4, s.sim); err != nil {
				return err
			}
		}
		insInv, err := tx.Prepare(`INSERT INTO invoices(id,number,tenant_id,subscription_id,kind,reason,credits_invoice_id,status,currency,net_minor,vat_rate_bp,vat_minor,total_minor,balance_applied_minor,paid_minor,credited_minor,vat_note,language,issued_on,due_on,period_start,period_end,paid_at,dunning_step,next_retry_on)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
		if err != nil {
			return err
		}
		defer insInv.Close()
		insLine, err := tx.Prepare(`INSERT INTO invoice_lines(invoice_id,kind,metric,description,quantity,unit_price_micro,amount_minor,period_start,period_end) VALUES(?,?,?,?,?,?,?,?,?)`)
		if err != nil {
			return err
		}
		defer insLine.Close()
		insPay, err := tx.Prepare(`INSERT INTO payments(invoice_id,at,amount_minor,status,method,failure_code) VALUES(?,?,?,?,?,?)`)
		if err != nil {
			return err
		}
		defer insPay.Close()
		for _, inv := range invoices {
			var creditsID any
			if inv.kind == "creditNote" {
				if base := credits[fmt.Sprint(inv.tenant, "/", dayOf(inv.start))]; base != nil {
					creditsID = base.id
				}
			}
			var paidAt, retry any
			if inv.paidAt != nil {
				paidAt = stamp(*inv.paidAt)
			}
			if inv.retry != nil {
				retry = dayOf(*inv.retry)
			}
			if _, err := insInv.Exec(inv.id, inv.number, inv.tenant, inv.sub, inv.kind, inv.reason, creditsID, inv.status, inv.currency, inv.d.Net, inv.d.VatBp, inv.d.Vat, inv.d.Total,
				inv.d.BalanceApplied, inv.paid, inv.credit, inv.d.VatNote, inv.d.Lang, dayOf(inv.issued), dayOf(inv.due), dayOf(inv.start), dayOf(inv.end), paidAt, inv.step, retry); err != nil {
				return err
			}
			for _, l := range inv.lines {
				if _, err := insLine.Exec(inv.id, l.Kind, l.Metric, l.Desc, l.Quantity, l.UnitMicro, l.Amount, l.From, l.To); err != nil {
					return err
				}
			}
			for _, p := range inv.payments {
				if _, err := insPay.Exec(inv.id, stamp(p.at), p.amount, p.status, p.method, p.failure); err != nil {
					return err
				}
			}
		}
		for _, e := range entries {
			if _, err := tx.Exec(`INSERT INTO credit_entries(tenant_id,at,amount_minor,invoice_id,note) VALUES(?,?,?,?,?)`, e.tenant, stamp(notAfter(e.at.Add(10*time.Hour), today)), e.amount, e.inv.id, e.note); err != nil {
				return err
			}
		}
		for tid, bal := range balances {
			if _, err := tx.Exec(`UPDATE tenants SET credit_balance_minor=? WHERE id=?`, bal, tid); err != nil {
				return err
			}
		}
		for _, m := range mrrs {
			if _, err := tx.Exec(`INSERT INTO mrr_monthly(month,tenant_id,currency,plan_key,mrr_minor) VALUES(?,?,?,?,?)`, m.month, m.tid, m.cur, m.plan, m.mrr); err != nil {
				return err
			}
		}
		for _, c := range changes {
			if _, err := tx.Exec(`INSERT INTO subscription_changes(subscription_id,at,kind,from_plan,to_plan,from_seats,to_seats,user_name) VALUES(?,?,?,?,?,?,?,?)`,
				c.sub, stamp(notAfter(c.at, today)), c.kind, c.fromP, c.toP, c.fromS, c.toS, c.by); err != nil {
				return err
			}
		}
		for name, next := range map[string]int{"invoice": nInv + 1, "creditNote": nCn + 1} {
			if _, err := tx.Exec(`INSERT INTO number_series(name,next) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET next=excluded.next`, name, next); err != nil {
				return err
			}
		}
		for _, t := range tenants {
			if err := applySubscription(tx, t.id, today); err != nil {
				return err
			}
		}
		return nil
	})
}

// subscriptionStatus is the subscription's state for a tenant's: an overdue invoice makes an active
// one past due and leaves a suspended or closed one as it is.
func subscriptionStatus(tenant string, overdue bool) string {
	switch tenant {
	case "trial":
		return "trialing"
	case "cancelled", "pendingDeletion":
		return "cancelled"
	case "active":
		if overdue {
			return "pastDue"
		}
	}
	return tenant
}
