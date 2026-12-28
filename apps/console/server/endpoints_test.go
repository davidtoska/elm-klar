package main

import (
	"bytes"
	"fmt"
	"math/rand/v2"
	"strings"
	"testing"
	"time"
)

func hookPath(ts *testServer, suffix string) string {
	return fmt.Sprintf("/api/tenants/%d/webhooks%s", ts.tenantID("nordlys"), suffix)
}

func (ts *testServer) endpointLike(host string) int64 {
	return ts.one(`SELECT id FROM webhook_endpoints WHERE tenant_id=? AND url LIKE ?`, ts.tenantID("nordlys"), "%"+host+"%")
}

func hookBody(url string, types ...string) map[string]any {
	return map[string]any{"url": url, "description": "Test", "eventTypes": types, "simBehaviour": "healthy"}
}

// inTx runs f on one transaction of the test database.
func (ts *testServer) inTx(f func(db DB) error) {
	ts.t.Helper()
	tx, err := ts.store.db.Begin()
	if err != nil {
		ts.t.Fatal(err)
	}
	if err := f(tx); err != nil {
		_ = tx.Rollback()
		ts.t.Fatal(err)
	}
	if err := tx.Commit(); err != nil {
		ts.t.Fatal(err)
	}
}

func TestEndpointRules(t *testing.T) {
	ts := newTestServer(t)
	ts.srv.random = bytes.NewReader(bytes.Repeat([]byte{7, 99, 130, 200, 31}, 400))
	kari := ts.as("kari@nordlys.example")
	list := kari.get(hookPath(ts, ""))
	if list.code != 200 || len(list.items(t)) != 6 {
		t.Fatalf("list: %d %s", list.code, list.body)
	}
	var off map[string]any
	for _, it := range list.items(t) {
		if it["status"] == "disabled" {
			off = it
		}
	}
	if off == nil || off["disabledReason"] != "failures" || off["simBehaviour"] != "healthy" {
		t.Errorf("the disabled endpoint: %v", off)
	}
	for _, bad := range []struct {
		field string
		body  map[string]any
	}{
		{"url", hookBody("http://example.test/hook", "invoice.paid")},
		{"url", hookBody("not a url", "invoice.paid")},
		{"url", hookBody("https://hooks.nordlys.example/console", "invoice.paid")},
		{"eventTypes", hookBody("https://new.nordlys.example/a")},
		{"eventTypes", hookBody("https://new.nordlys.example/a", "no.such.type")},
		{"simBehaviour", map[string]any{"url": "https://new.nordlys.example/a", "eventTypes": []string{"*"}, "simBehaviour": "angry"}},
		{"url", hookBody("https://"+strings.Repeat("a", 500)+".example/x", "*")},
	} {
		r := kari.send("POST", hookPath(ts, ""), bad.body)
		if r.code != 422 || r.obj(t)["fields"].(map[string]any)[bad.field] == nil {
			t.Errorf("%v: %d %s", bad.body, r.code, r.body)
		}
	}
	// a localhost address is allowed; the secret is shown once and is stored only on the endpoint
	r := kari.send("POST", hookPath(ts, ""), hookBody("http://localhost:9100/in", "invoice.paid", "document.created"), "Idempotency-Key", "ep-1")
	if r.code != 201 {
		t.Fatalf("create: %d %s", r.code, r.body)
	}
	out := r.obj(t)
	secret := out["secret"].(string)
	ep := out["endpoint"].(map[string]any)
	if !strings.HasPrefix(secret, "whsec_") || len(secret) != 38 || secret[len(secret)-4:] != ep["secretLast4"] {
		t.Errorf("secret %q, endpoint %v", secret, ep)
	}
	if got := fmt.Sprint(ep["eventTypes"]); got != "[document.created invoice.paid]" {
		t.Errorf("types %s", got)
	}
	id := int64(ep["id"].(float64))
	for _, p := range []string{"", fmt.Sprintf("/%d", id), fmt.Sprintf("/%d/health", id)} {
		if res := kari.get(hookPath(ts, p)); res.code != 200 || bytes.Contains(res.body, []byte(secret)) {
			t.Errorf("GET %s: %d, secret in answer: %v", p, res.code, bytes.Contains(res.body, []byte(secret)))
		}
	}
	if again := kari.send("POST", hookPath(ts, ""), hookBody("http://localhost:9100/in", "invoice.paid", "document.created"), "Idempotency-Key", "ep-1"); again.code != 409 || again.obj(t)["code"] != "alreadyDone" || bytes.Contains(again.body, []byte(secret)) {
		t.Errorf("replay: %d %s", again.code, again.body)
	}
	if hits := ts.everyText(secret); len(hits) != 1 || hits[0] != "webhook_endpoints.secret" {
		t.Errorf("the secret is stored in %v", hits)
	}
	// an update carries the version; a stale one is a conflict
	put := map[string]any{"url": "http://localhost:9100/in2", "description": "x", "eventTypes": []string{"*"}, "version": 1}
	if r := kari.send("PUT", hookPath(ts, fmt.Sprintf("/%d", id)), put); r.code != 200 || r.obj(t)["version"].(float64) != 2 || r.obj(t)["simBehaviour"] != "healthy" {
		t.Errorf("put: %d %s", r.code, r.body)
	}
	if r := kari.send("PUT", hookPath(ts, fmt.Sprintf("/%d", id)), put); r.code != 409 || r.obj(t)["code"] != "conflict" {
		t.Errorf("stale put: %d %s", r.code, r.body)
	}
	// disable, a repeat that changes nothing, enable
	if r := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/disable", id)), nil); r.code != 200 || r.obj(t)["status"] != "disabled" || r.obj(t)["disabledReason"] != "manual" {
		t.Errorf("disable: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/disable", id)), nil); r.code != 200 || r.obj(t)["status"] != "disabled" {
		t.Errorf("disable twice: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/enable", id)), nil); r.code != 200 || r.obj(t)["status"] != "enabled" {
		t.Errorf("enable: %d %s", r.code, r.body)
	}
	// Ola (Integrations) manages endpoints but may not roll a secret; Kari rolls with an overlap
	ola := ts.as("ola@nordlys.example")
	if r := ola.send("POST", hookPath(ts, fmt.Sprintf("/%d/roll-secret", id)), map[string]any{"overlapHours": 0}); r.code != 403 {
		t.Errorf("Ola rolling: %d", r.code)
	}
	if r := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/roll-secret", id)), map[string]any{"overlapHours": 5}); r.code != 422 {
		t.Errorf("overlap 5: %d", r.code)
	}
	rolled := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/roll-secret", id)), map[string]any{"overlapHours": 24}, "Idempotency-Key", "roll-1")
	if rolled.code != 200 || rolled.obj(t)["secret"] == secret || rolled.obj(t)["endpoint"].(map[string]any)["oldSecretUntil"] == nil {
		t.Errorf("roll: %d %s", rolled.code, rolled.body)
	}
	if again := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/roll-secret", id)), map[string]any{"overlapHours": 24}, "Idempotency-Key", "roll-1"); again.code != 409 || again.obj(t)["code"] != "alreadyDone" {
		t.Errorf("rolled again with the same key: %d %s", again.code, again.body)
	}
	// at most 20 endpoints
	for i := 0; i < 20; i++ {
		res := kari.send("POST", hookPath(ts, ""), hookBody(fmt.Sprintf("https://n%d.nordlys.example/in", i), "*"))
		if i < 13 && res.code != 201 || i >= 13 && res.code != 409 || i == 13 && res.obj(t)["code"] != "tooManyEndpoints" {
			t.Fatalf("endpoint %d: %d %s", i, res.code, res.body)
		}
	}
	// delete takes its deliveries with it
	big := ts.endpointLike("erp.nordlys")
	if r := kari.send("DELETE", hookPath(ts, fmt.Sprintf("/%d", big)), nil); r.code != 200 {
		t.Errorf("delete: %d %s", r.code, r.body)
	}
	if n := ts.one(`SELECT COUNT(*) FROM deliveries WHERE endpoint_id=?`, big); n != 0 {
		t.Errorf("%d deliveries left", n)
	}
	if r := kari.get(hookPath(ts, fmt.Sprintf("/%d", big))); r.code != 404 {
		t.Errorf("deleted endpoint: %d", r.code)
	}
	et := kari.get("/api/event-types")
	if et.code != 200 || len(et.items(t)) != 18 {
		t.Errorf("event types: %d %s", et.code, et.body)
	}
}

func TestSignatureVerifies(t *testing.T) {
	ts := newTestServer(t)
	var secret, header, body string
	var evt, typ, created, payload string
	err := ts.store.db.QueryRow(`SELECT e.secret,a.signature,ev.public_id,ev.type,ev.created_at,ev.payload FROM delivery_attempts a
JOIN deliveries d ON d.id=a.delivery_id JOIN webhook_endpoints e ON e.id=d.endpoint_id JOIN events ev ON ev.id=d.event_id ORDER BY a.id LIMIT 1 OFFSET 17`).
		Scan(&secret, &header, &evt, &typ, &created, &payload)
	if err != nil {
		t.Fatal(err)
	}
	at, _ := time.Parse(time.RFC3339, created)
	body = eventBody(evt, typ, at, payload)
	if !verifySignature(header, secret, body) {
		t.Errorf("seeded signature does not verify: %s", header)
	}
	if verifySignature(header, secret+"x", body) || verifySignature(header, secret, body+" ") {
		t.Error("a wrong secret or body verified")
	}
	// while an old secret is valid the header has two v1 values and both secrets verify
	kari := ts.as("kari@nordlys.example")
	id := ts.endpointLike("hooks.nordlys.example/console")
	var oldSecret string
	_ = ts.store.db.QueryRow(`SELECT secret FROM webhook_endpoints WHERE id=?`, id).Scan(&oldSecret)
	if r := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/roll-secret", id)), map[string]any{"overlapHours": 24}); r.code != 200 {
		t.Fatalf("roll: %d %s", r.code, r.body)
	}
	r := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/test", id)), map[string]any{"type": "invoice.paid"})
	if r.code != 200 {
		t.Fatalf("test: %d %s", r.code, r.body)
	}
	var newSecret string
	_ = ts.store.db.QueryRow(`SELECT secret FROM webhook_endpoints WHERE id=?`, id).Scan(&newSecret)
	var sig, ep, ec, pl string
	if err := ts.store.db.QueryRow(`SELECT a.signature,ev.public_id,ev.created_at,ev.payload FROM delivery_attempts a JOIN deliveries d ON d.id=a.delivery_id JOIN events ev ON ev.id=d.event_id WHERE d.id=?`,
		int64(r.obj(t)["deliveryId"].(float64))).Scan(&sig, &ep, &ec, &pl); err != nil {
		t.Fatal(err)
	}
	at, _ = time.Parse(time.RFC3339, ec)
	body = eventBody(ep, "invoice.paid", at, pl)
	if strings.Count(sig, "v1=") != 2 || !verifySignature(sig, newSecret, body) || !verifySignature(sig, oldSecret, body) {
		t.Errorf("overlap signature %s", sig)
	}
	// the overlap ends by itself
	ts.inTx(func(db DB) error { return stepOldSecrets(db, testNow.Add(25*time.Hour), nil) })
	if n := ts.one(`SELECT COUNT(*) FROM webhook_endpoints WHERE id=? AND old_secret=''`, id); n != 1 {
		t.Error("the old secret was not cleared")
	}
}

func TestTestEventUsesType(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	id := ts.endpointLike("relay.nordlys.example")
	path := hookPath(ts, fmt.Sprintf("/%d/test", id))
	if r := kari.send("POST", path, map[string]any{"type": "member.joined"}); r.code != 422 {
		t.Errorf("a type the endpoint does not subscribe to: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", path, map[string]any{"type": "nope"}); r.code != 422 {
		t.Errorf("an unknown type: %d", r.code)
	}
	events := ts.count("events")
	r := kari.send("POST", path, map[string]any{"type": "invoice.overdue"})
	if r.code != 200 {
		t.Fatalf("test: %d %s", r.code, r.body)
	}
	out := r.obj(t)
	att := out["attempt"].(map[string]any)
	if att["n"].(float64) != 1 || att["kind"] != "manual" || att["durationMs"] == nil {
		t.Errorf("attempt %v", att)
	}
	var typ, payload, example string
	var n int
	if err := ts.store.db.QueryRow(`SELECT type,payload,(SELECT COUNT(*) FROM deliveries WHERE event_id=events.id) FROM events WHERE id=?`, int64(out["eventId"].(float64))).Scan(&typ, &payload, &n); err != nil {
		t.Fatal(err)
	}
	_ = ts.store.db.QueryRow(`SELECT example FROM event_types WHERE key='invoice.overdue'`).Scan(&example)
	if typ != "invoice.overdue" || payload != example || n != 1 || ts.count("events") != events+1 {
		t.Errorf("event %s %s deliveries %d", typ, payload, n)
	}
}

func TestDeliveryBackoffAndExhaustion(t *testing.T) {
	ts := newTestServer(t)
	id := ts.endpointLike("hooks.nordlys.example/console")
	if _, err := ts.store.db.Exec(`UPDATE webhook_endpoints SET sim_behaviour='down' WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	rng := rand.New(rand.NewPCG(1, 2))
	var did int64
	ts.inTx(func(db DB) error {
		_, ids, err := createEvent(db, testNow, ts.tenantID("nordlys"), "invoice.paid", `{"a":1}`, id, rng)
		did = ids[0]
		return err
	})
	now := testNow
	want := []time.Duration{time.Minute, 5 * time.Minute, 30 * time.Minute, 2 * time.Hour, 8 * time.Hour}
	for n := 1; n <= 6; n++ {
		ts.inTx(func(db DB) error { return stepDeliverDue(db, now, rng) })
		var status string
		var attempts int
		var next *string
		if err := ts.store.db.QueryRow(`SELECT status,attempts,next_attempt_at FROM deliveries WHERE id=?`, did).Scan(&status, &attempts, &next); err != nil {
			t.Fatal(err)
		}
		if attempts != n {
			t.Fatalf("attempt %d: %d attempts", n, attempts)
		}
		if n < 6 {
			if status != "retrying" || next == nil || *next != stamp(now.Add(want[n-1])) {
				t.Fatalf("after attempt %d: %s next %v, want %s", n, status, next, stamp(now.Add(want[n-1])))
			}
			now = now.Add(want[n-1])
		} else if status != "failed" || next != nil {
			t.Fatalf("after attempt 6: %s next %v", status, next)
		}
	}
	// a seventh run does nothing, and the rows agree with the count
	ts.inTx(func(db DB) error { return stepDeliverDue(db, now.Add(24*time.Hour), rng) })
	if n := ts.one(`SELECT COUNT(*) FROM delivery_attempts WHERE delivery_id=?`, did); n != 6 {
		t.Errorf("%d attempts", n)
	}
	// a success ends the schedule
	ts.inTx(func(db DB) error {
		if _, err := db.Exec(`UPDATE webhook_endpoints SET sim_behaviour='healthy' WHERE id=?`, id); err != nil {
			return err
		}
		_, ids, err := createEvent(db, now, ts.tenantID("nordlys"), "invoice.paid", `{"a":2}`, id, rng)
		did = ids[0]
		return err
	})
	ts.inTx(func(db DB) error { return stepDeliverDue(db, now, rng) })
	var status string
	var next *string
	var delivered *string
	_ = ts.store.db.QueryRow(`SELECT status,next_attempt_at,delivered_at FROM deliveries WHERE id=?`, did).Scan(&status, &next, &delivered)
	if status != "delivered" || next != nil || delivered == nil {
		t.Errorf("healthy delivery: %s %v %v", status, next, delivered)
	}
}

func TestEndpointAutoDisable(t *testing.T) {
	ts := newTestServer(t)
	nordlys := ts.tenantID("nordlys")
	id := ts.endpointLike("relay.nordlys.example")
	if _, err := ts.store.db.Exec(`UPDATE webhook_endpoints SET sim_behaviour='down' WHERE id=?`, id); err != nil {
		t.Fatal(err)
	}
	rng := rand.New(rand.NewPCG(3, 4))
	now := testNow
	// failures for 80 hours, an event every hour: 20 attempts alone are not enough before 72 hours
	for h := 0; h < 100; h++ {
		ts.inTx(func(db DB) error {
			if _, _, err := createEvent(db, now, nordlys, "invoice.paid", `{"a":1}`, id, rng); err != nil {
				return err
			}
			return stepDeliverDue(db, now, rng)
		})
		var status string
		_ = ts.store.db.QueryRow(`SELECT status FROM webhook_endpoints WHERE id=?`, id).Scan(&status)
		if status == "disabled" {
			if now.Sub(testNow) < 72*time.Hour {
				t.Fatalf("disabled after %s", now.Sub(testNow))
			}
			break
		}
		now = now.Add(time.Hour)
	}
	var reason string
	_ = ts.store.db.QueryRow(`SELECT disabled_reason FROM webhook_endpoints WHERE id=?`, id).Scan(&reason)
	if reason != "failures" {
		t.Fatalf("reason %q after %s", reason, now.Sub(testNow))
	}
	if n := ts.one(`SELECT COUNT(*) FROM audit_full WHERE action='webhook.autoDisable' AND entity_id=? AND actor_kind='system' AND at > ?`, id, stamp(testNow)); n != 1 {
		t.Errorf("%d audit rows", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_notifications WHERE kind=? AND entity_id=?`, kindEndpointDisable, id); n == 0 {
		t.Error("no notification")
	}
	kari := ts.as("kari@nordlys.example")
	if r := kari.get("/api/notifications"); !strings.Contains(string(r.body), kindEndpointDisable) {
		t.Errorf("Kari does not see it: %s", r.body)
	}
	// a 410 disables at once
	gone := ts.endpointLike("staging.nordlys.example")
	var did int64
	ts.inTx(func(db DB) error {
		if _, err := db.Exec(`UPDATE webhook_endpoints SET sim_behaviour='gone' WHERE id=?`, gone); err != nil {
			return err
		}
		_, ids, err := createEvent(db, now, nordlys, "member.joined", `{"a":1}`, gone, rng)
		did = ids[0]
		return err
	})
	ts.inTx(func(db DB) error { _, err := runAttempt(db, did, now, rng, "auto"); return err })
	var status, why, dstatus string
	_ = ts.store.db.QueryRow(`SELECT status,disabled_reason FROM webhook_endpoints WHERE id=?`, gone).Scan(&status, &why)
	_ = ts.store.db.QueryRow(`SELECT status FROM deliveries WHERE id=?`, did).Scan(&dstatus)
	if status != "disabled" || why != "gone" || dstatus != "failed" {
		t.Errorf("410: %s %s, delivery %s", status, why, dstatus)
	}
	if r := ts.as("astrid@fjordbase.example").get("/api/dashboard/webhooks"); r.code != 200 || r.obj(t)["disabledEndpoints"].(float64) < 2 {
		t.Errorf("tile: %d %s", r.code, r.body)
	}
}

func TestSimulateWebhooks(t *testing.T) {
	ts := newTestServer(t)
	nordlys := ts.tenantID("nordlys")
	flaky := ts.endpointLike("relay.nordlys.example")
	if _, err := ts.store.db.Exec(`UPDATE webhook_endpoints SET sim_behaviour='down' WHERE id=?`, flaky); err != nil {
		t.Fatal(err)
	}
	rng := rand.New(rand.NewPCG(42, 11))
	now := testNow
	for i := 0; i < 300; i++ {
		now = now.Add(30 * time.Minute)
		ts.inTx(func(db DB) error {
			if i%3 == 0 {
				if _, _, err := createEvent(db, now, nordlys, "invoice.paid", `{"a":1}`, flaky, rng); err != nil {
					return err
				}
			}
			return simulateStep(db, now, rng)
		})
	}
	ts.checkWebhookInvariants(t)
	if n := ts.one(`SELECT COUNT(*) FROM deliveries WHERE status='failed'`); n == 0 {
		t.Error("no delivery reached failed")
	}
	if n := ts.one(`SELECT COUNT(*) FROM webhook_endpoints WHERE status='disabled' AND disabled_reason<>'manual'`); n < 2 {
		t.Errorf("%d endpoints disabled", n)
	}
}

// checkWebhookInvariants: counts agree with attempt rows, none above 6 (nobody resent), no
// delivered delivery has a next attempt, a failed one neither.
func (ts *testServer) checkWebhookInvariants(t *testing.T) {
	t.Helper()
	if n := ts.one(`SELECT COUNT(*) FROM deliveries d WHERE attempts<>(SELECT COUNT(*) FROM delivery_attempts a WHERE a.delivery_id=d.id)`); n != 0 {
		t.Errorf("%d deliveries whose count differs from their attempt rows", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM deliveries WHERE attempts>6`); n != 0 {
		t.Errorf("%d deliveries with more than 6 attempts", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM deliveries WHERE status IN ('delivered','failed') AND next_attempt_at IS NOT NULL`); n != 0 {
		t.Errorf("%d finished deliveries with a next attempt", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM deliveries d WHERE status='delivered' AND NOT EXISTS (SELECT 1 FROM delivery_attempts a WHERE a.delivery_id=d.id AND a.status_code BETWEEN 200 AND 299)`); n != 0 {
		t.Errorf("%d delivered without a success", n)
	}
}

func TestSeededDeliveriesAreConsistent(t *testing.T) {
	ts := newTestServer(t)
	ts.checkWebhookInvariants(t)
	if n := ts.one(`SELECT COUNT(*) FROM deliveries WHERE endpoint_id=(SELECT id FROM webhook_endpoints WHERE url LIKE '%hafslund%')`); n != 240 {
		t.Errorf("Hafslund's endpoint has %d deliveries", n)
	}
	if ts.count("event_types") != 18 || ts.count("webhook_endpoints") < 40 {
		t.Errorf("types %d endpoints %d", ts.count("event_types"), ts.count("webhook_endpoints"))
	}
	if n := ts.one(`SELECT COUNT(*) FROM delivery_attempts WHERE kind='auto' AND error='connection refused'`); n < 20 {
		t.Errorf("%d refused attempts", n)
	}
}
