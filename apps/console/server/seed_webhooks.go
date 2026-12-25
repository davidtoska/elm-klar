package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"strings"
	"time"
)

type eventTypeSeed struct{ key, grp, desc, example string }

// eventTypeSeeds are the 18 event types (S16): group, description and the example payload that a
// test event sends.
var eventTypeSeeds = []eventTypeSeed{
	{"document.created", "documents", "A document was created.", `{"documentId":"doc_8f3a1c","title":"Q3 report","createdBy":"kari@example.test"}`},
	{"document.updated", "documents", "A document was changed.", `{"documentId":"doc_8f3a1c","version":4,"changedBy":"ola@example.test"}`},
	{"document.deleted", "documents", "A document was deleted.", `{"documentId":"doc_8f3a1c","deletedBy":"emma@example.test"}`},
	{"document.shared", "documents", "A document was shared with someone.", `{"documentId":"doc_8f3a1c","sharedWith":"partner@example.test","access":"read"}`},
	{"export.completed", "documents", "An export finished and can be downloaded.", `{"exportId":"exp_41b7","format":"csv","rows":1840}`},
	{"member.invited", "members", "Someone was invited to the organisation.", `{"email":"nina@example.test","role":"Member"}`},
	{"member.joined", "members", "An invitation was accepted.", `{"memberId":"usr_220","email":"nina@example.test"}`},
	{"member.removed", "members", "A member was deactivated.", `{"memberId":"usr_220","reason":"left the company"}`},
	{"member.roleChanged", "members", "A member got another role.", `{"memberId":"usr_220","from":"Member","to":"Developer"}`},
	{"apikey.created", "api keys", "An API key was created.", `{"keyId":"key_17","prefix":"ck_live_AbCdEfGh","name":"Reporting"}`},
	{"apikey.rotated", "api keys", "An API key was rotated.", `{"keyId":"key_17","newKeyId":"key_18","graceHours":24}`},
	{"apikey.revoked", "api keys", "An API key was revoked.", `{"keyId":"key_17","revokedBy":"kari@example.test"}`},
	{"invoice.created", "billing", "An invoice was issued.", `{"invoiceNumber":"INV-2026-000412","totalMinor":187375,"currency":"NOK"}`},
	{"invoice.paid", "billing", "An invoice was paid.", `{"invoiceNumber":"INV-2026-000412","paidMinor":187375}`},
	{"invoice.overdue", "billing", "An invoice is past its due date.", `{"invoiceNumber":"INV-2026-000398","daysOverdue":3}`},
	{"subscription.changed", "billing", "The plan or the seats changed.", `{"plan":"growth","seats":25,"effective":"now"}`},
	{"usage.threshold", "usage", "A usage meter passed 80 or 100 percent.", `{"metric":"api_calls","percent":80}`},
	{"endpoint.disabled", "webhooks", "An endpoint was disabled.", `{"endpointId":"ep_9","reason":"failures"}`},
}

// epSeed is an endpoint while the seeder runs.
type epSeed struct {
	id, tenant int64
	url, types string
	status     string
	reason     string
	secret     string
	behaviour  string
	// a disabled endpoint: from failFrom its receiver answered as failAs, nothing was sent after
	// lastFail, and it was switched off at disabledAt.
	disabledAt, failFrom, lastFail time.Time
	failAs                         string
	created                        time.Time
}

// behaviourAt says how the receiver of ep answered an event made at created; "" when no delivery
// was made (the endpoint was not there yet, or already off).
func (e *epSeed) behaviourAt(created time.Time) string {
	if created.Before(e.created) {
		return ""
	}
	if e.disabledAt.IsZero() {
		return e.behaviour
	}
	switch {
	case created.After(e.lastFail):
		return ""
	case created.Before(e.failFrom):
		return "healthy"
	}
	return e.failAs
}

var attemptOffsets = func() []time.Duration {
	out := []time.Duration{0}
	for _, d := range retryDelays {
		out = append(out, out[len(out)-1]+d)
	}
	return out
}()

// plan makes the receivers' answers for one delivery of the given age: all attempts that fit in
// the age, and whether more are still to come.
func planDelivery(behaviour string, age time.Duration, rng *rand.Rand) (seq []receiver, more bool) {
	fail := func() receiver {
		switch rng.IntN(5) {
		case 0:
			return receiver{code: 500, ms: 120 + rng.IntN(600), body: `{"error":"internal error"}`}
		case 1:
			return receiver{code: 502, ms: 200 + rng.IntN(400), body: `{"error":"bad gateway"}`}
		case 2:
			return receiver{code: 503, ms: 90 + rng.IntN(300), body: `{"error":"service unavailable"}`}
		case 3:
			return receiver{ms: 10000, err: "timeout after 10000 ms"}
		}
		return receiver{ms: 3 + rng.IntN(30), err: "connection refused"}
	}
	good := receiver{code: 200, ms: 60 + rng.IntN(341), body: `{"received":true}`}
	switch behaviour {
	case "gone":
		seq = []receiver{{code: 410, ms: 80 + rng.IntN(200), body: `{"error":"endpoint gone"}`}}
	case "down":
		for i := 0; i < maxAttempts; i++ {
			seq = append(seq, receiver{ms: 3 + rng.IntN(30), err: "connection refused"})
		}
	default:
		first := map[string]int{"healthy": 95, "flaky": 70, "slow": 60}[behaviour]
		if rng.IntN(100) < first {
			seq = []receiver{good}
			break
		}
		if rng.IntN(100) < 65 {
			for i := 0; i < 1+rng.IntN(3); i++ {
				seq = append(seq, fail())
			}
			seq = append(seq, good)
		} else {
			for i := 0; i < maxAttempts; i++ {
				seq = append(seq, fail())
			}
		}
	}
	possible := 0
	for _, off := range attemptOffsets {
		if off <= age {
			possible++
		}
	}
	if possible < len(seq) {
		return seq[:possible], true
	}
	return seq, false
}

var urlPaths = []string{"hooks", "webhooks/console", "events", "in/console", "integrations/fjordbase"}

func seedSecret(rng *rand.Rand) string {
	b := make([]byte, 32)
	for i := range b {
		b[i] = base62[rng.IntN(62)]
	}
	return "whsec_" + string(b)
}

// emitter writes events with their deliveries and attempts through prepared statements.
type emitter struct {
	rng                  *rand.Rand
	today                time.Time
	evt, del, att, audit *sql.Stmt
	byTenant             map[int64][]*epSeed
}

// emit writes one event and, for each target, one delivery with the attempts the receiver's
// behaviour at that moment gives.
func (m *emitter) emit(tenant int64, typ string, created time.Time, targets []*epSeed) error {
	var example string
	for _, t := range eventTypeSeeds {
		if t.key == typ {
			example = t.example
		}
	}
	pub := newPublicID("evt_", m.rng)
	res, err := m.evt.Exec(pub, tenant, typ, stamp(created), example)
	if err != nil {
		return err
	}
	evt, _ := res.LastInsertId()
	body := eventBody(pub, typ, created, example)
	for _, ep := range targets {
		b := ep.behaviourAt(created)
		if b == "" || !subscribes(ep.types, typ) {
			continue
		}
		seq, more := planDelivery(b, m.today.Add(-time.Second).Sub(created), m.rng)
		at := created.Add(time.Duration(1+m.rng.IntN(4)) * time.Second)
		dpub := newPublicID("dlv_", m.rng)
		status, next := "failed", any(nil)
		var delivered any
		last := seq[len(seq)-1]
		switch {
		case more:
			status = "retrying"
			next = stamp(created.Add(attemptOffsets[len(seq)]))
		case last.ok():
			status = "delivered"
		}
		times := make([]time.Time, len(seq))
		for i := range seq {
			times[i] = at.Add(attemptOffsets[i])
			if last.ok() && i == len(seq)-1 {
				delivered = stamp(times[i])
			}
		}
		res, err := m.del.Exec(dpub, evt, typ, ep.id, tenant, status, len(seq), next, last.code, last.ms, stamp(created), delivered)
		if err != nil {
			return err
		}
		did, _ := res.LastInsertId()
		for i, r := range seq {
			kind := "auto"
			if _, err := m.att.Exec(did, i+1, kind, stamp(times[i]), times[i].Unix(), sign([]string{ep.secret}, times[i].Unix(), body), r.code, r.ms, r.err, r.body); err != nil {
				return err
			}
		}
	}
	return nil
}

// seedWebhooks writes the event types, the endpoints, the events, their deliveries and attempts
// (S16). Anchor: event_types. Every attempt carries a real signature of the endpoint's secret.
func seedWebhooks(store *Store, today time.Time, size seedSize) error {
	empty, err := isEmpty(store.db, "event_types")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		rng := areaRand(16)
		for _, t := range eventTypeSeeds {
			if _, err := tx.Exec(`INSERT INTO event_types(key,grp,description,example) VALUES(?,?,?,?)`, t.key, t.grp, t.desc, t.example); err != nil {
				return err
			}
		}
		type tenant struct {
			id, creator int64
			slug, name  string
			since       time.Time
		}
		var tenants []tenant
		rows, err := tx.Query(`SELECT t.id,t.slug,u.id,u.name,u.since FROM tenants t ` + oldest + `
WHERE t.status IN ('active','trial') ORDER BY t.id`)
		if err != nil {
			return err
		}
		for rows.Next() {
			var t tenant
			var since string
			if err := rows.Scan(&t.id, &t.slug, &t.creator, &t.name, &since); err != nil {
				_ = rows.Close()
				return err
			}
			t.since, _ = time.Parse(time.RFC3339, since)
			tenants = append(tenants, t)
		}
		_ = rows.Close()
		var eps []*epSeed
		perTenant := map[int64]int{}
		creators := map[int64]tenant{}
		add := func(t tenant, url, types, behaviour string, age int) (*epSeed, error) {
			e := &epSeed{tenant: t.id, url: url, types: types, status: "enabled", secret: seedSecret(rng), behaviour: behaviour}
			created := today.Add(-within(time.Duration(age)*24*time.Hour, today.Sub(t.since)))
			e.created = created
			res, err := tx.Exec(`INSERT INTO webhook_endpoints(tenant_id,url,description,event_types,status,secret,secret_last4,sim_behaviour,created_at) VALUES(?,?,?,?,'enabled',?,?,?,?)`,
				t.id, url, "", types, e.secret, e.secret[len(e.secret)-4:], behaviour, stamp(created))
			if err != nil {
				return nil, err
			}
			e.id, _ = res.LastInsertId()
			eps = append(eps, e)
			perTenant[t.id]++
			creators[t.id] = t
			return e, insertAudit(tx, created, auditRow{UserID: t.creator, UserName: t.name, TenantID: t.id, Action: "webhook.create", Entity: "webhookEndpoint", EntityID: e.id,
				Summary: t.name + " created the endpoint " + hostOf(url)}, "203.0.113.9", "seed", "")
		}
		disable := func(e *epSeed, reason, failAs string, ago, failDays time.Duration) error {
			e.status, e.reason, e.failAs = "disabled", reason, failAs
			e.disabledAt = today.Add(-ago)
			e.failFrom = e.disabledAt.Add(-failDays)
			e.lastFail = e.disabledAt.Add(-11 * time.Hour)
			if _, err := tx.Exec(`UPDATE webhook_endpoints SET status='disabled',disabled_reason=? WHERE id=?`, reason, e.id); err != nil {
				return err
			}
			return insertAudit(tx, e.disabledAt, systemRow(auditRow{TenantID: e.tenant, Action: "webhook.autoDisable", Entity: "webhookEndpoint", EntityID: e.id,
				Summary: "Endpoint " + hostOf(e.url) + " was disabled automatically (" + reason + ")"}), "", "", "")
		}
		day := 24 * time.Hour
		var nordlys, big tenant
		for _, t := range tenants {
			switch t.slug {
			case "nordlys":
				nordlys = t
			case "big-org":
				big = t
			}
		}
		if err := tx.QueryRow(`SELECT id,name FROM users WHERE email='ola@nordlys.example'`).Scan(&nordlys.creator, &nordlys.name); err != nil {
			return err
		}
		var bigEp *epSeed
		var flaky *epSeed
		var offEp *epSeed
		for i, a := range []struct{ host, types, behaviour string }{
			{"hooks.nordlys.example/console", "*", "healthy"},
			{"erp.nordlys.example/webhooks/documents", "document.created,document.updated,document.deleted,document.shared,export.completed", "healthy"},
			{"relay.nordlys.example/in", "invoice.created,invoice.paid,invoice.overdue,subscription.changed", "flaky"},
			{"old.nordlys.example/hook", "document.created,document.updated,member.joined,apikey.created", "healthy"},
			{"staging.nordlys.example/hooks", "member.invited,member.joined,member.removed,member.roleChanged", "healthy"},
			{"localhost:9000/dev", "*", "healthy"},
		} {
			scheme := "https://"
			if strings.HasPrefix(a.host, "localhost") {
				scheme = "http://"
			}
			e, err := add(nordlys, scheme+a.host, a.types, a.behaviour, 200-i*20)
			if err != nil {
				return err
			}
			switch i {
			case 2:
				flaky = e
			case 3:
				offEp = e
			}
		}
		_ = flaky
		if err := disable(offEp, "failures", "down", 2*day, 5*day); err != nil {
			return err
		}
		if big.id != 0 {
			bigEp, err = add(big, "https://events.hafslund-kraftnett.example/console", "*", "healthy", 300)
			if err != nil {
				return err
			}
		}
		others := make([]tenant, 0, len(tenants))
		for _, t := range tenants {
			if t.slug != "nordlys" && t.slug != "big-org" {
				others = append(others, t)
			}
		}
		var generic []*epSeed
		for len(eps) < size.endpoints && len(others) > 0 {
			t := others[rng.IntN(len(others))]
			if perTenant[t.id] >= 4 {
				continue
			}
			types := "*"
			if rng.IntN(5) > 0 {
				picked := map[string]bool{}
				for k := 0; k < 1+rng.IntN(4); k++ {
					picked[eventTypeSeeds[rng.IntN(len(eventTypeSeeds))].key] = true
				}
				list := []string{}
				for _, ts := range eventTypeSeeds {
					if picked[ts.key] {
						list = append(list, ts.key)
					}
				}
				types = strings.Join(list, ",")
			}
			behaviour := "healthy"
			switch p := rng.IntN(100); {
			case p < 6:
				behaviour = "flaky"
			case p < 8:
				behaviour = "slow"
			}
			e, err := add(t, fmt.Sprintf("https://%s.example/%s", "hooks."+t.slug, urlPaths[rng.IntN(len(urlPaths))]), types, behaviour, 10+rng.IntN(380))
			if err != nil {
				return err
			}
			generic = append(generic, e)
		}
		// three endpoints are down and one is gone (the first generic ones, so the anchors stay put)
		for i, e := range generic {
			switch i {
			case 3, 7, 11:
				e.behaviour = "down"
				if _, err := tx.Exec(`UPDATE webhook_endpoints SET sim_behaviour='down' WHERE id=?`, e.id); err != nil {
					return err
				}
			case 5:
				e.behaviour = "gone"
				if _, err := tx.Exec(`UPDATE webhook_endpoints SET sim_behaviour='gone' WHERE id=?`, e.id); err != nil {
					return err
				}
				if err := disable(e, "gone", "gone", 3*day, 5*day); err != nil {
					return err
				}
			}
		}
		m := &emitter{rng: rng, today: today, byTenant: map[int64][]*epSeed{}}
		for _, e := range eps {
			m.byTenant[e.tenant] = append(m.byTenant[e.tenant], e)
		}
		if m.evt, err = tx.Prepare(`INSERT INTO events(public_id,tenant_id,type,created_at,payload) VALUES(?,?,?,?,?)`); err != nil {
			return err
		}
		if m.del, err = tx.Prepare(`INSERT INTO deliveries(public_id,event_id,event_type,endpoint_id,tenant_id,status,attempts,next_attempt_at,last_status_code,last_duration_ms,created_at,delivered_at)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`); err != nil {
			return err
		}
		if m.att, err = tx.Prepare(`INSERT INTO delivery_attempts(delivery_id,n,kind,at,signed_at,signature,status_code,duration_ms,error,response_body) VALUES(?,?,?,?,?,?,?,?,?,?)`); err != nil {
			return err
		}
		typeOf := func(e *epSeed) string {
			if e.types == "*" {
				return eventTypeSeeds[rng.IntN(len(eventTypeSeeds))].key
			}
			list := strings.Split(e.types, ",")
			return list[rng.IntN(len(list))]
		}
		// a moment since the endpoint was made
		when := func(e *epSeed) time.Time {
			back := time.Hour + time.Duration(rng.Int64N(int64(30*day)))
			return today.Add(-within(back, today.Sub(e.created)))
		}
		n := 0
		// the anchors: Hafslund's endpoint has 240 deliveries; the disabled one has its failing run
		if bigEp != nil {
			for i := 0; i < 240; i++ {
				if err := m.emit(big.id, typeOf(bigEp), when(bigEp), []*epSeed{bigEp}); err != nil {
					return err
				}
				n++
			}
		}
		for i := 0; i < 12; i++ {
			if err := m.emit(nordlys.id, typeOf(offEp), offEp.failFrom.Add(time.Duration(i)*8*time.Hour), []*epSeed{offEp}); err != nil {
				return err
			}
			n++
		}
		for n < size.events {
			e := eps[rng.IntN(len(eps))]
			if e == bigEp {
				continue
			}
			created := when(e)
			if err := m.emit(e.tenant, typeOf(e), created, m.byTenant[e.tenant]); err != nil {
				return err
			}
			n++
		}
		for _, s := range []*sql.Stmt{m.evt, m.del, m.att} {
			_ = s.Close()
		}
		return nil
	})
}
