package main

import (
	"database/sql"
	"encoding/json"
	"strconv"
	"strings"
	"time"
)

// The delivery log and the delivery inspector (F5, S17). One handler serves the platform route
// and its tenant twin: a tenant route adds `AND tenant_id = ?` through List.Tenant and the
// lookup below. Nothing here opens a connection: a resend is one more attempt of the simulated
// receiver (deliver.go).

const (
	bulkResendCap = 1000
	userAgent     = "Fjordbase-Webhooks/1.0"
)

type attemptBrief struct {
	N          int    `json:"n"`
	Kind       string `json:"kind"`
	At         *int64 `json:"at"`
	StatusCode int    `json:"statusCode"`
	DurationMs int    `json:"durationMs"`
	Error      string `json:"error"`
}

type deliveryItem struct {
	RowID         int64          `json:"rowId"`
	ID            string         `json:"id"`
	EventID       string         `json:"eventId"`
	Type          string         `json:"type"`
	TenantID      int64          `json:"tenantId"`
	TenantName    string         `json:"tenantName"`
	EndpointID    int64          `json:"endpointId"`
	EndpointHost  string         `json:"endpointHost"`
	Status        string         `json:"status"`
	Attempts      int            `json:"attempts"`
	NextAttemptAt *int64         `json:"nextAttemptAt"`
	StatusCode    int            `json:"statusCode"`
	DurationMs    int            `json:"durationMs"`
	CreatedAt     *int64         `json:"createdAt"`
	DeliveredAt   *int64         `json:"deliveredAt"`
	AttemptList   []attemptBrief `json:"attemptList,omitempty"`
}

// The names come from subqueries in the select list, not from joins: SQLite then skips the rows
// before the page without looking them up, and the last page of 60 000 costs as little as the first.
const deliveryColumns = `d.id,d.public_id,(SELECT e.public_id FROM events e WHERE e.id=d.event_id),d.event_type,d.tenant_id,
(SELECT t.name FROM tenants t WHERE t.id=d.tenant_id),d.endpoint_id,(SELECT w.url FROM webhook_endpoints w WHERE w.id=d.endpoint_id),d.status,d.attempts,d.next_attempt_at,
COALESCE(d.last_status_code,0),COALESCE(d.last_duration_ms,0),d.created_at,d.delivered_at`
const deliveryFrom = `deliveries d`

func scanDelivery(rows interface{ Scan(...any) error }) (*deliveryItem, error) {
	var it deliveryItem
	var rawURL, created string
	var next, delivered sql.NullString
	err := rows.Scan(&it.RowID, &it.ID, &it.EventID, &it.Type, &it.TenantID, &it.TenantName, &it.EndpointID, &rawURL, &it.Status, &it.Attempts,
		&next, &it.StatusCode, &it.DurationMs, &created, &delivered)
	it.EndpointHost, it.CreatedAt, it.NextAttemptAt, it.DeliveredAt = hostOf(rawURL), moment(created), nullMoment(next), nullMoment(delivered)
	return &it, err
}

var codeClasses = map[string][2]int{"2xx": {200, 299}, "4xx": {400, 499}, "5xx": {500, 599}, "none": {0, 0}}

// deliveryList builds the list of both routes. Filters: status, type, tenant, endpoint, codeClass
// (only together with tenant, endpoint or status: on its own it would scan the table), from, to, q.
func deliveryList(c *Ctx) *listSpec {
	l := newList(c, deliveryColumns, deliveryFrom, `d.id`, map[string]string{
		"at": `d.created_at`, "status": `d.status`, "code": `d.last_status_code`, "attempts": `d.attempts`,
		"duration": `d.last_duration_ms`, "type": `d.event_type`, "next": `d.next_attempt_at`}, "at", "desc")
	l.Tenant = "d.tenant_id"
	statuses := l.values("status", "pending", "retrying", "delivered", "failed")
	l.in("d.status", statuses)
	types, _ := c.Values("type")
	l.in("d.event_type", types)
	l.intFilter("tenant", "d.tenant_id", "=")
	l.intFilter("endpoint", "d.endpoint_id", "=")
	if classes := l.values("codeClass", "2xx", "4xx", "5xx", "none"); len(classes) > 0 {
		if c.Param("tenant") == "" && c.Param("endpoint") == "" && len(statuses) == 0 && c.Tenant() == 0 {
			if l.err == nil {
				l.err = c.Invalid("codeClass", "Choose a status, an endpoint or an organisation as well.", "Velg også en status, et endepunkt eller en organisasjon.")
			}
		} else {
			cond, args := []string{}, []any{}
			for _, cl := range classes {
				if cl == "none" {
					cond = append(cond, "(d.last_status_code IS NULL OR d.last_status_code=0)")
					continue
				}
				cond, args = append(cond, "(d.last_status_code BETWEEN ? AND ?)"), append(args, codeClasses[cl][0], codeClasses[cl][1])
			}
			l.Where("("+strings.Join(cond, " OR ")+")", args...)
		}
	}
	l.dateFilter("d.created_at")
	if q := c.Param("q"); q != "" {
		// Search the two other tables once each, not once per delivery.
		like := "%" + likeEscape(q) + "%"
		l.Where(`d.public_id LIKE ? ESCAPE '\' OR d.event_type LIKE ? ESCAPE '\'
OR d.event_id IN (SELECT id FROM events WHERE public_id LIKE ? ESCAPE '\') OR d.endpoint_id IN (SELECT id FROM webhook_endpoints WHERE url LIKE ? ESCAPE '\')`, like, like, like, like)
	}
	return l
}

// attemptsOf reads the attempts of some deliveries, newest delivery's rows in order.
func (c *Ctx) attemptsOf(ids []int64) (map[int64][]attemptBrief, error) {
	out := map[int64][]attemptBrief{}
	if len(ids) == 0 {
		return out, nil
	}
	args := make([]any, len(ids))
	for i, id := range ids {
		args[i] = id
	}
	rows, err := c.DB.Query(`SELECT delivery_id,n,kind,at,status_code,duration_ms,error FROM delivery_attempts WHERE delivery_id IN (`+
		strings.TrimSuffix(strings.Repeat("?,", len(ids)), ",")+`) ORDER BY delivery_id,n`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var a attemptBrief
		var at string
		if err := rows.Scan(&id, &a.N, &a.Kind, &at, &a.StatusCode, &a.DurationMs, &a.Error); err != nil {
			return nil, err
		}
		a.At = moment(at)
		out[id] = append(out[id], a)
	}
	return out, rows.Err()
}

// listDeliveries: GET /api/deliveries (delivery.read) and GET T/deliveries (webhook.read). Each
// row carries its attempts, for the expanded row.
func listDeliveries(c *Ctx) (any, error) {
	page, err := c.page(deliveryList(c), func(rows *sql.Rows) (any, error) { return scanDelivery(rows) })
	if err != nil {
		return nil, err
	}
	items, _ := page.Items.([]any)
	ids := make([]int64, 0, len(items))
	for _, it := range items {
		ids = append(ids, it.(*deliveryItem).RowID)
	}
	att, err := c.attemptsOf(ids)
	if err != nil {
		return nil, err
	}
	for _, it := range items {
		d := it.(*deliveryItem)
		d.AttemptList = att[d.RowID]
	}
	return page, nil
}

// exportDeliveries: GET /api/deliveries/export.csv (delivery.read), the list's filters, audited.
func exportDeliveries(c *Ctx) (any, error) {
	l := deliveryList(c)
	file, n, err := c.csvExport(l, "deliveries", []string{"id", "event", c.Say("type", "type"), c.Say("organisation", "organisasjon"), c.Say("endpoint", "endepunkt"),
		"status", c.Say("attempts", "forsøk"), "http", "ms", c.Say("created", "opprettet")}, func(rows *sql.Rows) ([]string, error) {
		d, err := scanDelivery(rows)
		if err != nil {
			return nil, err
		}
		code := ""
		if d.StatusCode != 0 {
			code = strconv.Itoa(d.StatusCode)
		}
		return []string{d.ID, d.EventID, d.Type, guardCell(d.TenantName), guardCell(d.EndpointHost), d.Status, strconv.Itoa(d.Attempts), code,
			strconv.Itoa(d.DurationMs), stampDay(d.CreatedAt)}, nil
	})
	if err != nil {
		return nil, err
	}
	return file, c.audit("export.csv", "delivery", 0, c.User.Name+" exported deliveries", map[string]any{"rows": n, "query": c.R.URL.RawQuery})
}

func stampDay(at *int64) string {
	if at == nil {
		return ""
	}
	return time.UnixMilli(*at).UTC().Format("2006-01-02")
}

// loadDelivery finds a delivery by its public `dlv_` id; another organisation's is a 404.
func (c *Ctx) loadDelivery(public string) (*deliveryItem, error) {
	d, err := scanDelivery(c.DB.QueryRow(`SELECT `+deliveryColumns+` FROM `+deliveryFrom+` WHERE d.public_id=? AND (?=0 OR d.tenant_id=?)`, public, c.Tenant(), c.Tenant()))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	return d, err
}

type headerLine struct {
	Name  string `json:"name"`
	Value string `json:"value"`
}

// requestHeaders rebuilds what was sent for one attempt; the signature line is last.
func requestHeaders(host, evt, dlv string, n int, signature string) []headerLine {
	return []headerLine{
		{"Host", host}, {"Content-Type", "application/json"}, {"User-Agent", userAgent},
		{"Console-Event-Id", evt}, {"Console-Delivery-Id", dlv}, {"Console-Attempt", strconv.Itoa(n)},
		{"Console-Signature", signature},
	}
}

// deliveryDetail answers one delivery: the event, the endpoint, every attempt with the headers
// that were signed, and the body.
func (c *Ctx) deliveryDetail(d *deliveryItem) (any, error) {
	var typ, created, payload string
	if err := c.DB.QueryRow(`SELECT type,created_at,payload FROM events WHERE public_id=?`, d.EventID).Scan(&typ, &created, &payload); err != nil {
		return nil, err
	}
	var rawURL, epStatus, reason, last4 string
	if err := c.DB.QueryRow(`SELECT url,status,disabled_reason,secret_last4 FROM webhook_endpoints WHERE id=?`, d.EndpointID).Scan(&rawURL, &epStatus, &reason, &last4); err != nil {
		return nil, err
	}
	createdAt, _ := time.Parse(time.RFC3339, created)
	body := eventBody(d.EventID, typ, createdAt, payload)
	rows, err := c.DB.Query(`SELECT n,kind,at,signed_at,signature,status_code,duration_ms,error,response_body FROM delivery_attempts WHERE delivery_id=? ORDER BY n`, d.RowID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	attempts := []map[string]any{}
	for rows.Next() {
		var n, signedAt int64
		var code, ms int
		var kind, at, sig, errText, resp string
		if err := rows.Scan(&n, &kind, &at, &signedAt, &sig, &code, &ms, &errText, &resp); err != nil {
			return nil, err
		}
		attempts = append(attempts, map[string]any{"n": n, "kind": kind, "at": moment(at), "signedAt": signedAt, "signature": sig, "statusCode": code,
			"durationMs": ms, "error": errText, "responseBody": resp, "headers": requestHeaders(hostOf(rawURL), d.EventID, d.ID, int(n), sig)})
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return map[string]any{
		"delivery": d,
		"event":    map[string]any{"id": d.EventID, "type": typ, "createdAt": moment(created), "payload": json.RawMessage(payload)},
		"endpoint": map[string]any{"id": d.EndpointID, "url": rawURL, "host": hostOf(rawURL), "status": epStatus, "disabledReason": reason, "secretLast4": last4},
		"attempts": attempts,
		"body":     body,
	}, nil
}

// getDelivery: GET /api/deliveries/{id} (delivery.read) and GET T/deliveries/{id} (webhook.read).
func getDelivery(c *Ctx) (any, error) {
	d, err := c.loadDelivery(c.R.PathValue("id"))
	if err != nil {
		return nil, err
	}
	return c.deliveryDetail(d)
}

// resendable says why a delivery may not be sent again, as the 409 it is; nil when it may.
func (c *Ctx) resendable(db DB, endpoint, tenant int64) error {
	var epStatus, tStatus string
	if err := db.QueryRow(`SELECT w.status,t.status FROM webhook_endpoints w JOIN tenants t ON t.id=w.tenant_id WHERE w.id=? AND t.id=?`, endpoint, tenant).Scan(&epStatus, &tStatus); err != nil {
		return err
	}
	switch {
	case tStatus != "trial" && tStatus != "active":
		return c.Fail(409, "tenantSuspended", "The organisation is not active, so nothing is sent.", "Organisasjonen er ikke aktiv, så ingenting sendes.")
	case epStatus != "enabled":
		return c.Fail(409, "endpointDisabled", "Enable the endpoint before you resend.", "Slå på endepunktet før du sender på nytt.")
	}
	return nil
}

// resendDelivery: POST /api/deliveries/{id}/resend (delivery.resend) and the tenant twin
// (webhook.resend): one manual attempt now, added to the trail.
func resendDelivery(c *Ctx) (any, error) {
	d, err := c.loadDelivery(c.R.PathValue("id"))
	if err != nil {
		return nil, err
	}
	if err := c.resendable(c.DB, d.EndpointID, d.TenantID); err != nil {
		return nil, err
	}
	att, err := runAttempt(c.DB, d.RowID, c.Now(), requestRand(), "manual")
	if err != nil {
		return nil, err
	}
	if err := c.auditIn(d.TenantID, "delivery.resend", "delivery", d.RowID, c.User.Name+" resent "+d.ID+" to "+d.EndpointHost,
		map[string]any{"attempt": att.N, "statusCode": att.StatusCode}); err != nil {
		return nil, err
	}
	again, err := c.loadDelivery(d.ID)
	if err != nil {
		return nil, err
	}
	out, err := c.deliveryDetail(again)
	if err != nil {
		return nil, err
	}
	out.(map[string]any)["attempt"] = att
	return out, nil
}

// bulkResend: POST /api/deliveries/bulk-resend (delivery.resend) and the tenant twin
// (webhook.resend). The target is ids, or the list's query minus the unticked rows; at most
// 1 000. A delivery whose endpoint is off or whose organisation is not active is skipped.
func bulkResend(c *Ctx) (any, error) {
	var in bulkBody
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	ids, err := bulkTarget(c, in, deliveryList, bulkResendCap)
	if err != nil {
		return nil, err
	}
	rng := requestRand()
	counts := map[string]int{"delivered": 0, "retrying": 0, "failed": 0, "skipped": 0, "notFound": 0}
	for _, id := range ids {
		var endpoint, tenant int64
		err := c.DB.QueryRow(`SELECT endpoint_id,tenant_id FROM deliveries WHERE id=? AND (?=0 OR tenant_id=?)`, id, c.Tenant(), c.Tenant()).Scan(&endpoint, &tenant)
		if err == sql.ErrNoRows {
			counts["notFound"]++
			continue
		}
		if err != nil {
			return nil, err
		}
		if c.resendable(c.DB, endpoint, tenant) != nil {
			counts["skipped"]++
			continue
		}
		att, err := runAttempt(c.DB, id, c.Now(), rng, "manual")
		if err != nil {
			return nil, err
		}
		counts[att.Status]++
	}
	if err := c.audit("delivery.bulkResend", "delivery", 0, c.User.Name+" resent "+strconv.Itoa(len(ids))+" deliveries",
		map[string]any{"count": len(ids), "counts": counts}); err != nil {
		return nil, err
	}
	return map[string]any{"total": len(ids), "delivered": counts["delivered"], "retrying": counts["retrying"], "failed": counts["failed"],
		"skipped": counts["skipped"] + counts["notFound"]}, nil
}
