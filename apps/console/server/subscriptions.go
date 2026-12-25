package main

import (
	"database/sql"
	"time"
)

// applyFromSubscription is the final form of applySubscription (S19): the list copies of a tenant
// (plan_key, seats, mrr_nok_minor) come from its subscription. The monthly equivalent of a yearly
// subscription is a twelfth of the year's price.
func applyFromSubscription(db DB, tenantID int64, status, plan string, planID int64, interval string, seats, version int, custom sql.NullInt64, currency string, now time.Time) error {
	var price priceRow
	if err := db.QueryRow(`SELECT monthly_minor,annual_minor,seat_minor FROM plan_prices WHERE plan_id=? AND version=? AND currency=?`, planID, version, currency).
		Scan(&price.Monthly, &price.Annual, &price.Seat); err != nil {
		return err
	}
	var period int64
	switch {
	case custom.Valid:
		period = custom.Int64
	case interval == "year":
		period = price.Annual + price.Seat*10*int64(seats)
	default:
		period = price.Monthly + price.Seat*int64(seats)
	}
	if interval == "year" {
		period = roundDiv(period, 12)
	}
	num, den := int64(1), int64(1)
	if currency != "NOK" {
		if err := db.QueryRow(`SELECT nok_num,nok_den FROM fx_rates WHERE currency=? AND month<=? ORDER BY month DESC LIMIT 1`, currency, now.UTC().Format("2006-01")).Scan(&num, &den); err != nil {
			return err
		}
	}
	_, err := db.Exec(`UPDATE tenants SET plan_key=?, seats=?, mrr_nok_minor=? WHERE id=?`, plan, seats, mrrNokMinor(status, period, 0, 0, num, den), tenantID)
	return err
}

type pendingChange struct {
	PlanKey  string `json:"planKey"`
	PlanName string `json:"planName"`
	Seats    int    `json:"seats"`
	Interval string `json:"interval"`
	From     string `json:"from"`
}

type changeItem struct {
	ID       int64  `json:"id"`
	At       *int64 `json:"at"`
	Kind     string `json:"kind"`
	FromPlan string `json:"fromPlan"`
	ToPlan   string `json:"toPlan"`
	FromSeat int    `json:"fromSeats"`
	ToSeat   int    `json:"toSeats"`
	FromInt  string `json:"fromInterval"` // empty for a change made before the interval was kept
	ToInt    string `json:"toInterval"`
	UserName string `json:"userName"`
}

// getSubscription: GET T/subscription (billing.read).
func getSubscription(c *Ctx) (any, error) {
	var id, planID, custom sql.NullInt64
	var planKey, planName, interval, currency, status, start, end, method, last4, sim string
	var seats, version, cancel, subVersion int
	var pPlan, pSeats sql.NullInt64
	var pInterval, pFrom, pKey, pName sql.NullString
	err := c.DB.QueryRow(`SELECT s.id,s.plan_id,p.key,p.name,s.interval,s.currency,s.seats,s.status,s.period_start,s.period_end,s.cancel_at_period_end,s.custom_price_minor,
s.payment_method,s.card_last4,s.payment_sim,s.price_version,s.version,s.pending_plan_id,s.pending_seats,s.pending_interval,s.pending_from,pp.key,pp.name
FROM subscriptions s JOIN plans p ON p.id=s.plan_id LEFT JOIN plans pp ON pp.id=s.pending_plan_id WHERE s.tenant_id=?`, c.Tenant()).
		Scan(&id, &planID, &planKey, &planName, &interval, &currency, &seats, &status, &start, &end, &cancel, &custom, &method, &last4, &sim, &version, &subVersion, &pPlan, &pSeats, &pInterval, &pFrom, &pKey, &pName)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	bk, err := loadBooks(c.DB)
	if err != nil {
		return nil, err
	}
	period, seatsPart := bk.periodPrice(subTerms{PlanID: planID.Int64, Version: version, Interval: interval, Currency: currency, Seats: seats, CustomMinor: nullInt(custom)})
	var pending any
	if pPlan.Valid && pFrom.Valid {
		pending = pendingChange{PlanKey: pKey.String, PlanName: pName.String, Seats: int(pSeats.Int64), Interval: pInterval.String, From: pFrom.String}
	}
	var credit int64
	if err := c.DB.QueryRow(`SELECT credit_balance_minor FROM tenants WHERE id=?`, c.Tenant()).Scan(&credit); err != nil {
		return nil, err
	}
	changes := []changeItem{}
	rows, err := c.DB.Query(`SELECT c.id,c.at,c.kind,COALESCE(f.name,c.from_plan),COALESCE(t.name,c.to_plan),c.from_seats,c.to_seats,c.from_interval,c.to_interval,c.user_name FROM subscription_changes c
LEFT JOIN plans f ON f.key=c.from_plan LEFT JOIN plans t ON t.key=c.to_plan WHERE c.subscription_id=? ORDER BY c.at DESC,c.id DESC LIMIT 20`, id.Int64)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var ch changeItem
		var at string
		if err := rows.Scan(&ch.ID, &at, &ch.Kind, &ch.FromPlan, &ch.ToPlan, &ch.FromSeat, &ch.ToSeat, &ch.FromInt, &ch.ToInt, &ch.UserName); err != nil {
			return nil, err
		}
		ch.At = moment(at)
		changes = append(changes, ch)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return map[string]any{"id": id.Int64, "planKey": planKey, "planName": planName, "interval": interval, "currency": currency, "seats": seats, "status": status,
		"periodStart": start, "periodEnd": end, "cancelAtPeriodEnd": cancel == 1, "pending": pending, "customPriceMinor": nullInt(custom),
		"priceMinor": period + seatsPart, "paymentMethod": method, "cardLast4": last4, "paymentSim": sim, "creditBalanceMinor": credit,
		"version": subVersion, "changes": changes}, nil
}

func nullInt(v sql.NullInt64) *int64 {
	if !v.Valid {
		return nil
	}
	return &v.Int64
}

// upcomingBody is the draft of the invoice a subscription's next period will carry.
func invoiceBody(d draft, currency string, ps, pe, issueOn string) map[string]any {
	lines := d.Lines
	if lines == nil {
		lines = []invLine{}
	}
	return map[string]any{"periodStart": ps, "periodEnd": pe, "issueOn": issueOn, "currency": currency, "lines": lines, "netMinor": d.Net, "vatRateBp": d.VatBp,
		"vatMinor": d.Vat, "totalMinor": d.Total, "balanceAppliedMinor": d.BalanceApplied, "dueMinor": d.Total - d.BalanceApplied, "vatNote": d.VatNote, "language": d.Lang}
}

// planTitle is the name of a plan in a sentence, or its key when the plan is gone.
func planTitle(db DB, key string) string {
	var name string
	if err := db.QueryRow(`SELECT name FROM plans WHERE key=?`, key).Scan(&name); err != nil {
		return key
	}
	return name
}

// getUpcoming: GET T/billing/upcoming (billing.read). The next period's invoice as the bill run will
// make it: a scheduled change applied, the usage of the month that has just ended (or of this month
// to date for a yearly subscription), and the credit balance used first. When the bill run will make
// none the answer is `{none, on}`: the subscription ends that day ("ends"), or the trial ends without a
// payment method and the organisation moves to the Free plan ("free").
func getUpcoming(c *Ctx) (any, error) {
	subs, err := readSubs(c.DB, `s.tenant_id=?`, c.Tenant())
	if err != nil {
		return nil, err
	}
	if len(subs) == 0 {
		return nil, c.NotFound()
	}
	s := subs[0]
	switch {
	case s.CancelAtEnd || s.Status == "cancelled":
		return map[string]any{"none": "ends", "on": s.End}, nil
	case s.Status == "trialing" && s.Method == "none":
		return map[string]any{"none": "free", "on": s.End}, nil
	}
	bk, err := loadBooks(c.DB)
	if err != nil {
		return nil, err
	}
	start := mustDay(s.End)
	// A period that has already ended (a closed organisation) shows the one that follows today.
	if t := today(c.Now()); start.Before(t) {
		start = t
	}
	terms, _ := s.termsAt(bk, start)
	end := periodAfter(start, terms.Interval)
	d, err := periodDraft(c.DB, bk, s, terms, start, end, true)
	if err != nil {
		return nil, err
	}
	return invoiceBody(d, s.Currency, dayOf(start), dayOf(end), dayOf(start)), nil
}

// estimateTenant: POST /api/tenants/estimate (platform, tenant.create). The first invoice of a new
// organisation as priceInvoice makes it, for the wizard's Review step. The interval is a month when
// the body names none.
func estimateTenant(c *Ctx) (any, error) {
	var in struct {
		PlanKey, Currency, Country, VatID, Interval string
		Seats                                       int
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var planID int64
	if err := c.DB.QueryRow(`SELECT id FROM plans WHERE key=?`, in.PlanKey).Scan(&planID); err != nil {
		return nil, c.Invalid("planKey", "Choose a plan from the list.", "Velg en plan fra listen.")
	}
	if in.Seats < 1 || in.Seats > 100000 {
		return nil, c.Invalid("seats", "Seats must be 1 or more.", "Plasser må være 1 eller flere.")
	}
	if in.Interval != "year" {
		in.Interval = "month"
	}
	bk, err := loadBooks(c.DB)
	if err != nil {
		return nil, err
	}
	now := today(c.Now())
	end := periodAfter(now, in.Interval)
	if _, ok := bk.prices[bookKey(planID, bk.versionAt(planID, in.Currency, dayOf(now)), in.Currency)]; !ok {
		return nil, c.Invalid("currency", "This plan has no price in that currency.", "Denne planen har ingen pris i den valutaen.")
	}
	d := priceInvoice(bk, subTerms{PlanKey: in.PlanKey, PlanID: planID, Version: bk.versionAt(planID, in.Currency, dayOf(now)), Interval: in.Interval, Currency: in.Currency, Seats: in.Seats, Country: in.Country, VatID: in.VatID},
		now, end, now.Format("2006-01"), nil, 0)
	return map[string]any{"firstInvoice": invoiceBody(d, in.Currency, dayOf(now), dayOf(end), dayOf(now))}, nil
}
