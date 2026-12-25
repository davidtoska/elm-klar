package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"strings"
	"time"
)

// The outbox is the simulated mail room (E3): every message the product would send is a row,
// written in the same transaction as the change that causes it. Nothing leaves the machine.

// mailTemplate is the subject and the Markdown body of one message kind. Variables are
// {{tenant}}, {{amount}}, {{dueDate}} and {{link}}.
type mailTemplate struct {
	Subject string `json:"subject"`
	Body    string `json:"body"`
}

// templateKinds are the kinds whose text the platform settings edit.
var templateKinds = []string{"invitation", "invoice", "dunning1", "dunning2", "dunning3"}

var templateVars = []string{"tenant", "amount", "dueDate", "link"}

var defaultTemplates = map[string]mailTemplate{
	"invitation": {"You are invited to {{tenant}}", "Hello,\n\nYou have been invited to join **{{tenant}}** on Fjordbase.\n\n[Accept the invitation]({{link}})\n\nThe link works for 7 days."},
	"invoice":    {"New invoice for {{tenant}}: {{amount}}", "Hello,\n\nA new invoice for **{{tenant}}** has been issued.\n\n- Amount: {{amount}}\n- Due: {{dueDate}}\n\n[Open the invoice]({{link}})"},
	"dunning1":   {"Payment failed for {{tenant}}", "Hello,\n\nWe could not collect **{{amount}}** for {{tenant}}. It was due on {{dueDate}}. We will try again.\n\n[Open the invoice]({{link}})"},
	"dunning2":   {"Second reminder: {{amount}} is overdue", "Hello,\n\nThe invoice of **{{amount}}** for {{tenant}} is still unpaid (due {{dueDate}}). Please update your payment method.\n\n[Open the invoice]({{link}})"},
	"dunning3":   {"Final notice: {{tenant}} will be suspended", "Hello,\n\nThis is the last reminder. If **{{amount}}** (due {{dueDate}}) is not paid, access for {{tenant}} is suspended.\n\n[Open the invoice]({{link}})"},
}

// render fills the variables of a template; an unknown {{name}} stays as written.
func (t mailTemplate) render(vars map[string]string) (subject, body string) {
	pairs := []string{}
	for k, v := range vars {
		pairs = append(pairs, "{{"+k+"}}", v)
	}
	r := strings.NewReplacer(pairs...)
	return r.Replace(t.Subject), r.Replace(t.Body)
}

// templateOf is the stored template of a kind, else the built-in text.
func templateOf(db DB, kind string) mailTemplate {
	cfg := loadSettings(db)
	if t, ok := cfg.Templates[kind]; ok && t.Subject != "" && t.Body != "" {
		return t
	}
	return defaultTemplates[kind]
}

// moneyText writes "NOK 1 234,56" for a mail.
func moneyText(currency string, minor int64) string {
	sign := ""
	if minor < 0 {
		sign, minor = "-", -minor
	}
	whole := fmt.Sprint(minor / 100)
	grouped := ""
	for i, r := range whole {
		if i > 0 && (len(whole)-i)%3 == 0 {
			grouped += " "
		}
		grouped += string(r)
	}
	return fmt.Sprintf("%s %s%s,%02d", currency, sign, grouped, minor%100)
}

// mailIn writes one outbox row on any DB: the request's transaction, or the ticker's.
func mailIn(db DB, at time.Time, tenant int64, to, kind, subject, body, entity string, entityID int64) error {
	var tid, eid any
	if tenant != 0 {
		tid = tenant
	}
	if entityID != 0 {
		eid = entityID
	}
	_, err := db.Exec(`INSERT INTO outbox(tenant_id,to_email,kind,subject,body_md,at,entity,entity_id) VALUES(?,?,?,?,?,?,?,?)`,
		tid, to, kind, subject, body, stamp(at), entity, eid)
	return err
}

// mailTemplated renders the template of kind and writes the row.
func mailTemplated(db DB, at time.Time, tenant int64, to, kind string, vars map[string]string, entity string, entityID int64) error {
	subject, body := templateOf(db, kind).render(vars)
	return mailIn(db, at, tenant, to, kind, subject, body, entity, entityID)
}

// mail is the handler's form: the same transaction as the change.
func (c *Ctx) mail(tenant int64, to, kind string, vars map[string]string, entity string, entityID int64) error {
	return mailTemplated(c.DB, c.Now(), tenant, to, kind, vars, entity, entityID)
}

func tenantNameOf(db DB, id int64) string {
	var name string
	_ = db.QueryRow(`SELECT name FROM tenants WHERE id=?`, id).Scan(&name)
	return name
}

// mailForNotification writes the message that goes with a notification to one person. Only some
// kinds are also mailed: impersonation start, quota 80 and 100 %, trial moved to Free, and each
// dunning step (payment failed).
func mailForNotification(db DB, at time.Time, userID int64, kind string, params map[string]any, entity string, entityID, tenantID int64) error {
	switch kind {
	case kindImpersonationStarted, kindQuotaReached, kindTrialMovedToFre, kindPaymentFailed:
	default:
		return nil
	}
	var to string
	if err := db.QueryRow(`SELECT email FROM users WHERE id=?`, userID).Scan(&to); err != nil {
		return nil
	}
	name := tenantNameOf(db, tenantID)
	text := func(v any) string { return strings.TrimSpace(fmt.Sprint(v)) }
	switch kind {
	case kindImpersonationStarted:
		return mailIn(db, at, tenantID, to, kind, "Fjordbase support is viewing "+name,
			fmt.Sprintf("Hello,\n\n%s from Fjordbase support started a %s session on **%s**.\n\n- Reason: %s\n- Length: %s minutes\n\nYou can switch support access off on the Support access page.",
				text(params["staff"]), text(params["mode"]), name, text(params["reason"]), text(params["minutes"])), entity, entityID)
	case kindQuotaReached:
		return mailIn(db, at, tenantID, to, kind, name+": "+text(params["name"])+" reached "+text(params["reason"])+" % of the plan",
			fmt.Sprintf("Hello,\n\nUsage of **%s** for %s has reached %s %% of what your plan includes.\n\nChange plan on the Billing page if you need more.",
				text(params["name"]), name, text(params["reason"])), entity, entityID)
	case kindTrialMovedToFre:
		return mailIn(db, at, tenantID, to, kind, "The trial of "+name+" has ended",
			"Hello,\n\nThe trial of **"+name+"** ended without a payment method. The organisation is now on the Free plan.\n\nChoose a paid plan on the Billing page at any time.", entity, entityID)
	}
	step := 1
	if s := text(params["reason"]); s == "2" || s == "3" {
		step = int(s[0] - '0')
	}
	var cur, due string
	var total, tid int64
	if err := db.QueryRow(`SELECT currency,total_minor-balance_applied_minor-paid_minor-credited_minor,due_on,tenant_id FROM invoices WHERE id=?`, entityID).Scan(&cur, &total, &due, &tid); err != nil {
		return nil
	}
	return mailTemplated(db, at, tenantID, to, fmt.Sprintf("dunning%d", step), map[string]string{
		"tenant": name, "amount": moneyText(cur, max(total, 0)), "dueDate": due, "link": fmt.Sprintf("/tenants/%d/invoices/%d", tid, entityID)}, entity, entityID)
}

// mailInvoice tells the tenant's billing address about a new invoice (the bill run).
func mailInvoice(db DB, at time.Time, tenant, invoiceID int64, currency string, total int64, due string) error {
	var to string
	var name string
	if err := db.QueryRow(`SELECT billing_email,name FROM tenants WHERE id=?`, tenant).Scan(&to, &name); err != nil || to == "" {
		return nil
	}
	return mailTemplated(db, at, tenant, to, "invoice", map[string]string{
		"tenant": name, "amount": moneyText(currency, total), "dueDate": due, "link": fmt.Sprintf("/tenants/%d/invoices/%d", tenant, invoiceID)}, "invoice", invoiceID)
}

type outboxItem struct {
	ID         int64  `json:"id"`
	TenantID   int64  `json:"tenantId"`
	TenantName string `json:"tenantName"`
	To         string `json:"to"`
	Kind       string `json:"kind"`
	Subject    string `json:"subject"`
	Body       string `json:"body"`
	At         *int64 `json:"at"`
	Entity     string `json:"entity"`
	EntityID   int64  `json:"entityId"`
}

var outboxKinds = []string{"invitation", "invoice", "dunning1", "dunning2", "dunning3", kindImpersonationStarted, kindQuotaReached, kindTrialMovedToFre, kindPaymentFailed, "staffInvited"}

// listOutbox: GET /api/outbox (delivery.read) and GET T/outbox (org.audit).
func listOutbox(c *Ctx) (any, error) {
	l := newList(c, `o.id,COALESCE(o.tenant_id,0),COALESCE(t.name,''),o.to_email,o.kind,o.subject,o.body_md,o.at,o.entity,COALESCE(o.entity_id,0)`,
		`outbox o LEFT JOIN tenants t ON t.id=o.tenant_id`, `o.id`, map[string]string{
			"at": `o.at`, "to": `o.to_email COLLATE NOCASE`, "kind": `o.kind`, "subject": `o.subject COLLATE NOCASE`, "tenant": `t.name COLLATE NOCASE`,
		}, "at", "desc")
	l.Tenant = "o.tenant_id"
	l.Search(c.Param("q"), "o.to_email", "o.subject")
	l.enum("kind", "o.kind", outboxKinds)
	if c.Tenant() == 0 {
		l.intFilter("tenant", "o.tenant_id", "=")
	}
	l.dateFilter("o.at")
	return c.page(l, func(rows *sql.Rows) (any, error) {
		var it outboxItem
		var at string
		if err := rows.Scan(&it.ID, &it.TenantID, &it.TenantName, &it.To, &it.Kind, &it.Subject, &it.Body, &at, &it.Entity, &it.EntityID); err != nil {
			return nil, err
		}
		it.At = moment(at)
		return it, nil
	})
}

// seedOutbox gives the demo a mail room: the invitations that were sent in the seed (without
// their links, which are only known when they are sent), and the latest invoices. Anchor: outbox.
func seedOutbox(store *Store, today time.Time) error {
	empty, err := isEmpty(store.db, "outbox")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT i.tenant_id,i.email,i.created_at,t.name FROM invitations i JOIN tenants t ON t.id=i.tenant_id
WHERE i.status='pending' ORDER BY i.created_at DESC,i.id DESC LIMIT 40`)
		if err != nil {
			return err
		}
		type inv struct {
			tenant         int64
			email, at, tnm string
		}
		var list []inv
		for rows.Next() {
			var x inv
			if err := rows.Scan(&x.tenant, &x.email, &x.at, &x.tnm); err != nil {
				_ = rows.Close()
				return err
			}
			list = append(list, x)
		}
		_ = rows.Close()
		for _, x := range list {
			at, _ := time.Parse(time.RFC3339, x.at)
			if err := mailTemplated(tx, at, x.tenant, x.email, "invitation", map[string]string{"tenant": x.tnm, "link": "/invite/(the link is shown when the invitation is sent)"}, "", 0); err != nil {
				return err
			}
		}
		irows, err := tx.Query(`SELECT i.id,i.tenant_id,t.billing_email,t.name,i.currency,i.total_minor,i.due_on,i.issued_on FROM invoices i JOIN tenants t ON t.id=i.tenant_id
WHERE i.kind='invoice' AND t.billing_email<>'' ORDER BY i.issued_on DESC,i.id DESC LIMIT 40`)
		if err != nil {
			return err
		}
		type invoice struct {
			id, tenant, total int64
			to, name, cur     string
			due, issued       string
		}
		var invoices []invoice
		for irows.Next() {
			var x invoice
			if err := irows.Scan(&x.id, &x.tenant, &x.to, &x.name, &x.cur, &x.total, &x.due, &x.issued); err != nil {
				_ = irows.Close()
				return err
			}
			invoices = append(invoices, x)
		}
		_ = irows.Close()
		for _, x := range invoices {
			at, _ := time.Parse("2006-01-02", x.issued)
			if x.issued != dayOf(today) { // six in the morning of today may still be ahead
				at = at.Add(6 * time.Hour)
			}
			if err := mailTemplated(tx, at, x.tenant, x.to, "invoice", map[string]string{
				"tenant": x.name, "amount": moneyText(x.cur, x.total), "dueDate": x.due, "link": fmt.Sprintf("/tenants/%d/invoices/%d", x.tenant, x.id)}, "invoice", x.id); err != nil {
				return err
			}
		}
		return nil
	})
}

// settingsJSON keeps the raw object so a save never drops a key it does not know.
func settingsJSON(db DB) (map[string]json.RawMessage, int, error) {
	var raw string
	var version int
	if err := db.QueryRow(`SELECT json,version FROM platform_settings WHERE id=1`).Scan(&raw, &version); err != nil {
		return nil, 0, err
	}
	out := map[string]json.RawMessage{}
	_ = json.Unmarshal([]byte(raw), &out)
	return out, version, nil
}
