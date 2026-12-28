package main

import (
	"database/sql"
	"math/rand/v2"
	"strings"
	"time"
)

// The request log of an organisation (S12): what its keys did, seven days. Reading it needs
// `apikey.read`; a row of another organisation is a 404.

type requestItem struct {
	ID         string `json:"id"`
	At         *int64 `json:"at"`
	KeyID      int64  `json:"keyId"`
	KeyName    string `json:"keyName"`
	KeyPrefix  string `json:"keyPrefix"`
	Method     string `json:"method"`
	Path       string `json:"path"`
	Status     int    `json:"status"`
	DurationMs int    `json:"durationMs"`
	ErrorCode  string `json:"errorCode"`
	IP         string `json:"ip"`
}

const requestColumns = `r.public_id,r.at,r.key_id,k.name,k.prefix,r.method,r.path,r.status,r.duration_ms,r.error_code,r.ip`
const requestFrom = `api_requests r JOIN api_keys k ON k.id=r.key_id`

func scanRequest(rows interface{ Scan(...any) error }) (requestItem, error) {
	var it requestItem
	var at string
	err := rows.Scan(&it.ID, &at, &it.KeyID, &it.KeyName, &it.KeyPrefix, &it.Method, &it.Path, &it.Status, &it.DurationMs, &it.ErrorCode, &it.IP)
	it.At = moment(at)
	return it, err
}

var statusClasses = map[string][2]int{"2xx": {200, 299}, "4xx": {400, 499}, "5xx": {500, 599}}

// listRequests: GET T/api-requests (apikey.read). Filters key, statusClass (2xx, 4xx, 5xx),
// from and to (days, UTC), q (path, address, error code, request id); sorts at, status, duration.
func listRequests(c *Ctx) (any, error) {
	l := newList(c, requestColumns, requestFrom, `r.id`, map[string]string{"at": `r.at`, "status": `r.status`, "duration": `r.duration_ms`, "path": `r.path`}, "at", "desc")
	l.Tenant = "r.tenant_id"
	l.intFilter("key", "r.key_id", "=")
	if classes := l.values("statusClass", "2xx", "4xx", "5xx"); len(classes) > 0 {
		cond, args := []string{}, []any{}
		for _, cl := range classes {
			cond, args = append(cond, "(r.status BETWEEN ? AND ?)"), append(args, statusClasses[cl][0], statusClasses[cl][1])
		}
		l.Where("("+strings.Join(cond, " OR ")+")", args...)
	}
	l.dateFilter("r.at")
	l.Search(c.Param("q"), "k.prefix", "k.name", "r.path", "r.ip", "r.error_code", "r.public_id")
	return c.page(l, func(rows *sql.Rows) (any, error) { return scanRequest(rows) })
}

// refusalBody is the JSON the caller was sent for a refused call.
func refusalBody(code string) map[string]any {
	return map[string]any{"code": code, "message": v1Refusals[code].en, "fields": map[string]string{}}
}

// getRequest: GET T/api-requests/{id} (apikey.read), the id being the public `req_` one.
func getRequest(c *Ctx) (any, error) {
	it, err := scanRequest(c.DB.QueryRow(`SELECT `+requestColumns+` FROM `+requestFrom+` WHERE r.public_id=? AND r.tenant_id=?`, c.R.PathValue("id"), c.Tenant()))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	var body any = map[string]any{"ok": true}
	if it.ErrorCode != "" {
		body = refusalBody(it.ErrorCode)
	}
	return map[string]any{
		"request": it,
		"explain": it.ErrorCode,
		"json": map[string]any{
			"request":  map[string]any{"method": it.Method, "path": it.Path, "ip": it.IP, "key": it.KeyPrefix},
			"response": map[string]any{"status": it.Status, "durationMs": it.DurationMs, "body": body},
		},
	}, nil
}

type dayCount struct {
	Day    string `json:"day"`
	Count  int    `json:"count"`
	Errors int    `json:"errors"`
}

// requestsPerDay is seven rows, oldest first, ending with the day of now (UTC); a day with no call has 0.
func (c *Ctx) requestsPerDay(keyID int64) ([]dayCount, error) {
	today := c.Now().UTC().Truncate(24 * time.Hour)
	first := today.AddDate(0, 0, -6)
	out := make([]dayCount, 7)
	idx := map[string]int{}
	for i := range out {
		d := first.AddDate(0, 0, i).Format("2006-01-02")
		out[i], idx[d] = dayCount{Day: d}, i
	}
	rows, err := c.DB.Query(`SELECT substr(at,1,10),COUNT(*),COALESCE(SUM(status>=400),0) FROM api_requests WHERE key_id=? AND tenant_id=? AND at>=? GROUP BY 1`, keyID, c.Tenant(), stamp(first))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var d string
		var n, e int
		if err := rows.Scan(&d, &n, &e); err != nil {
			return nil, err
		}
		if i, ok := idx[d]; ok {
			out[i].Count, out[i].Errors = n, e
		}
	}
	return out, rows.Err()
}

// requestsLast7Days counts the calls of an organisation in the last seven days.
func (c *Ctx) requestsLast7Days(tenant int64) (int, error) {
	var n int
	err := c.DB.QueryRow(`SELECT COUNT(*) FROM api_requests WHERE tenant_id=? AND at>=?`, tenant, stamp(c.Now().Add(-requestRetention))).Scan(&n)
	return n, err
}

// stepKeyExpiring tells the owners of an organisation once that a key ends within seven days.
func stepKeyExpiring(db DB, now time.Time, _ *rand.Rand) error {
	rows, err := db.Query(`SELECT k.id,k.tenant_id,k.name,k.prefix,k.expires_at FROM api_keys k
WHERE k.status='active' AND k.expires_at IS NOT NULL AND k.expires_at > ? AND k.expires_at <= ?
AND EXISTS (SELECT 1 FROM users o WHERE o.tenant_id=k.tenant_id AND o.kind='member' AND o.active=1 AND o.role_id=1)
AND NOT EXISTS (SELECT 1 FROM klar_notifications n WHERE n.kind=? AND n.entity='apiKey' AND n.entity_id=k.id) ORDER BY k.id LIMIT 100`,
		stamp(now), stamp(now.Add(7*24*time.Hour)), kindKeyExpiring)
	if err != nil {
		return err
	}
	type key struct {
		id, tenant      int64
		name, prefix, e string
	}
	var keys []key
	for rows.Next() {
		var k key
		if err := rows.Scan(&k.id, &k.tenant, &k.name, &k.prefix, &k.e); err != nil {
			_ = rows.Close()
			return err
		}
		keys = append(keys, k)
	}
	_ = rows.Close()
	for _, k := range keys {
		exp, _ := time.Parse(time.RFC3339, k.e)
		days := int(exp.Sub(now).Hours()/24) + 1
		owners, err := db.Query(`SELECT id FROM users WHERE tenant_id=? AND kind='member' AND active=1 AND role_id=? ORDER BY id`, k.tenant, ownerRoleID)
		if err != nil {
			return err
		}
		var ids []int64
		for owners.Next() {
			var id int64
			if err := owners.Scan(&id); err != nil {
				_ = owners.Close()
				return err
			}
			ids = append(ids, id)
		}
		_ = owners.Close()
		for _, id := range ids {
			if err := notify(db, now, id, kindKeyExpiring, map[string]any{"name": k.name, "prefix": k.prefix, "reason": itoa(int64(days))}, "apiKey", k.id, k.tenant); err != nil {
				return err
			}
		}
	}
	return nil
}
