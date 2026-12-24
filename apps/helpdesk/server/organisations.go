package main

import (
	"database/sql"
	"errors"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type Organisation struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Plan      string `json:"plan"`
	Domain    string `json:"domain"`
	Customers int    `json:"customers"`
	Tickets   int    `json:"tickets"`
	Open      int    `json:"open"`
	// MrrMinor is the monthly recurring revenue in minor units of Currency.
	MrrMinor int64  `json:"mrrMinor"`
	Currency string `json:"currency"`
	// Breached counts tickets that broke an SLA target in the last 30 days (or are breached now).
	Breached int `json:"breached"`
	// Csat is the share of good ratings (csatOf) among the tickets of the last 90 days, null when nothing was rated.
	Csat             *float64 `json:"csat"`
	AccountManagerID *int64   `json:"accountManagerId"`
	AccountManager   *string  `json:"accountManager"`
}

const orgFrom = "organisations o LEFT JOIN users am ON am.id=o.account_manager_id"

// orgColumnList counts only the tickets the user may see (vis, over the alias t). The two
// moments are literals made by the server, never user input.
func (c *Ctx) orgColumnList(vis string) string {
	now := stamp(c.Now())
	cut30 := stamp(c.Now().AddDate(0, 0, -30))
	from90, _ := lastDays(c.Now(), 90)
	cut90 := stamp(from90)
	return `o.id,o.name,o.plan,o.domain,
 (SELECT COUNT(*) FROM customers cu WHERE cu.org_id=o.id),
 (SELECT COUNT(*) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND ` + vis + `),
 (SELECT COUNT(*) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND t.status IN ('new','open','pending') AND ` + vis + `),
 o.mrr_minor,o.currency,
 (SELECT COUNT(*) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND ` + vis +
		` AND ((` + activeSQL + ` AND (t.next_due_at<='` + now + `' OR t.resolution_breached_at<>'')) OR t.first_response_breached_at>='` + cut30 + `' OR t.resolution_breached_at>='` + cut30 + `')),
 (SELECT 100.0*SUM(t.csat>=4)/COUNT(t.csat) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND t.csat IS NOT NULL AND t.created_at>='` + cut90 + `' AND ` + vis + `),
 o.account_manager_id,am.name`
}

func (c *Ctx) orgSorts(vis string) map[string]string {
	cols := map[string]string{"id": "o.id", "name": "o.name COLLATE NOCASE", "plan": "o.plan", "domain": "o.domain", "mrr": "o.mrr_minor",
		"customers": "(SELECT COUNT(*) FROM customers cu WHERE cu.org_id=o.id)",
		"manager":   "am.name COLLATE NOCASE",
		"open":      "(SELECT COUNT(*) FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND t.status IN ('new','open','pending') AND " + vis + ")"}
	return cols
}

func scanOrg(row scanner) (Organisation, error) {
	var o Organisation
	var csat sql.NullFloat64
	err := row.Scan(&o.ID, &o.Name, &o.Plan, &o.Domain, &o.Customers, &o.Tickets, &o.Open, &o.MrrMinor, &o.Currency, &o.Breached, &csat, &o.AccountManagerID, &o.AccountManager)
	if csat.Valid {
		o.Csat = &csat.Float64
	}
	return o, err
}

func listOrganisations(c *Ctx) (any, error) {
	vis := c.visibleTickets()
	l := &klar.List{Columns: c.orgColumnList(vis), From: orgFrom, Sorts: c.orgSorts(vis), Sort: "name", Key: "o.id"}
	plans, err := c.Values("plan", "standard", "business", "enterprise")
	if err != nil {
		return nil, err
	}
	l.Search(c.Param("q"), "o.name", "o.domain")
	klar.In(l, "o.plan", plans)
	switch v := c.Param("breached"); v {
	case "":
	case "true":
		cond, args, _ := slaWhere("breached", c.Now())
		l.Where("EXISTS(SELECT 1 FROM tickets t JOIN customers cu ON cu.id=t.customer_id WHERE cu.org_id=o.id AND "+cond+" AND "+vis+")", args...)
	default:
		return nil, c.Invalid("breached", "Breached must be true.", "Brutt må være true.")
	}
	if v := c.Param("manager"); v != "" {
		ids, ok := intList(v)
		if !ok {
			return nil, c.Invalid("manager", "Use a list of numbers.", "Bruk en liste med tall.")
		}
		l.Where("o.account_manager_id IN ("+placeholders(len(ids))+")", ids...)
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanOrg(rows) })
}

func showOrganisation(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	o, err := scanOrg(c.DB.QueryRow("SELECT "+c.orgColumnList(c.visibleTickets())+" FROM "+orgFrom+` WHERE o.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Fail(404, "notFound", "That organisation does not exist.", "Organisasjonen finnes ikke.")
	}
	return o, err
}
