package main

import (
	"database/sql"
	"fmt"
	"strings"
	"time"
)

// seedRequests writes the request log (section 3, S12). Anchor: api_requests. The last six days,
// heavier in working hours and on weekdays; 96 % answered 200, the rest 401, 403 and 429. Nordlys
// and Hafslund Kraftnett carry most of it so that their screens have something to read.
func seedRequests(store *Store, today time.Time, size seedSize) error {
	empty, err := isEmpty(store.db, "api_requests")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		type key struct {
			id, tenant int64
			status     string
			from, to   string // the time in which it was used, or refused
			ips        []string
			scopes     []string
			weight     int
		}
		rows, err := tx.Query(`SELECT k.id,k.tenant_id,k.status,k.ip_allowlist,k.scopes,t.slug,
CASE WHEN k.status IN ('active','rotating') THEN k.created_at ELSE COALESCE(k.revoked_at,k.expires_at) END,
CASE WHEN k.status IN ('active','rotating') THEN COALESCE(k.last_used_at,'') ELSE '9999' END
FROM api_keys k JOIN tenants t ON t.id=k.tenant_id WHERE t.status IN ('active','trial') ORDER BY k.id`)
		if err != nil {
			return err
		}
		var good, bad []key
		total := 0
		for rows.Next() {
			var k key
			var slug, ips, scopes string
			if err := rows.Scan(&k.id, &k.tenant, &k.status, &ips, &scopes, &slug, &k.from, &k.to); err != nil {
				_ = rows.Close()
				return err
			}
			k.ips, k.scopes = splitList(ips), splitList(scopes)
			switch {
			case k.status == "active" || k.status == "rotating":
				k.weight = 1
				if slug == "nordlys" {
					k.weight = 40
				} else if slug == "big-org" {
					k.weight = 6
				}
				total += k.weight
				good = append(good, k)
			default:
				bad = append(bad, k)
			}
		}
		_ = rows.Close()
		if len(good) == 0 {
			return nil
		}
		rng := areaRand(12)
		// a key that was in use then; the first of all, Nordlys's own, always was
		pick := func(at string) key {
			for try := 0; try < 40; try++ {
				n := rng.IntN(total)
				for _, k := range good {
					if n < k.weight {
						if k.from <= at && at <= k.to {
							return k
						}
						break
					}
					n -= k.weight
				}
			}
			return good[0]
		}
		ins, err := tx.Prepare(`INSERT INTO api_requests(public_id,tenant_id,key_id,at,method,path,status,duration_ms,error_code,ip) VALUES(?,?,?,?,?,?,?,?,?,?)`)
		if err != nil {
			return err
		}
		defer ins.Close()
		start := today.AddDate(0, 0, -6)
		minutes := 6*24*60 - 5 // up to the last use of the key that is always in use
		for i := 0; i < size.requests; i++ {
			// rejection sampling for the working-hour peaks: weekdays 08-17 UTC count four times a night
			var at time.Time
			for {
				at = start.Add(time.Duration(rng.IntN(minutes))*time.Minute + time.Duration(rng.IntN(60))*time.Second)
				w := 1
				if h := at.Hour(); h >= 7 && h < 17 && at.Weekday() != time.Saturday && at.Weekday() != time.Sunday {
					w = 4
				}
				if rng.IntN(4) < w {
					break
				}
			}
			k, code, status := pick(stamp(at)), "", 200
			path := "/v1/documents"
			if rng.IntN(100) < 30 {
				path = "/v1/whoami"
			}
			ip := fmt.Sprintf("203.0.113.%d", 1+rng.IntN(250))
			if len(k.ips) > 0 {
				ip, _, _ = strings.Cut(k.ips[0], "/")
			}
			switch r := rng.IntN(100); {
			case r < 2 && len(bad) > 0:
				if refused := bad[rng.IntN(len(bad))]; refused.from <= stamp(at) {
					k, status, code = refused, 401, "keyRevoked"
					if k.status == "expired" {
						code = "keyExpired"
					}
				}
			case r < 3:
				status, code = 403, "insufficientScope"
				path = "/v1/documents"
			case r < 4:
				status, code = 429, "quotaExceeded"
			}
			if path == "/v1/documents" && status == 200 && !hasScope(k.scopes, "documents.read") {
				status, code = 403, "insufficientScope"
			}
			id := "req_" + base62Of(rng.Uint64(), 12)
			if _, err := ins.Exec(id, k.tenant, k.id, stamp(at), "GET", path, status, 20+rng.IntN(240), code, ip); err != nil {
				return err
			}
		}
		return nil
	})
}

func hasScope(list []string, scope string) bool {
	for _, s := range list {
		if s == scope {
			return true
		}
	}
	return false
}

// base62Of is n base62 characters taken from a number, then padded by mixing: a seed id is
// unique by the area stream, not by chance, and the table's UNIQUE index would refuse a repeat.
func base62Of(v uint64, n int) string {
	out := make([]byte, n)
	for i := range out {
		out[i] = base62[v%62]
		v = v/62 + uint64(i+1)*0x9E3779B97F4A7C15
	}
	return string(out)
}
