package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"fmt"
	"math/rand/v2"
	"net/url"
	"strings"
	"time"
)

// F5: webhook deliveries with retries you can read. Nothing leaves the machine: `simulate` plays
// the receiver from the endpoint's sim_behaviour, and no function here opens a connection.

const (
	maxAttempts         = 6
	autoDisableAfter    = 72 * time.Hour
	autoDisableAttempts = 20
	kindEndpointDisable = "endpointDisabled" // params name (the host) and reason (failures or gone)
)

// retryDelays: after the n-th failed attempt the next one is due this long after it.
var retryDelays = []time.Duration{time.Minute, 5 * time.Minute, 30 * time.Minute, 2 * time.Hour, 8 * time.Hour}

var simBehaviours = []string{"healthy", "flaky", "slow", "down", "gone"}

// receiver is what the simulated customer server answered.
type receiver struct {
	code int // 0: no answer
	ms   int
	err  string
	body string
}

func (r receiver) ok() bool { return r.code >= 200 && r.code < 300 }

// simulate plays the receiver: healthy 200 in 60-400 ms; flaky 30 % 500; slow half time out at
// 10 000 ms; down: connection refused; gone: 410.
func simulate(behaviour string, rng *rand.Rand) receiver {
	okay := func(lo, hi int) receiver {
		return receiver{code: 200, ms: lo + rng.IntN(hi-lo+1), body: `{"received":true}`}
	}
	switch behaviour {
	case "flaky":
		if rng.IntN(100) < 30 {
			return receiver{code: 500, ms: 120 + rng.IntN(800), body: `{"error":"internal error"}`}
		}
		return okay(60, 400)
	case "slow":
		if rng.IntN(2) == 0 {
			return receiver{ms: 10000, err: "timeout after 10000 ms"}
		}
		return okay(2000, 4000)
	case "down":
		return receiver{ms: 3 + rng.IntN(30), err: "connection refused"}
	case "gone":
		return receiver{code: 410, ms: 80 + rng.IntN(200), body: `{"error":"endpoint gone"}`}
	}
	return okay(60, 400)
}

// eventBody is the JSON that is signed and sent.
func eventBody(publicID, typ string, created time.Time, payload string) string {
	return `{"id":"` + publicID + `","type":"` + typ + `","createdAt":"` + stamp(created) + `","data":` + payload + `}`
}

// sign makes `t=<unix>,v1=<hex HMAC-SHA256(secret, t + "." + body)>`, with a second v1 while an
// old secret is still valid.
func sign(secrets []string, t int64, body string) string {
	out := fmt.Sprintf("t=%d", t)
	for _, s := range secrets {
		if s == "" {
			continue
		}
		m := hmac.New(sha256.New, []byte(s))
		m.Write([]byte(fmt.Sprintf("%d.%s", t, body)))
		out += ",v1=" + hex.EncodeToString(m.Sum(nil))
	}
	return out
}

// verifySignature is what a receiver does: the header must hold a v1 that matches the secret.
func verifySignature(header, secret, body string) bool {
	parts := strings.Split(header, ",")
	var t int64
	if len(parts) < 2 || !strings.HasPrefix(parts[0], "t=") {
		return false
	}
	if _, err := fmt.Sscanf(parts[0], "t=%d", &t); err != nil {
		return false
	}
	want := sign([]string{secret}, t, body)
	want = want[strings.Index(want, ",v1=")+1:]
	for _, p := range parts[1:] {
		if hmac.Equal([]byte(p), []byte(want)) {
			return true
		}
	}
	return false
}

func newPublicID(prefix string, rng *rand.Rand) string {
	return fmt.Sprintf("%s%08x%08x%04x", prefix, rng.Uint32(), rng.Uint32(), rng.Uint32()&0xffff)
}

func requestRand() *rand.Rand { return rand.New(rand.NewPCG(rand.Uint64(), rand.Uint64())) }

// subscribes says whether an endpoint's event_types text covers a type.
func subscribes(types, typ string) bool {
	if types == "*" {
		return true
	}
	for _, t := range strings.Split(types, ",") {
		if t == typ {
			return true
		}
	}
	return false
}

func hostOf(raw string) string {
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" {
		return raw
	}
	return u.Host
}

// createEvent writes an event and one pending delivery for each enabled endpoint of the tenant
// that subscribes to its type (or only the endpoint named, even when disabled: a test event).
func createEvent(db DB, now time.Time, tenant int64, typ, payload string, only int64, rng *rand.Rand) (int64, []int64, error) {
	rows, err := db.Query(`SELECT id,event_types FROM webhook_endpoints WHERE tenant_id=? AND (status='enabled' OR id=?) AND (?=0 OR id=?) ORDER BY id`,
		tenant, only, only, only)
	if err != nil {
		return 0, nil, err
	}
	var targets []int64
	for rows.Next() {
		var id int64
		var types string
		if err := rows.Scan(&id, &types); err != nil {
			_ = rows.Close()
			return 0, nil, err
		}
		if subscribes(types, typ) {
			targets = append(targets, id)
		}
	}
	if err := rows.Err(); err != nil {
		_ = rows.Close()
		return 0, nil, err
	}
	_ = rows.Close()
	res, err := db.Exec(`INSERT INTO events(public_id,tenant_id,type,created_at,payload) VALUES(?,?,?,?,?)`,
		newPublicID("evt_", rng), tenant, typ, stamp(now), payload)
	if err != nil {
		return 0, nil, err
	}
	evt, _ := res.LastInsertId()
	var ids []int64
	for _, ep := range targets {
		res, err := db.Exec(`INSERT INTO deliveries(public_id,event_id,event_type,endpoint_id,tenant_id,status,attempts,next_attempt_at,created_at)
VALUES(?,?,?,?,?,'pending',0,?,?)`, newPublicID("dlv_", rng), evt, typ, ep, tenant, stamp(now), stamp(now))
		if err != nil {
			return 0, nil, err
		}
		id, _ := res.LastInsertId()
		ids = append(ids, id)
	}
	return evt, ids, nil
}

// attemptRow is what one attempt left behind.
type attemptRow struct {
	N          int    `json:"n"`
	Kind       string `json:"kind"`
	At         *int64 `json:"at"`
	StatusCode int    `json:"statusCode"`
	DurationMs int    `json:"durationMs"`
	Error      string `json:"error"`
	Body       string `json:"responseBody"`
	Status     string `json:"status"` // the delivery's status after it
}

// runAttempt makes one attempt of a delivery now: an automatic one takes the schedule, a manual
// one (resend, test) is added to the trail. It answers nil when an automatic attempt is not
// allowed (the endpoint is disabled).
func runAttempt(db DB, deliveryID int64, now time.Time, rng *rand.Rand, kind string) (*attemptRow, error) {
	var evtID, epID, tenant int64
	var pub, typ, status, evtPub, evtCreated, payload string
	var attempts int
	err := db.QueryRow(`SELECT d.public_id,d.event_id,d.event_type,d.endpoint_id,d.tenant_id,d.status,d.attempts,e.public_id,e.created_at,e.payload
FROM deliveries d JOIN events e ON e.id=d.event_id WHERE d.id=?`, deliveryID).
		Scan(&pub, &evtID, &typ, &epID, &tenant, &status, &attempts, &evtPub, &evtCreated, &payload)
	if err != nil {
		return nil, err
	}
	var epStatus, secret, old, behaviour, rawURL string
	var oldUntil sql.NullString
	if err := db.QueryRow(`SELECT status,secret,old_secret,old_secret_until,sim_behaviour,url FROM webhook_endpoints WHERE id=?`, epID).
		Scan(&epStatus, &secret, &old, &oldUntil, &behaviour, &rawURL); err != nil {
		return nil, err
	}
	if kind == "auto" && epStatus != "enabled" {
		return nil, nil
	}
	created, _ := time.Parse(time.RFC3339, evtCreated)
	body := eventBody(evtPub, typ, created, payload)
	secrets := []string{secret}
	if old != "" && oldUntil.Valid && oldUntil.String > stamp(now) {
		secrets = append(secrets, old)
	}
	n := attempts + 1
	signedAt := now.Unix()
	r := simulate(behaviour, rng)
	if _, err := db.Exec(`INSERT INTO delivery_attempts(delivery_id,n,kind,at,signed_at,signature,status_code,duration_ms,error,response_body) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		deliveryID, n, kind, stamp(now), signedAt, sign(secrets, signedAt, body), r.code, r.ms, r.err, r.body); err != nil {
		return nil, err
	}
	var next any
	var delivered any
	newStatus := "failed"
	switch {
	case r.ok():
		newStatus, delivered = "delivered", stamp(now)
	case r.code == 410:
	case n < maxAttempts && n <= len(retryDelays):
		newStatus = "retrying"
		next = stamp(now.Add(retryDelays[n-1]))
	}
	if kind == "manual" && !r.ok() && status == "delivered" {
		newStatus, delivered = "delivered", nil
	}
	if delivered == nil && newStatus == "delivered" {
		if _, err := db.Exec(`UPDATE deliveries SET attempts=?,last_status_code=?,last_duration_ms=? WHERE id=?`, n, r.code, r.ms, deliveryID); err != nil {
			return nil, err
		}
	} else if _, err := db.Exec(`UPDATE deliveries SET status=?,attempts=?,next_attempt_at=?,last_status_code=?,last_duration_ms=?,delivered_at=COALESCE(?,delivered_at) WHERE id=?`,
		newStatus, n, next, r.code, r.ms, delivered, deliveryID); err != nil {
		return nil, err
	}
	if !r.ok() && epStatus == "enabled" {
		if r.code == 410 {
			if err := disableEndpoint(db, epID, tenant, rawURL, "gone", now); err != nil {
				return nil, err
			}
		} else if stuck, err := failureStreak(db, epID, now); err != nil {
			return nil, err
		} else if stuck {
			if err := disableEndpoint(db, epID, tenant, rawURL, "failures", now); err != nil {
				return nil, err
			}
		}
	}
	return &attemptRow{N: n, Kind: kind, At: moment(stamp(now)), StatusCode: r.code, DurationMs: r.ms, Error: r.err, Body: r.body, Status: newStatus}, nil
}

// failureStreak: at least 20 attempts since the last success, the first of them 72 hours ago.
func failureStreak(db DB, endpoint int64, now time.Time) (bool, error) {
	var n int
	var first string
	err := db.QueryRow(`SELECT COUNT(*), COALESCE(MIN(a.at),'') FROM delivery_attempts a JOIN deliveries d ON d.id=a.delivery_id
WHERE d.endpoint_id=? AND a.at > COALESCE((SELECT MAX(b.at) FROM delivery_attempts b JOIN deliveries x ON x.id=b.delivery_id
WHERE x.endpoint_id=? AND b.status_code BETWEEN 200 AND 299),'')`, endpoint, endpoint).Scan(&n, &first)
	if err != nil {
		return false, err
	}
	return n >= autoDisableAttempts && first != "" && first <= stamp(now.Add(-autoDisableAfter)), nil
}

// disableEndpoint switches an endpoint off on the system's own account: an audit row and a
// notification to the Owners.
func disableEndpoint(db DB, id, tenant int64, rawURL, reason string, now time.Time) error {
	res, err := db.Exec(`UPDATE webhook_endpoints SET status='disabled',disabled_reason=?,version=version+1 WHERE id=? AND status='enabled'`, reason, id)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil
	}
	if err := insertAudit(db, now, systemRow(auditRow{Action: "webhook.autoDisable", Entity: "webhookEndpoint", EntityID: id, TenantID: tenant,
		Summary: "Endpoint " + hostOf(rawURL) + " was disabled automatically (" + reason + ")"}), "", "", ""); err != nil {
		return err
	}
	return notifyOwnersOf(db, now, tenant, kindEndpointDisable, map[string]any{"name": hostOf(rawURL), "reason": reason}, "webhookEndpoint", id)
}

// notifyOwnersOf tells every active Owner of a tenant, outside a request.
func notifyOwnersOf(db DB, at time.Time, tenant int64, kind string, params map[string]any, entity string, entityID int64) error {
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
		if err := notify(db, at, id, kind, params, entity, entityID, tenant); err != nil {
			return err
		}
	}
	return nil
}

// stepDeliverDue (always): the worker makes the attempts that are due, at most 100 a tick, for
// enabled endpoints of organisations that are not suspended.
func stepDeliverDue(db DB, now time.Time, rng *rand.Rand) error {
	rows, err := db.Query(`SELECT d.id FROM deliveries d JOIN webhook_endpoints e ON e.id=d.endpoint_id JOIN tenants t ON t.id=d.tenant_id
WHERE d.status IN ('pending','retrying') AND d.next_attempt_at<=? AND e.status='enabled' AND t.status IN ('trial','active')
ORDER BY d.next_attempt_at,d.id LIMIT 100`, stamp(now))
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
		if _, err := runAttempt(db, id, now, rng, "auto"); err != nil {
			return err
		}
	}
	return nil
}

// stepOldSecrets (always): an old signing secret stops working when its overlap ends.
func stepOldSecrets(db DB, now time.Time, _ *rand.Rand) error {
	_, err := db.Exec(`UPDATE webhook_endpoints SET old_secret='',old_secret_until=NULL,version=version+1 WHERE old_secret<>'' AND old_secret_until<=?`, stamp(now))
	return err
}

// stepNewEvent: something happens in an organisation that has an enabled endpoint.
func stepNewEvent(db DB, now time.Time, rng *rand.Rand) error {
	var tenant int64
	var types string
	err := db.QueryRow(`SELECT e.tenant_id,e.event_types FROM webhook_endpoints e JOIN tenants t ON t.id=e.tenant_id
WHERE e.status='enabled' AND t.status IN ('trial','active') AND e.id >= (ABS(?) % (SELECT MAX(id) FROM webhook_endpoints) + 1) ORDER BY e.id LIMIT 1`, rng.Int64()).
		Scan(&tenant, &types)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	typ := pickType(types, rng)
	var example string
	if err := db.QueryRow(`SELECT example FROM event_types WHERE key=?`, typ).Scan(&example); err != nil {
		return err
	}
	_, _, err = createEvent(db, now, tenant, typ, example, 0, rng)
	return err
}

func pickType(types string, rng *rand.Rand) string {
	if types == "*" {
		return eventTypeSeeds[rng.IntN(len(eventTypeSeeds))].key
	}
	list := strings.Split(types, ",")
	return list[rng.IntN(len(list))]
}
