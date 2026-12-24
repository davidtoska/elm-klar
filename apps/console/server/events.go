package main

import (
	"database/sql"
	"encoding/json"
	"time"
)

// The event log (E6): every event the platform emitted, with its payload and the deliveries it
// caused. Read only; both routes need delivery.read. The `events` table is S16's.

type eventItem struct {
	RowID      int64  `json:"rowId"`
	ID         string `json:"id"`
	Type       string `json:"type"`
	TenantID   int64  `json:"tenantId"`
	TenantName string `json:"tenantName"`
	CreatedAt  *int64 `json:"createdAt"`
	Deliveries int    `json:"deliveries"`
}

const eventColumns = `e.id,e.public_id,e.type,e.tenant_id,(SELECT t.name FROM tenants t WHERE t.id=e.tenant_id),e.created_at,(SELECT COUNT(*) FROM deliveries d WHERE d.event_id=e.id)`
const eventFrom = `events e`

func scanEvent(rows interface{ Scan(...any) error }) (*eventItem, error) {
	var it eventItem
	var created string
	err := rows.Scan(&it.RowID, &it.ID, &it.Type, &it.TenantID, &it.TenantName, &created, &it.Deliveries)
	it.CreatedAt = moment(created)
	return &it, err
}

// eventList: filters type (several allowed), tenant, from, to and q; newest first.
func eventList(c *Ctx) *listSpec {
	l := newList(c, eventColumns, eventFrom, `e.id`, map[string]string{"at": `e.created_at`, "type": `e.type`}, "at", "desc")
	types, _ := c.Values("type")
	l.in("e.type", types)
	l.intFilter("tenant", "e.tenant_id", "=")
	l.dateFilter("e.created_at")
	l.Search(c.Param("q"), "e.public_id", "e.type")
	return l
}

// listEvents: GET /api/events (delivery.read).
func listEvents(c *Ctx) (any, error) {
	return c.page(eventList(c), func(rows *sql.Rows) (any, error) { return scanEvent(rows) })
}

// getEvent: GET /api/events/{id} (delivery.read): the payload and the deliveries.
func getEvent(c *Ctx) (any, error) {
	it, err := scanEvent(c.DB.QueryRow(`SELECT `+eventColumns+` FROM `+eventFrom+` WHERE e.public_id=?`, c.R.PathValue("id")))
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	var payload, created string
	if err := c.DB.QueryRow(`SELECT payload,created_at FROM events WHERE id=?`, it.RowID).Scan(&payload, &created); err != nil {
		return nil, err
	}
	at, _ := time.Parse(time.RFC3339, created)
	rows, err := c.DB.Query(`SELECT d.public_id,d.endpoint_id,w.url,d.status,d.attempts,COALESCE(d.last_status_code,0),d.created_at
FROM deliveries d LEFT JOIN webhook_endpoints w ON w.id=d.endpoint_id WHERE d.event_id=? ORDER BY d.id LIMIT 200`, it.RowID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	list := []map[string]any{}
	for rows.Next() {
		var id, rawURL, status, dcreated string
		var endpoint int64
		var attempts, code int
		if err := rows.Scan(&id, &endpoint, &rawURL, &status, &attempts, &code, &dcreated); err != nil {
			return nil, err
		}
		list = append(list, map[string]any{"id": id, "endpointId": endpoint, "endpointHost": hostOf(rawURL), "status": status,
			"attempts": attempts, "statusCode": code, "createdAt": moment(dcreated)})
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return map[string]any{"event": it, "payload": json.RawMessage(payload), "body": eventBody(it.ID, it.Type, at, payload), "deliveries": list}, nil
}
