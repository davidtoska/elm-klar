package main

import (
	"database/sql"
	"fmt"
	"strings"
	"time"
)

// Plan and seat changes (S20, F6). The preview and the write call the same function, so the
// total the customer confirmed is the total that is booked; if the books moved between the two
// the write is 409 previewChanged and carries the new preview.

// subState is what a change reads of the subscription and its tenant.
type subState struct {
	ID, PlanID                                                int64
	PlanKey, PlanName, Interval, Currency, Status, Start, End string
	Country, VatID                                            string
	Seats, Version                                            int
	Custom                                                    *int64
	Balance                                                   int64
	CancelAtEnd                                               bool
	PendingPlan                                               string
	PendingSeats                                              int
	PendingInterval                                           string
}

func loadSubState(c *Ctx) (*subState, error) {
	var s subState
	var custom sql.NullInt64
	var cancel int
	err := c.DB.QueryRow(`SELECT s.id,s.plan_id,p.key,p.name,s.interval,s.currency,s.status,s.period_start,s.period_end,s.seats,s.price_version,s.custom_price_minor,s.cancel_at_period_end,COALESCE(pp.key,''),COALESCE(s.pending_seats,0),COALESCE(s.pending_interval,''),
t.country,t.vat_id,t.credit_balance_minor FROM subscriptions s JOIN plans p ON p.id=s.plan_id JOIN tenants t ON t.id=s.tenant_id LEFT JOIN plans pp ON pp.id=s.pending_plan_id WHERE s.tenant_id=?`, c.Tenant()).
		Scan(&s.ID, &s.PlanID, &s.PlanKey, &s.PlanName, &s.Interval, &s.Currency, &s.Status, &s.Start, &s.End, &s.Seats, &s.Version, &custom, &cancel, &s.PendingPlan, &s.PendingSeats, &s.PendingInterval, &s.Country, &s.VatID, &s.Balance)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	s.Custom, s.CancelAtEnd = nullInt(custom), cancel == 1
	return &s, nil
}

// changePreview is the answer of preview-change and the body the write confirms.
type changePreview struct {
	Effect      string    `json:"effect"` // now | scheduled
	EffectiveOn string    `json:"effectiveOn"`
	Currency    string    `json:"currency"`
	PlanKey     string    `json:"planKey"`
	PlanName    string    `json:"planName"`
	Interval    string    `json:"interval"`
	Seats       int       `json:"seats"`
	OldPrice    int64     `json:"oldPriceMinor"`
	NewPrice    int64     `json:"newPriceMinor"`
	Lines       []invLine `json:"lines"`
	Net         int64     `json:"netMinor"`
	VatBp       int64     `json:"vatRateBp"`
	Vat         int64     `json:"vatMinor"`
	Total       int64     `json:"totalMinor"`
	VatNote     string    `json:"vatNote"`
	UsageMinor  int64     `json:"usageMinor"` // a month's usage on the new plan, when that plan comes later (usageCost)
	planID      int64
	version     int
	language    string
}

type changeIn struct {
	PlanKey           string `json:"planKey"`
	Interval          string `json:"interval"`
	Seats             int    `json:"seats"`
	Effect            string `json:"effect"`
	PreviewTotalMinor *int64 `json:"previewTotalMinor"`
}

func (c *Ctx) activeMembers() (int, error) {
	var n int
	err := c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE kind='member' AND tenant_id=? AND active=1`, c.Tenant()).Scan(&n)
	return n, err
}

// previewChange prices a change for this subscription and today.
func previewChange(c *Ctx, st *subState, in changeIn) (*changePreview, error) {
	if st.Status == "cancelled" {
		return nil, c.Fail(409, "invalidTransition", "A cancelled subscription cannot change plan.", "Et avsluttet abonnement kan ikke bytte plan.")
	}
	v := c.Fields()
	var planID int64
	var planName string
	if err := c.DB.QueryRow(`SELECT id,name FROM plans WHERE key=?`, in.PlanKey).Scan(&planID, &planName); err != nil {
		v.Add("planKey", "Choose a plan from the list.", "Velg en plan fra listen.")
	}
	if in.Interval != "month" && in.Interval != "year" {
		v.Add("interval", "Choose monthly or yearly.", "Velg månedlig eller årlig.")
	}
	if in.Seats < 1 || in.Seats > 100000 {
		v.Add("seats", "Seats must be 1 or more.", "Plasser må være 1 eller flere.")
	} else if n, err := c.activeMembers(); err != nil {
		return nil, err
	} else if in.Seats < n {
		v.Add("seats", fmt.Sprintf("Seats cannot be fewer than the %d active members.", n), fmt.Sprintf("Plasser kan ikke være færre enn de %d aktive medlemmene.", n))
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	bk, err := loadBooks(c.DB)
	if err != nil {
		return nil, err
	}
	now := today(c.Now())
	version := bk.versionAt(planID, st.Currency, dayOf(now))
	if _, ok := bk.prices[bookKey(planID, version, st.Currency)]; !ok {
		return nil, c.Invalid("planKey", "This plan has no price in "+st.Currency+".", "Denne planen har ingen pris i "+st.Currency+".")
	}
	if planID == st.PlanID && in.Interval == st.Interval && in.Seats == st.Seats {
		return nil, c.Invalid("planKey", "Nothing changes: choose another plan, interval or number of seats.", "Ingenting endres: velg en annen plan, intervall eller antall plasser.")
	}
	oldTerms := subTerms{PlanKey: st.PlanKey, PlanID: st.PlanID, Version: st.Version, Interval: st.Interval, Currency: st.Currency, Seats: st.Seats, CustomMinor: st.Custom, Country: st.Country, VatID: st.VatID}
	newTerms := subTerms{PlanKey: in.PlanKey, PlanID: planID, Version: version, Interval: in.Interval, Currency: st.Currency, Seats: in.Seats, Country: st.Country, VatID: st.VatID}
	if planID == st.PlanID {
		newTerms.CustomMinor, newTerms.Version = st.Custom, st.Version
	}
	op, os := bk.periodPrice(oldTerms)
	np, ns := bk.periodPrice(newTerms)
	p := &changePreview{Currency: st.Currency, PlanKey: in.PlanKey, PlanName: planName, Interval: in.Interval, Seats: in.Seats,
		OldPrice: op + os, NewPrice: np + ns, Lines: []invLine{}, planID: planID, version: newTerms.Version}
	p.VatBp, _, p.VatNote, p.language = vatFor(st.Country, st.VatID, 0)
	switch {
	case st.Status == "trialing":
		// Inside a trial a change costs nothing and applies at once.
		p.Effect, p.EffectiveOn = "now", dayOf(now)
	case in.Interval == st.Interval && p.NewPrice >= p.OldPrice:
		p.Effect, p.EffectiveOn = "now", dayOf(now)
		start, end := mustDay(st.Start), mustDay(st.End)
		days := int64(daysBetween(start, end))
		remaining := min(days, max(1, int64(daysBetween(now, end))))
		credit, charge, net := prorate(p.OldPrice, p.NewPrice, remaining, days)
		lang := invoiceLang(st.Country)
		span := lineText(lang, "span", remaining, days)
		p.Lines = append(p.Lines,
			invLine{Kind: "credit", Desc: lineText(lang, "credit", st.PlanName, span), Quantity: 1, UnitMicro: -credit * 10000, Amount: -credit, From: dayOf(now), To: st.End},
			invLine{Kind: "proration", Desc: lineText(lang, "proration", planName, in.Seats, span), Quantity: 1, UnitMicro: charge * 10000, Amount: charge, From: dayOf(now), To: st.End})
		p.Net = net
	case st.CancelAtEnd:
		return nil, c.Invalid("planKey", "The subscription ends when this change would start. Resume the subscription first.", "Abonnementet avsluttes når denne endringen ville startet. Gjenoppta abonnementet først.")
	default:
		p.Effect, p.EffectiveOn = "scheduled", st.End
		if planID != st.PlanID {
			if p.UsageMinor, err = usageCost(c.DB, bk, c.Tenant(), newTerms, now); err != nil {
				return nil, err
			}
		}
	}
	p.VatBp, p.Vat, p.VatNote, p.language = vatFor(st.Country, st.VatID, p.Net)
	p.Total = p.Net + p.Vat
	return p, nil
}

func (c *Ctx) decodeChange() (changeIn, error) {
	var in changeIn
	err := c.Decode(&in)
	in.PlanKey = strings.TrimSpace(in.PlanKey)
	return in, err
}

// previewSubscriptionChange: POST T/subscription/preview-change (billing.changePlan).
func previewSubscriptionChange(c *Ctx) (any, error) {
	in, err := c.decodeChange()
	if err != nil {
		return nil, err
	}
	st, err := loadSubState(c)
	if err != nil {
		return nil, err
	}
	return previewChange(c, st, in)
}

// changeSubscription: POST T/subscription/change (billing.changePlan). Runs the preview again
// inside the write and refuses when it differs from the one the client confirmed.
func changeSubscription(c *Ctx) (any, error) {
	in, err := c.decodeChange()
	if err != nil {
		return nil, err
	}
	st, err := loadSubState(c)
	if err != nil {
		return nil, err
	}
	p, err := previewChange(c, st, in)
	if err != nil {
		return nil, err
	}
	if in.Effect != p.Effect || in.PreviewTotalMinor == nil || *in.PreviewTotalMinor != p.Total {
		return nil, &Problem{Status: 409, Code: "previewChanged", Fields: map[string]string{}, Current: p,
			Message: c.Say("The price changed since you looked at it. Check the new total.", "Prisen har endret seg siden du så på den. Se på den nye summen.")}
	}
	now := c.Now()
	kind := "plan"
	if p.planID == st.PlanID && p.Interval == st.Interval {
		kind = "seats"
	}
	out := map[string]any{"effect": p.Effect, "effectiveOn": p.EffectiveOn, "totalMinor": p.Total, "invoiceId": nil, "invoiceNumber": ""}
	if p.Effect == "scheduled" {
		if _, err := c.DB.Exec(`UPDATE subscriptions SET pending_plan_id=?,pending_seats=?,pending_interval=?,pending_from=?,version=version+1 WHERE id=?`,
			p.planID, p.Seats, p.Interval, st.End, st.ID); err != nil {
			return nil, err
		}
		kind = "scheduled"
	} else {
		if p.Total > 0 {
			id, number, err := insertChangeInvoice(c, st, p, now)
			if err != nil {
				return nil, err
			}
			out["invoiceId"], out["invoiceNumber"] = id, number
		}
		custom := any(nil)
		if p.planID == st.PlanID && st.Custom != nil {
			custom = *st.Custom
		}
		if _, err := c.DB.Exec(`UPDATE subscriptions SET plan_id=?,price_version=?,seats=?,interval=?,custom_price_minor=?,pending_plan_id=NULL,pending_seats=NULL,pending_interval=NULL,pending_from=NULL,version=version+1 WHERE id=?`,
			p.planID, p.version, p.Seats, p.Interval, custom, st.ID); err != nil {
			return nil, err
		}
		if _, err := c.DB.Exec(`UPDATE tenants SET seats=?,version=version+1 WHERE id=?`, p.Seats, c.Tenant()); err != nil {
			return nil, err
		}
		if err := applySubscription(c.DB, c.Tenant(), now); err != nil {
			return nil, err
		}
	}
	if err := c.logChange(st, kind, p.PlanKey, p.Seats, p.Interval); err != nil {
		return nil, err
	}
	summary := c.User.Name + map[string]string{"plan": " changed the plan to ", "seats": " changed the seats of ", "scheduled": " scheduled a change to "}[kind] +
		fmt.Sprintf("%s with %s", p.PlanName, plural(p.Seats, "seat", "seats")) + billedAs(st.Interval, p.Interval)
	if err := c.audit("subscription."+map[bool]string{true: "schedule", false: "change"}[p.Effect == "scheduled"], "subscription", st.ID, summary,
		map[string]any{"effect": p.Effect, "totalMinor": p.Total, "from": st.PlanKey, "to": p.PlanKey, "seats": p.Seats, "interval": p.Interval}); err != nil {
		return nil, err
	}
	return out, nil
}

// billedAs ends a sentence about a change that also changes how often the subscription is billed.
func billedAs(from, to string) string {
	switch {
	case from == to:
		return ""
	case to == "year":
		return ", billed yearly"
	default:
		return ", billed monthly"
	}
}

// logChange adds a line to "Subscription changes".
func (c *Ctx) logChange(st *subState, kind, toPlan string, toSeats int, toInterval string) error {
	_, err := c.DB.Exec(`INSERT INTO subscription_changes(subscription_id,at,kind,from_plan,to_plan,from_seats,to_seats,from_interval,to_interval,user_name) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		st.ID, stamp(c.Now()), kind, st.PlanKey, toPlan, st.Seats, toSeats, st.Interval, toInterval, c.User.Name)
	return err
}

// dropPending takes the scheduled change off the subscription and says so in its history. It answers
// false when there was none.
func (c *Ctx) dropPending(st *subState) (bool, error) {
	if st.PendingPlan == "" {
		return false, nil
	}
	if _, err := c.DB.Exec(`UPDATE subscriptions SET pending_plan_id=NULL,pending_seats=NULL,pending_interval=NULL,pending_from=NULL,version=version+1 WHERE id=?`, st.ID); err != nil {
		return false, err
	}
	return true, c.logChange(st, "cancelChange", st.PendingPlan, st.PendingSeats, st.PendingInterval)
}

// insertChangeInvoice books the proration invoice of an upgrade that applies now.
func insertChangeInvoice(c *Ctx, st *subState, p *changePreview, now time.Time) (int64, string, error) {
	day := today(now)
	number, err := nextNumber(c.DB, "invoice", "INV", day.Format("2006"), 6)
	if err != nil {
		return 0, "", err
	}
	res, err := c.DB.Exec(`INSERT INTO invoices(number,tenant_id,subscription_id,kind,reason,credits_invoice_id,status,currency,net_minor,vat_rate_bp,vat_minor,total_minor,balance_applied_minor,paid_minor,credited_minor,vat_note,language,issued_on,due_on,period_start,period_end,paid_at,dunning_step,next_retry_on)
VALUES(?,?,?,'invoice','change',NULL,'open',?,?,?,?,?,0,0,0,?,?,?,?,?,?,NULL,0,NULL)`,
		number, c.Tenant(), st.ID, p.Currency, p.Net, p.VatBp, p.Vat, p.Total, p.VatNote, p.language, dayOf(day), dayOf(day.AddDate(0, 0, 14)), dayOf(day), st.End)
	if err != nil {
		return 0, "", err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return 0, "", err
	}
	for _, l := range p.Lines {
		if _, err := c.DB.Exec(`INSERT INTO invoice_lines(invoice_id,kind,metric,description,quantity,unit_price_micro,amount_minor,period_start,period_end) VALUES(?,?,?,?,?,?,?,?,?)`,
			id, l.Kind, l.Metric, l.Desc, l.Quantity, l.UnitMicro, l.Amount, l.From, l.To); err != nil {
			return 0, "", err
		}
	}
	return id, number, nil
}

// cancelPendingChange: POST T/subscription/cancel-change (billing.changePlan).
func cancelPendingChange(c *Ctx) (any, error) {
	st, err := loadSubState(c)
	if err != nil {
		return nil, err
	}
	dropped, err := c.dropPending(st)
	if err != nil {
		return nil, err
	}
	if !dropped {
		return nil, c.Fail(409, "noPendingChange", "There is no scheduled change to cancel.", "Det er ingen planlagt endring å avbryte.")
	}
	if err := c.audit("subscription.cancelChange", "subscription", st.ID, c.User.Name+" cancelled the scheduled change", nil); err != nil {
		return nil, err
	}
	return getSubscription(c)
}

// setCancelAtEnd: POST T/subscription/cancel and /resume (billing.cancel). A subscription that ends has
// no next period, so the end takes the change scheduled for it away; resuming does not bring it back.
func setCancelAtEnd(c *Ctx, on bool) (any, error) {
	st, err := loadSubState(c)
	if err != nil {
		return nil, err
	}
	if st.Status == "cancelled" || st.CancelAtEnd == on {
		return nil, c.Fail(409, "invalidTransition", "The subscription is already in that state.", "Abonnementet er allerede i den tilstanden.")
	}
	flag, kind := 0, "resume"
	action, text := "subscription.resume", " resumed the subscription"
	if on {
		flag, kind, action, text = 1, "cancel", "subscription.cancel", " cancelled the subscription at period end"
		if _, err := c.dropPending(st); err != nil {
			return nil, err
		}
	}
	if _, err := c.DB.Exec(`UPDATE subscriptions SET cancel_at_period_end=?,version=version+1 WHERE id=?`, flag, st.ID); err != nil {
		return nil, err
	}
	if err := c.logChange(st, kind, st.PlanKey, st.Seats, st.Interval); err != nil {
		return nil, err
	}
	if err := c.audit(action, "subscription", st.ID, c.User.Name+text, map[string]any{"periodEnd": st.End}); err != nil {
		return nil, err
	}
	return getSubscription(c)
}

func cancelSubscription(c *Ctx) (any, error) { return setCancelAtEnd(c, true) }
func resumeSubscription(c *Ctx) (any, error) { return setCancelAtEnd(c, false) }
