package main

import (
	"database/sql"
	"fmt"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
)

// The sign-in throttle: failed password attempts are counted per address and per client
// in memory, in a sliding window. A success clears the address's count.
const (
	throttleWindow   = time.Minute
	throttlePerEmail = 5
	throttlePerIP    = 30
)

type signInThrottle struct {
	mu    sync.Mutex
	fails map[string][]time.Time
}

func (t *signInThrottle) prune(key string, now time.Time) []time.Time {
	kept := t.fails[key][:0]
	for _, at := range t.fails[key] {
		if now.Sub(at) < throttleWindow {
			kept = append(kept, at)
		}
	}
	if len(kept) == 0 {
		delete(t.fails, key)
	} else {
		t.fails[key] = kept
	}
	return kept
}

// wait reports how many seconds the caller must wait, 0 when sign-in may be tried.
func (t *signInThrottle) wait(email, ip string, now time.Time) int {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.fails == nil {
		t.fails = map[string][]time.Time{}
	}
	var longest time.Duration
	for key, limit := range map[string]int{"e:" + email: throttlePerEmail, "i:" + ip: throttlePerIP} {
		list := t.prune(key, now)
		if len(list) >= limit {
			if d := throttleWindow - now.Sub(list[len(list)-limit]); d > longest {
				longest = d
			}
		}
	}
	if longest <= 0 {
		return 0
	}
	return int((longest + time.Second - 1) / time.Second)
}

func (t *signInThrottle) failed(email, ip string, now time.Time) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.fails == nil {
		t.fails = map[string][]time.Time{}
	}
	t.fails["e:"+email] = append(t.fails["e:"+email], now)
	t.fails["i:"+ip] = append(t.fails["i:"+ip], now)
}

func (t *signInThrottle) cleared(email string) {
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.fails, "e:"+email)
}

func clientIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

// throttleError is the 429 of a throttled sign-in, with the seconds to wait.
func throttleError(seconds int) error {
	return &apiProblem{code: 429, reason: "rateLimited", retryAfter: seconds,
		message: fmt.Sprintf("Too many sign-in attempts. Try again in %d seconds.", seconds)}
}

// legacyCalendarWrite is true for the legacy calendar routes that change data.
func legacyCalendarWrite(path string) bool {
	return strings.HasPrefix(path, "/calendar/v3/") || strings.HasPrefix(path, "/api/import/")
}

// auditLegacy writes the audit row of a legacy calendar write in the request's transaction.
func (a *application) auditLegacy(tx *sql.Tx, q *request, path, key string) error {
	_, err := tx.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key)
VALUES(?,?,?,?,?,?,?,?,?)`, a.clock().UnixMilli(), q.u.Email, q.u.Name, "legacy."+strings.ToLower(q.r.Method), "calendar", "",
		q.r.Method+" "+path, "{}", key)
	return err
}
