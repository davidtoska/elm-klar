package main

import (
	"database/sql"
	"encoding/json"
	"net/url"
	"strings"
	"time"
	"unicode/utf8"
)

// The webhook endpoints of an organisation (F5, S16). A signing secret is `whsec_<32 base62>`: it
// is in the answer of the create and the roll and nowhere else. Deliveries go only to the
// simulated receiver (deliver.go): the URL is a label, never called.

const maxEndpoints = 20

type endpointItem struct {
	ID             int64    `json:"id"`
	URL            string   `json:"url"`
	Host           string   `json:"host"`
	Description    string   `json:"description"`
	EventTypes     []string `json:"eventTypes"` // ["*"] for all
	Status         string   `json:"status"`
	DisabledReason string   `json:"disabledReason"`
	SecretLast4    string   `json:"secretLast4"`
	OldSecretUntil *int64   `json:"oldSecretUntil"`
	SimBehaviour   string   `json:"simBehaviour"`
	CreatedAt      *int64   `json:"createdAt"`
	Version        int      `json:"version"`
	SuccessRate    *float64 `json:"successRate7d"`
	Deliveries7d   int      `json:"deliveries7d"`
	LastDeliveryAt *int64   `json:"lastDeliveryAt"`
}

// endpointItems reads the endpoints of the tenant (one when id is not 0), newest first.
func (c *Ctx) endpointItems(id int64) ([]endpointItem, error) {
	rows, err := c.DB.Query(`SELECT id,url,description,event_types,status,disabled_reason,secret_last4,
CASE WHEN old_secret<>'' AND old_secret_until>? THEN old_secret_until END,sim_behaviour,created_at,version
FROM webhook_endpoints WHERE tenant_id=? AND (?=0 OR id=?) ORDER BY created_at DESC,id DESC`, stamp(c.Now()), c.Tenant(), id, id)
	if err != nil {
		return nil, err
	}
	items := []endpointItem{}
	for rows.Next() {
		var it endpointItem
		var types, created string
		var old sql.NullString
		if err := rows.Scan(&it.ID, &it.URL, &it.Description, &types, &it.Status, &it.DisabledReason, &it.SecretLast4, &old, &it.SimBehaviour, &created, &it.Version); err != nil {
			_ = rows.Close()
			return nil, err
		}
		it.Host, it.EventTypes, it.CreatedAt, it.OldSecretUntil = hostOf(it.URL), splitList(types), moment(created), nullMoment(old)
		items = append(items, it)
	}
	if err := rows.Err(); err != nil {
		_ = rows.Close()
		return nil, err
	}
	_ = rows.Close()
	stats := map[int64]*endpointItem{}
	for i := range items {
		stats[items[i].ID] = &items[i]
	}
	week, err := c.DB.Query(`SELECT endpoint_id,COUNT(*),COALESCE(SUM(status='delivered'),0),COALESCE(SUM(status='failed'),0) FROM deliveries WHERE tenant_id=? AND created_at>=? GROUP BY endpoint_id`,
		c.Tenant(), stamp(c.Now().Add(-7*24*time.Hour)))
	if err != nil {
		return nil, err
	}
	for week.Next() {
		var ep int64
		var n, ok, failed int
		if err := week.Scan(&ep, &n, &ok, &failed); err != nil {
			_ = week.Close()
			return nil, err
		}
		if it := stats[ep]; it != nil {
			it.Deliveries7d = n
			if ok+failed > 0 {
				rate := float64(ok) / float64(ok+failed)
				it.SuccessRate = &rate
			}
		}
	}
	_ = week.Close()
	last, err := c.DB.Query(`SELECT endpoint_id,MAX(created_at) FROM deliveries WHERE tenant_id=? GROUP BY endpoint_id`, c.Tenant())
	if err != nil {
		return nil, err
	}
	for last.Next() {
		var ep int64
		var at string
		if err := last.Scan(&ep, &at); err != nil {
			_ = last.Close()
			return nil, err
		}
		if it := stats[ep]; it != nil {
			it.LastDeliveryAt = moment(at)
		}
	}
	_ = last.Close()
	return items, nil
}

func (c *Ctx) loadEndpoint(id int64) (*endpointItem, error) {
	items, err := c.endpointItems(id)
	if err != nil {
		return nil, err
	}
	if len(items) == 0 {
		return nil, c.NotFound()
	}
	return &items[0], nil
}

// listEndpoints: GET T/webhooks (webhook.read).
func listEndpoints(c *Ctx) (any, error) {
	items, err := c.endpointItems(0)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "limit": maxEndpoints, "behaviours": simBehaviours}, nil
}

// getEndpoint: GET T/webhooks/{id} (webhook.read): the endpoint and its trail. Never the secret.
func getEndpoint(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	it, err := c.loadEndpoint(id)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT id,at,user_name,action,summary FROM klar_audit WHERE entity='webhookEndpoint' AND entity_id=? AND tenant_id=? ORDER BY at DESC,id DESC LIMIT 30`, id, c.Tenant())
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	trail := []keyEvent{}
	for rows.Next() {
		var e keyEvent
		var at string
		if err := rows.Scan(&e.ID, &at, &e.Actor, &e.Action, &e.Summary); err != nil {
			return nil, err
		}
		e.At = moment(at)
		trail = append(trail, e)
	}
	return map[string]any{"endpoint": it, "trail": trail}, rows.Err()
}

type healthDay struct {
	Day       string `json:"day"`
	Delivered int    `json:"delivered"`
	Failed    int    `json:"failed"`
	Waiting   int    `json:"waiting"`
}

// endpointHealth: GET T/webhooks/{id}/health (webhook.read): the outcome of the deliveries made
// each of the last 14 days (UTC), oldest first.
func endpointHealth(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if _, err := c.loadEndpoint(id); err != nil {
		return nil, err
	}
	today := c.Now().UTC().Truncate(24 * time.Hour)
	days := make([]healthDay, 14)
	index := map[string]int{}
	for i := range days {
		d := today.AddDate(0, 0, i-13).Format("2006-01-02")
		days[i].Day, index[d] = d, i
	}
	rows, err := c.DB.Query(`SELECT substr(created_at,1,10),status,COUNT(*) FROM deliveries WHERE endpoint_id=? AND tenant_id=? AND created_at>=? GROUP BY 1,2`,
		id, c.Tenant(), stamp(today.AddDate(0, 0, -13)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var day, status string
		var n int
		if err := rows.Scan(&day, &status, &n); err != nil {
			return nil, err
		}
		i, ok := index[day]
		if !ok {
			continue
		}
		switch status {
		case "delivered":
			days[i].Delivered += n
		case "failed":
			days[i].Failed += n
		default:
			days[i].Waiting += n
		}
	}
	return map[string]any{"days": days}, rows.Err()
}

type endpointInput struct {
	URL          string   `json:"url"`
	Description  string   `json:"description"`
	EventTypes   []string `json:"eventTypes"`
	SimBehaviour string   `json:"simBehaviour"`
	Version      int      `json:"version"`
}

// check validates an input and answers the stored values: the URL, the types text, the behaviour.
func (c *Ctx) checkEndpoint(in endpointInput, except int64, creating bool) (u, types, behaviour string, err error) {
	v := c.Fields()
	u = strings.TrimSpace(in.URL)
	parsed, perr := url.Parse(u)
	switch {
	case utf8.RuneCountInString(u) < 1 || utf8.RuneCountInString(u) > 500:
		v.Add("url", "Enter an address of at most 500 characters.", "Skriv inn en adresse på høyst 500 tegn.")
	case perr != nil || parsed.Host == "" || !(strings.HasPrefix(u, "https://") || strings.HasPrefix(u, "http://localhost")):
		v.Add("url", "The address must start with https:// (or http://localhost).", "Adressen må starte med https:// (eller http://localhost).")
	default:
		var n int
		if err = c.DB.QueryRow(`SELECT COUNT(*) FROM webhook_endpoints WHERE tenant_id=? AND url=? COLLATE NOCASE AND id<>?`, c.Tenant(), u, except).Scan(&n); err != nil {
			return
		}
		if n > 0 {
			v.Add("url", "Another endpoint already has this address.", "Et annet endepunkt har allerede denne adressen.")
		}
	}
	if utf8.RuneCountInString(in.Description) > 200 {
		v.Add("description", "Use at most 200 characters.", "Bruk høyst 200 tegn.")
	}
	chosen := map[string]bool{}
	all := false
	for _, t := range in.EventTypes {
		if t == "*" {
			all = true
			continue
		}
		var n int
		if err = c.DB.QueryRow(`SELECT COUNT(*) FROM event_types WHERE key=?`, t).Scan(&n); err != nil {
			return
		}
		if n == 0 {
			v.Add("eventTypes", "Choose event types from the list.", "Velg hendelsestyper fra listen.")
			break
		}
		chosen[t] = true
	}
	switch {
	case all:
		types = "*"
	case len(chosen) == 0:
		v.Add("eventTypes", "Choose at least one event type.", "Velg minst én hendelsestype.")
	default:
		list := []string{}
		for _, t := range eventTypeSeeds {
			if chosen[t.key] {
				list = append(list, t.key)
			}
		}
		types = strings.Join(list, ",")
	}
	behaviour = in.SimBehaviour
	if behaviour == "" && creating {
		behaviour = "healthy"
	}
	okB := false
	for _, b := range simBehaviours {
		okB = okB || b == behaviour
	}
	if !okB && (behaviour != "" || creating) {
		v.Add("simBehaviour", "Choose how the simulated receiver answers.", "Velg hvordan den simulerte mottakeren svarer.")
	}
	err = v.Err()
	return
}

func (c *Ctx) newSigningSecret() (string, error) {
	tail, err := randomText(c.s.random, 32)
	return "whsec_" + tail, err
}

// createEndpoint: POST T/webhooks (webhook.manage). The answer carries the signing secret, once.
func createEndpoint(c *Ctx) (any, error) {
	var in endpointInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	u, types, behaviour, err := c.checkEndpoint(in, 0, true)
	if err != nil {
		return nil, err
	}
	var n int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM webhook_endpoints WHERE tenant_id=?`, c.Tenant()).Scan(&n); err != nil {
		return nil, err
	}
	if n >= maxEndpoints {
		return nil, c.Fail(409, "tooManyEndpoints", "An organisation can have 20 endpoints. Delete one first.", "En organisasjon kan ha 20 endepunkter. Slett ett først.")
	}
	secret, err := c.newSigningSecret()
	if err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO webhook_endpoints(tenant_id,url,description,event_types,status,secret,secret_last4,sim_behaviour,created_at) VALUES(?,?,?,?,'enabled',?,?,?,?)`,
		c.Tenant(), u, strings.TrimSpace(in.Description), types, secret, secret[len(secret)-4:], behaviour, stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.audit("webhook.create", "webhookEndpoint", id, c.User.Name+" created the endpoint "+hostOf(u), nil); err != nil {
		return nil, err
	}
	it, err := c.loadEndpoint(id)
	if err != nil {
		return nil, err
	}
	c.Status = 201
	c.NoReplay() // the secret is shown once: a repeated request is a 409 alreadyDone
	return map[string]any{"endpoint": it, "secret": secret}, nil
}

// putEndpoint: PUT T/webhooks/{id} (webhook.manage). The update carries the version read.
func putEndpoint(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadEndpoint(id)
	if err != nil {
		return nil, err
	}
	var in endpointInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	u, types, behaviour, err := c.checkEndpoint(in, id, false)
	if err != nil {
		return nil, err
	}
	if behaviour == "" {
		behaviour = old.SimBehaviour
	}
	res, err := c.DB.Exec(`UPDATE webhook_endpoints SET url=?,description=?,event_types=?,sim_behaviour=?,version=version+1 WHERE id=? AND tenant_id=? AND version=?`,
		u, strings.TrimSpace(in.Description), types, behaviour, id, c.Tenant(), in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: old,
			Message: c.Say("Someone else changed this endpoint. Compare and choose.", "Noen andre har endret endepunktet. Sammenlign og velg.")}
	}
	if err := c.audit("webhook.update", "webhookEndpoint", id, c.User.Name+" changed the endpoint "+hostOf(u), changes(
		change{Field: "url", From: old.URL, To: u},
		change{Field: "eventTypes", From: strings.Join(old.EventTypes, ","), To: types},
		change{Field: "simBehaviour", From: old.SimBehaviour, To: behaviour})); err != nil {
		return nil, err
	}
	return c.loadEndpoint(id)
}

// deleteEndpoint: DELETE T/webhooks/{id} (webhook.manage): the endpoint, its deliveries and attempts.
func deleteEndpoint(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadEndpoint(id)
	if err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`DELETE FROM delivery_attempts WHERE delivery_id IN (SELECT id FROM deliveries WHERE endpoint_id=?)`, id); err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`DELETE FROM deliveries WHERE endpoint_id=?`, id); err != nil {
		return nil, err
	}
	if _, err := c.DB.Exec(`DELETE FROM webhook_endpoints WHERE id=? AND tenant_id=?`, id, c.Tenant()); err != nil {
		return nil, err
	}
	if err := c.audit("webhook.delete", "webhookEndpoint", id, c.User.Name+" deleted the endpoint "+old.Host, nil); err != nil {
		return nil, err
	}
	return map[string]any{"deleted": id}, nil
}

func setEndpointStatus(c *Ctx, status string) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadEndpoint(id)
	if err != nil {
		return nil, err
	}
	if old.Status == status {
		return nil, c.Fail(409, "invalidTransition", "The endpoint is already "+status+".", "Endepunktet er allerede "+map[string]string{"enabled": "slått på", "disabled": "slått av"}[status]+".")
	}
	reason := ""
	if status == "disabled" {
		reason = "manual"
	}
	if _, err := c.DB.Exec(`UPDATE webhook_endpoints SET status=?,disabled_reason=?,version=version+1 WHERE id=? AND tenant_id=?`, status, reason, id, c.Tenant()); err != nil {
		return nil, err
	}
	verb := map[string]string{"enabled": "enabled", "disabled": "disabled"}[status]
	if err := c.audit("webhook."+strings.TrimSuffix(verb, "d"), "webhookEndpoint", id, c.User.Name+" "+verb+" the endpoint "+old.Host, nil); err != nil {
		return nil, err
	}
	return c.loadEndpoint(id)
}

func enableEndpoint(c *Ctx) (any, error)       { return setEndpointStatus(c, "enabled") }
func disableEndpointRoute(c *Ctx) (any, error) { return setEndpointStatus(c, "disabled") }

// rollSecret: POST T/webhooks/{id}/roll-secret (webhook.secret). The old secret keeps signing
// next to the new one for 0 or 24 hours.
func rollSecret(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if _, err := c.loadEndpoint(id); err != nil {
		return nil, err
	}
	var in struct {
		OverlapHours int `json:"overlapHours"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.OverlapHours != 0 && in.OverlapHours != 24 {
		return nil, c.Invalid("overlapHours", "Choose 0 or 24 hours.", "Velg 0 eller 24 timer.")
	}
	secret, err := c.newSigningSecret()
	if err != nil {
		return nil, err
	}
	var until any
	if in.OverlapHours > 0 {
		until = stamp(c.Now().Add(time.Duration(in.OverlapHours) * time.Hour))
	}
	if _, err := c.DB.Exec(`UPDATE webhook_endpoints SET old_secret=CASE WHEN ?>0 THEN secret ELSE '' END,old_secret_until=?,secret=?,secret_last4=?,version=version+1 WHERE id=? AND tenant_id=?`,
		in.OverlapHours, until, secret, secret[len(secret)-4:], id, c.Tenant()); err != nil {
		return nil, err
	}
	if err := c.audit("webhook.rollSecret", "webhookEndpoint", id, c.User.Name+" rolled the signing secret of an endpoint", nil); err != nil {
		return nil, err
	}
	it, err := c.loadEndpoint(id)
	if err != nil {
		return nil, err
	}
	c.NoReplay() // the secret is shown once: a repeated request is a 409 alreadyDone
	return map[string]any{"endpoint": it, "secret": secret}, nil
}

// testEndpoint: POST T/webhooks/{id}/test (webhook.manage): an event of a subscribed type with
// the type's example payload, and one attempt now, inside the request.
func testEndpoint(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	ep, err := c.loadEndpoint(id)
	if err != nil {
		return nil, err
	}
	var in struct {
		Type string `json:"type"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var example string
	err = c.DB.QueryRow(`SELECT example FROM event_types WHERE key=?`, in.Type).Scan(&example)
	if err == sql.ErrNoRows || err == nil && !subscribes(strings.Join(ep.EventTypes, ","), in.Type) {
		return nil, c.Invalid("type", "Choose one of the endpoint's event types.", "Velg en av endepunktets hendelsestyper.")
	}
	if err != nil {
		return nil, err
	}
	rng := requestRand()
	evt, ids, err := createEvent(c.DB, c.Now(), c.Tenant(), in.Type, example, id, rng)
	if err != nil || len(ids) != 1 {
		return nil, err
	}
	att, err := runAttempt(c.DB, ids[0], c.Now(), rng, "manual")
	if err != nil {
		return nil, err
	}
	var pub, evtPub string
	if err := c.DB.QueryRow(`SELECT d.public_id,e.public_id FROM deliveries d JOIN events e ON e.id=d.event_id WHERE d.id=?`, ids[0]).Scan(&pub, &evtPub); err != nil {
		return nil, err
	}
	if err := c.audit("webhook.test", "webhookEndpoint", id, c.User.Name+" sent the test event "+in.Type+" to "+ep.Host, nil); err != nil {
		return nil, err
	}
	return map[string]any{"eventId": evt, "eventPublicId": evtPub, "deliveryId": ids[0], "deliveryPublicId": pub, "attempt": att}, nil
}

// listEventTypes: GET /api/event-types (any signed-in person).
func listEventTypes(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT key,grp,description,example FROM event_types ORDER BY rowid`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var key, grp, desc, example string
		if err := rows.Scan(&key, &grp, &desc, &example); err != nil {
			return nil, err
		}
		items = append(items, map[string]any{"key": key, "group": grp, "description": desc, "example": json.RawMessage(example)})
	}
	return map[string]any{"items": items}, rows.Err()
}
