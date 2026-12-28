package main

import (
	"database/sql"
	"encoding/json"
	"strings"
	"time"
	"unicode/utf8"
)

// Payments, credit notes and void (S21, F6). Every money rule is a function of (db, now) so the
// handlers, the bill run and the ticker's steps run the same code. The numbers an invoice carries
// are paid_minor (succeeded payments), credited_minor (credit notes) and balance_applied_minor.

type invRec struct {
	ID, Tenant, Sub                int64
	Number, Kind, Status, Currency string
	Due, PeriodStart, PeriodEnd    string
	VatNote, Lang                  string
	Total, Balance, Paid, Credited int64
	VatBp                          int64
	Step                           int
	Version                        int
	Sim, Method                    string
	TenantStatus, SuspendedCause   string
	NextRetry                      string
}

func loadInvRec(db DB, id int64) (*invRec, error) {
	var i invRec
	var retry, cause sql.NullString
	err := db.QueryRow(`SELECT i.id,i.tenant_id,i.subscription_id,i.number,i.kind,i.status,i.currency,i.due_on,i.period_start,i.period_end,i.vat_note,i.language,
i.total_minor,i.balance_applied_minor,i.paid_minor,i.credited_minor,i.vat_rate_bp,i.dunning_step,i.version,i.next_retry_on,s.payment_sim,s.payment_method,t.status,t.suspended_cause
FROM invoices i JOIN subscriptions s ON s.id=i.subscription_id JOIN tenants t ON t.id=i.tenant_id WHERE i.id=?`, id).
		Scan(&i.ID, &i.Tenant, &i.Sub, &i.Number, &i.Kind, &i.Status, &i.Currency, &i.Due, &i.PeriodStart, &i.PeriodEnd, &i.VatNote, &i.Lang,
			&i.Total, &i.Balance, &i.Paid, &i.Credited, &i.VatBp, &i.Step, &i.Version, &retry, &i.Sim, &i.Method, &i.TenantStatus, &cause)
	i.NextRetry, i.SuspendedCause = retry.String, cause.String
	return &i, err
}

// remaining is what is still owed: nothing for a credit note or an invoice that is not collectable.
func (i *invRec) remaining() int64 {
	if i.Kind != "invoice" || (i.Status != "open" && i.Status != "uncollectible" && i.Status != "draft") {
		return 0
	}
	return max(0, i.Total-i.Balance-i.Paid-i.Credited)
}

// billingSettings reads the platform's dunning days and payment terms.
func billingSettings(db DB) (days []int, terms int) {
	days, terms = dunningDays, 14
	var raw string
	if err := db.QueryRow(`SELECT json FROM platform_settings WHERE id=1`).Scan(&raw); err != nil {
		return
	}
	var cfg struct {
		DunningDays      []int `json:"dunningDays"`
		PaymentTermsDays int   `json:"paymentTermsDays"`
	}
	if json.Unmarshal([]byte(raw), &cfg) == nil {
		if len(cfg.DunningDays) == 3 {
			days = cfg.DunningDays
		}
		if cfg.PaymentTermsDays > 0 {
			terms = cfg.PaymentTermsDays
		}
	}
	return
}

func systemAudit(db DB, now time.Time, tenant int64, action, entity string, id int64, summary string) error {
	return insertAudit(db, now, systemRow(auditRow{Action: action, Entity: entity, EntityID: id, Summary: summary, TenantID: tenant}), "", "", "")
}

// notifyOwnersDB tells every active Owner of a tenant, outside a request.
func notifyOwnersDB(db DB, now time.Time, tenant int64, kind string, params map[string]any, entity string, entityID int64) error {
	rows, err := db.Query(`SELECT id FROM users WHERE tenant_id=? AND kind='member' AND active=1 AND role_id=? ORDER BY id`, tenant, ownerRoleID)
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
		if err := notify(db, now, id, kind, params, entity, entityID, tenant); err != nil {
			return err
		}
	}
	return nil
}

func addPayment(db DB, now time.Time, inv *invRec, amount int64, status, method, failure string) error {
	if _, err := db.Exec(`INSERT INTO payments(invoice_id,at,amount_minor,status,method,failure_code) VALUES(?,?,?,?,?,?)`, inv.ID, stamp(now), amount, status, method, failure); err != nil {
		return err
	}
	if status == "succeeded" {
		_, err := db.Exec(`UPDATE invoices SET paid_minor=paid_minor+?,version=version+1 WHERE id=?`, amount, inv.ID)
		inv.Paid += amount
		return err
	}
	return nil
}

// settle closes an invoice that owes nothing any more and then lets the subscription and the
// tenant follow: back from pastDue, and the recovery rule of dunning.
func settle(db DB, now time.Time, id int64) error {
	inv, err := loadInvRec(db, id)
	if err != nil {
		return err
	}
	if inv.Kind == "invoice" && (inv.Status == "open" || inv.Status == "uncollectible") && inv.remaining() == 0 {
		status, paidAt := "void", any(nil)
		if inv.Paid+inv.Balance > 0 {
			status, paidAt = "paid", stamp(now)
		}
		if _, err := db.Exec(`UPDATE invoices SET status=?,paid_at=?,next_retry_on=NULL,version=version+1 WHERE id=?`, status, paidAt, id); err != nil {
			return err
		}
	}
	return afterInvoiceChange(db, now, inv.Tenant, inv.Sub)
}

func afterInvoiceChange(db DB, now time.Time, tenant, sub int64) error {
	var overdue int
	if err := db.QueryRow(`SELECT COUNT(*) FROM invoices WHERE subscription_id=? AND kind='invoice' AND status='open' AND due_on < ?`, sub, dayOf(today(now))).Scan(&overdue); err != nil {
		return err
	}
	if overdue == 0 {
		if _, err := db.Exec(`UPDATE subscriptions SET status='active',version=version+1 WHERE id=? AND status='pastDue'`, sub); err != nil {
			return err
		}
	}
	return recoverTenant(db, now, tenant)
}

// recoverTenant: when the last uncollectible invoice of a dunning-suspended tenant is settled the
// tenant and its subscription are active again, audited by System. A manual suspension stays.
func recoverTenant(db DB, now time.Time, tenant int64) error {
	var status string
	var cause sql.NullString
	if err := db.QueryRow(`SELECT status,suspended_cause FROM tenants WHERE id=?`, tenant).Scan(&status, &cause); err != nil {
		return err
	}
	if status != "suspended" || cause.String != "dunning" {
		return nil
	}
	var left int
	if err := db.QueryRow(`SELECT COUNT(*) FROM invoices WHERE tenant_id=? AND kind='invoice' AND status='uncollectible'`, tenant).Scan(&left); err != nil {
		return err
	}
	if left > 0 {
		return nil
	}
	if _, err := db.Exec(`UPDATE tenants SET status='active',suspended_at=NULL,suspended_cause=NULL,suspended_reason='',suspended_by_name='',version=version+1 WHERE id=?`, tenant); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE subscriptions SET status='active',version=version+1 WHERE tenant_id=? AND status='suspended'`, tenant); err != nil {
		return err
	}
	if err := applySubscription(db, tenant, now); err != nil {
		return err
	}
	return systemAudit(db, now, tenant, "tenant.reactivate", "tenant", tenant, "Reactivated after the unpaid invoice was paid")
}

// dunningFail records a failed attempt: the step rises, the next retry is set, the third failure
// makes the invoice uncollectible and suspends the subscription and the tenant (cause dunning).
func dunningFail(db DB, now time.Time, inv *invRec) error {
	days, _ := billingSettings(db)
	step := inv.Step
	if inv.Status == "open" {
		step++
	}
	if step < 3 {
		due := mustDay(inv.Due)
		if _, err := db.Exec(`UPDATE invoices SET dunning_step=?,next_retry_on=?,version=version+1 WHERE id=?`, step, dayOf(due.AddDate(0, 0, days[step])), inv.ID); err != nil {
			return err
		}
		if _, err := db.Exec(`UPDATE subscriptions SET status='pastDue',version=version+1 WHERE id=? AND status='active'`, inv.Sub); err != nil {
			return err
		}
	} else if inv.Status == "open" {
		if _, err := db.Exec(`UPDATE invoices SET dunning_step=3,status='uncollectible',next_retry_on=NULL,version=version+1 WHERE id=?`, inv.ID); err != nil {
			return err
		}
		if _, err := db.Exec(`UPDATE subscriptions SET status='suspended',version=version+1 WHERE id=? AND status IN ('active','pastDue')`, inv.Sub); err != nil {
			return err
		}
		res, err := db.Exec(`UPDATE tenants SET status='suspended',suspended_at=?,suspended_cause='dunning',suspended_reason=?,suspended_by_name='System',version=version+1 WHERE id=? AND status IN ('trial','active')`,
			stamp(now), "Unpaid invoice "+inv.Number, inv.Tenant)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 1 {
			if err := applySubscription(db, inv.Tenant, now); err != nil {
				return err
			}
			if err := systemAudit(db, now, inv.Tenant, "tenant.suspend", "tenant", inv.Tenant, "Suspended by dunning: unpaid invoice "+inv.Number); err != nil {
				return err
			}
		}
	}
	if err := notifyOwnersDB(db, now, inv.Tenant, kindPaymentFailed, map[string]any{"name": inv.Number, "reason": itoa(int64(step))}, "invoice", inv.ID); err != nil {
		return err
	}
	return systemAudit(db, now, inv.Tenant, "invoice.paymentFailed", "invoice", inv.ID, "Payment of "+inv.Number+" failed, dunning step "+itoa(int64(step)))
}

// attemptPayment charges the remaining amount by the subscription's simulated payment outcome.
// It answers whether the payment succeeded.
func attemptPayment(db DB, now time.Time, inv *invRec) (bool, error) {
	owed := inv.remaining()
	if owed == 0 {
		return true, nil
	}
	method := "bank"
	if inv.Method == "card" {
		method = "card"
	}
	if inv.Sim == "ok" {
		if err := addPayment(db, now, inv, owed, "succeeded", method, ""); err != nil {
			return false, err
		}
		return true, settle(db, now, inv.ID)
	}
	if err := addPayment(db, now, inv, owed, "failed", method, failureOf[inv.Sim]); err != nil {
		return false, err
	}
	return false, dunningFail(db, now, inv)
}

var paymentSims = []string{"ok", "declined", "insufficientFunds", "expiredCard"}

const kindPaymentFailed = "paymentFailed"

func (c *Ctx) loadPayable() (*invRec, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	inv, err := loadInvRec(c.DB, id)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	return inv, err
}

func (c *Ctx) notCollectable(inv *invRec) error {
	if inv.Kind != "invoice" || (inv.Status != "open" && inv.Status != "uncollectible") {
		return c.Fail(409, "invalidTransition", "This invoice cannot take payments in its current state.", "Fakturaen kan ikke motta betalinger slik den står nå.")
	}
	return nil
}

// payInvoice: POST /api/invoices/{id}/pay (invoice.manage): a payment the customer made outside.
func payInvoice(c *Ctx) (any, error) {
	inv, err := c.loadPayable()
	if err != nil {
		return nil, err
	}
	var in struct {
		AmountMinor int64 `json:"amountMinor"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.notCollectable(inv); err != nil {
		return nil, err
	}
	if in.AmountMinor <= 0 || in.AmountMinor > inv.remaining() {
		return nil, c.Invalid("amountMinor", "Give an amount above 0 and no more than what is owed.", "Oppgi et beløp over 0 og ikke mer enn det som skyldes.")
	}
	if err := addPayment(c.DB, c.Now(), inv, in.AmountMinor, "succeeded", "bank", ""); err != nil {
		return nil, err
	}
	if err := settle(c.DB, c.Now(), inv.ID); err != nil {
		return nil, err
	}
	if err := c.auditIn(inv.Tenant, "invoice.pay", "invoice", inv.ID, c.User.Name+" recorded a payment on "+inv.Number, map[string]any{"amountMinor": in.AmountMinor}); err != nil {
		return nil, err
	}
	return invoiceAnswer(c, inv.ID)
}

// retryInvoice: POST /api/invoices/{id}/retry (invoice.manage): one attempt by the payment demo.
func retryInvoice(c *Ctx) (any, error) {
	inv, err := c.loadPayable()
	if err != nil {
		return nil, err
	}
	if err := c.notCollectable(inv); err != nil {
		return nil, err
	}
	ok, err := attemptPayment(c.DB, c.Now(), inv)
	if err != nil {
		return nil, err
	}
	word := map[bool]string{true: "succeeded", false: "failed"}[ok]
	if err := c.auditIn(inv.Tenant, "invoice.retry", "invoice", inv.ID, c.User.Name+" retried the payment of "+inv.Number+": "+word, map[string]any{"ok": ok}); err != nil {
		return nil, err
	}
	return invoiceAnswer(c, inv.ID)
}

// voidInvoice: POST /api/invoices/{id}/void (invoice.manage): only when nothing has been paid.
func voidInvoice(c *Ctx) (any, error) {
	inv, err := c.loadPayable()
	if err != nil {
		return nil, err
	}
	if err := c.notCollectable(inv); err != nil {
		return nil, err
	}
	if inv.Paid > 0 {
		return nil, c.Fail(409, "hasPayments", "An invoice with payments cannot be voided: use a credit note.", "En faktura med betalinger kan ikke annulleres: bruk en kreditnota.")
	}
	if _, err := c.DB.Exec(`UPDATE invoices SET status='void',next_retry_on=NULL,version=version+1 WHERE id=?`, inv.ID); err != nil {
		return nil, err
	}
	if inv.Balance > 0 { // the balance the invoice used goes back
		if err := addCredit(c.DB, c.Now(), inv.Tenant, inv.Balance, inv.ID, "Balance returned from voided "+inv.Number); err != nil {
			return nil, err
		}
	}
	if err := afterInvoiceChange(c.DB, c.Now(), inv.Tenant, inv.Sub); err != nil {
		return nil, err
	}
	if err := c.auditIn(inv.Tenant, "invoice.void", "invoice", inv.ID, c.User.Name+" voided "+inv.Number, nil); err != nil {
		return nil, err
	}
	return invoiceAnswer(c, inv.ID)
}

func addCredit(db DB, now time.Time, tenant, amount, invoice int64, note string) error {
	if _, err := db.Exec(`UPDATE tenants SET credit_balance_minor=credit_balance_minor+?,version=version+1 WHERE id=?`, amount, tenant); err != nil {
		return err
	}
	_, err := db.Exec(`INSERT INTO credit_entries(tenant_id,at,amount_minor,invoice_id,note) VALUES(?,?,?,?,?)`, tenant, stamp(now), amount, invoice, note)
	return err
}

// creditInvoice: POST /api/invoices/{id}/credit-notes (invoice.manage). The part of the note that
// covers what was still unpaid lowers the remainder; the rest goes to the credit balance.
func creditInvoice(c *Ctx) (any, error) {
	inv, err := c.loadPayable()
	if err != nil {
		return nil, err
	}
	var in struct {
		AmountMinor int64  `json:"amountMinor"`
		Reason      string `json:"reason"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if inv.Kind != "invoice" || inv.Status == "void" || inv.Status == "draft" {
		return nil, c.Fail(409, "invalidTransition", "This invoice cannot be credited.", "Fakturaen kan ikke krediteres.")
	}
	in.Reason = strings.TrimSpace(in.Reason)
	v := c.Fields()
	limit := inv.Total - inv.Credited
	if in.AmountMinor <= 0 || in.AmountMinor > limit {
		v.Add("amountMinor", "Give an amount above 0 and no more than "+minorText(limit)+" (the total less earlier credit notes).",
			"Oppgi et beløp over 0 og høyst "+minorText(limit)+" (summen minus tidligere kreditnotaer).")
	}
	if utf8.RuneCountInString(in.Reason) < 5 {
		v.Add("reason", "Give a reason of at least 5 characters.", "Oppgi en begrunnelse på minst 5 tegn.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	now := c.Now()
	day := today(now)
	number, err := nextNumber(c.DB, "creditNote", "CN", day.Format("2006"), 6)
	if err != nil {
		return nil, err
	}
	vat := roundDiv(in.AmountMinor*inv.VatBp, 10000+inv.VatBp)
	net := in.AmountMinor - vat
	res, err := c.DB.Exec(`INSERT INTO invoices(number,tenant_id,subscription_id,kind,reason,credits_invoice_id,status,currency,net_minor,vat_rate_bp,vat_minor,total_minor,balance_applied_minor,paid_minor,credited_minor,vat_note,language,issued_on,due_on,period_start,period_end,paid_at,dunning_step,next_retry_on)
VALUES(?,?,?,'creditNote','manual',?,'paid',?,?,?,?,?,0,0,0,?,?,?,?,?,?,?,0,NULL)`,
		number, inv.Tenant, inv.Sub, inv.ID, inv.Currency, net, inv.VatBp, vat, in.AmountMinor, inv.VatNote, inv.Lang, dayOf(day), dayOf(day), inv.PeriodStart, inv.PeriodEnd, stamp(now))
	if err != nil {
		return nil, err
	}
	cnID, err := res.LastInsertId()
	if err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`INSERT INTO invoice_lines(invoice_id,kind,metric,description,quantity,unit_price_micro,amount_minor,period_start,period_end) VALUES(?,'credit','',?,1,?,?,?,?)`,
		cnID, lineText(inv.Lang, "creditNote", in.Reason), net*10000, net, inv.PeriodStart, inv.PeriodEnd); err != nil {
		return nil, err
	}
	toRemainder := min(in.AmountMinor, inv.remaining())
	toBalance := in.AmountMinor - toRemainder
	if _, err := c.DB.Exec(`UPDATE invoices SET credited_minor=credited_minor+?,version=version+1 WHERE id=?`, in.AmountMinor, inv.ID); err != nil {
		return nil, err
	}
	if toBalance > 0 {
		if err := addCredit(c.DB, now, inv.Tenant, toBalance, cnID, "Credit note "+number); err != nil {
			return nil, err
		}
	}
	if err := settle(c.DB, now, inv.ID); err != nil {
		return nil, err
	}
	if err := c.auditIn(inv.Tenant, "invoice.credit", "invoice", inv.ID, c.User.Name+" issued credit note "+number+" on "+inv.Number,
		map[string]any{"amountMinor": in.AmountMinor, "toRemainderMinor": toRemainder, "toBalanceMinor": toBalance, "reason": in.Reason}); err != nil {
		return nil, err
	}
	return map[string]any{"id": cnID, "number": number, "invoiceId": inv.ID, "toRemainderMinor": toRemainder, "toBalanceMinor": toBalance}, nil
}

// invoiceAnswer is the detail of an invoice after a write, read with the staff route's own handler.
func invoiceAnswer(c *Ctx, id int64) (any, error) {
	c.R.SetPathValue("id", itoa(id))
	return getInvoice(c)
}

// setPaymentSim: PUT /api/tenants/{id}/subscription/payment-sim (subscription.manage).
func setPaymentSim(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Sim string `json:"sim"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if !oneOf(in.Sim, paymentSims) {
		return nil, c.Invalid("sim", "Choose one of: ok, declined, insufficientFunds, expiredCard.", "Velg en av: ok, declined, insufficientFunds, expiredCard.")
	}
	var before string
	err = c.DB.QueryRow(`SELECT payment_sim FROM subscriptions WHERE tenant_id=?`, id).Scan(&before)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if before == in.Sim {
		return c.asItIs(map[string]any{"paymentSim": in.Sim}, nil)
	}
	if _, err := c.DB.Exec(`UPDATE subscriptions SET payment_sim=?,version=version+1 WHERE tenant_id=?`, in.Sim, id); err != nil {
		return nil, err
	}
	if err := c.auditIn(id, "subscription.paymentSim", "subscription", id, c.User.Name+" set the payment demo to "+in.Sim, map[string]any{"sim": in.Sim}); err != nil {
		return nil, err
	}
	return map[string]any{"paymentSim": in.Sim}, nil
}
