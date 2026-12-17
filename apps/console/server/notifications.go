package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"time"
)

// notifyKinds are the codes the client translates (COMMON 7): the server stores a kind and its
// parameters, never a sentence. impersonationStarted is written by startImpersonation;
// invitationAccepted is seed text for now.
const (
	kindImpersonationStarted = "impersonationStarted"
	kindInvitationAccepted   = "invitationAccepted"
	kindKeyExpiring          = "keyExpiring" // params name (the key) and reason (days left, as text)
)

// notify writes one notification for one user inside the caller's transaction.
func notify(db DB, at time.Time, userID int64, kind string, params map[string]any, entity string, entityID, tenantID int64) error {
	raw, err := json.Marshal(params)
	if err != nil {
		return err
	}
	var eid, tid any
	if entityID != 0 {
		eid = entityID
	}
	if tenantID != 0 {
		tid = tenantID
	}
	if _, err = db.Exec(`INSERT INTO notifications(user_id,kind,params,entity,entity_id,tenant_id,at) VALUES(?,?,?,?,?,?,?)`,
		userID, kind, string(raw), entity, eid, tid, stamp(at)); err != nil {
		return err
	}
	// The mail that goes with it is written in the same transaction (E3).
	return mailForNotification(db, at, userID, kind, params, entity, entityID, tenantID)
}

// notifyOwners tells every active Owner of a tenant.
func (c *Ctx) notifyOwners(tenantID int64, kind string, params map[string]any, entity string, entityID int64) error {
	rows, err := c.DB.Query(`SELECT id FROM users WHERE tenant_id=? AND kind='member' AND active=1 AND role_id=? ORDER BY id`, tenantID, ownerRoleID)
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
	if err := rows.Err(); err != nil {
		_ = rows.Close()
		return err
	}
	_ = rows.Close()
	for _, id := range ids {
		if err := notify(c.DB, c.Now(), id, kind, params, entity, entityID, tenantID); err != nil {
			return err
		}
	}
	return nil
}

type notificationItem struct {
	ID       int64          `json:"id"`
	Kind     string         `json:"kind"`
	Params   map[string]any `json:"params"`
	Entity   string         `json:"entity"`
	EntityID *int64         `json:"entityId"`
	TenantID *int64         `json:"tenantId"`
	At       *int64         `json:"at"`
	Unread   bool           `json:"unread"`
}

// listNotifications: GET /api/notifications, the caller's own rows, newest first (at most 100),
// with the unread count of all own rows.
func listNotifications(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT id,kind,params,entity,entity_id,tenant_id,at,read_at IS NULL FROM notifications
WHERE user_id=? ORDER BY at DESC, id DESC LIMIT 100`, c.User.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []notificationItem{}
	for rows.Next() {
		var it notificationItem
		var params, at string
		var eid, tid sql.NullInt64
		if err := rows.Scan(&it.ID, &it.Kind, &params, &it.Entity, &eid, &tid, &at, &it.Unread); err != nil {
			return nil, err
		}
		it.Params = map[string]any{}
		_ = json.Unmarshal([]byte(params), &it.Params)
		if eid.Valid {
			it.EntityID = &eid.Int64
		}
		if tid.Valid {
			it.TenantID = &tid.Int64
		}
		it.At = moment(at)
		items = append(items, it)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	var unread int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL`, c.User.ID).Scan(&unread); err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "unread": unread}, nil
}

type readBody struct {
	IDs []int64 `json:"ids"`
	All bool    `json:"all"`
}

// readNotifications: POST /api/notifications/read marks own rows read, by ids or all. Someone
// else's id changes nothing. Reading is the person's own bookkeeping and writes no audit row.
func readNotifications(c *Ctx) (any, error) {
	var in readBody
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if !in.All && len(in.IDs) == 0 {
		return nil, c.Fail(422, "validation", "Give ids or all.", "Oppgi ids eller all.")
	}
	at := stamp(c.Now())
	changed := int64(0)
	if in.All {
		res, err := c.DB.Exec(`UPDATE notifications SET read_at=? WHERE user_id=? AND read_at IS NULL`, at, c.User.ID)
		if err != nil {
			return nil, err
		}
		changed, _ = res.RowsAffected()
	} else {
		for _, id := range in.IDs {
			res, err := c.DB.Exec(`UPDATE notifications SET read_at=? WHERE id=? AND user_id=? AND read_at IS NULL`, at, id, c.User.ID)
			if err != nil {
				return nil, err
			}
			n, _ := res.RowsAffected()
			changed += n
		}
	}
	var unread int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL`, c.User.ID).Scan(&unread); err != nil {
		return nil, err
	}
	return map[string]any{"changed": changed, "unread": unread}, nil
}

// seedNotifications gives each demo user twelve notifications, four of them unread. Kari's
// include "support accessed your organisation" (section 3, S10). Anchor: notifications.
func seedNotifications(store *Store, today time.Time) error {
	empty, err := isEmpty(store.db, "notifications")
	if err != nil || !empty {
		return err
	}
	return inTx(store, func(tx *sql.Tx) error {
		for n, d := range demoAccounts {
			var uid int64
			var tid sql.NullInt64
			if err := tx.QueryRow(`SELECT id,tenant_id FROM users WHERE email=?`, d.Email).Scan(&uid, &tid); err != nil {
				return err
			}
			for i := 0; i < 12; i++ {
				at := today.Add(-time.Duration(3+i*7+n) * time.Hour)
				kind, params := kindInvitationAccepted, map[string]any{"name": fmt.Sprintf("Demo person %d", i+1), "email": fmt.Sprintf("demo%d@example.test", i+1)}
				if d.Kind == "member" && i%3 == 0 {
					kind, params = kindImpersonationStarted, map[string]any{"staff": "Ingrid Solberg", "reason": fmt.Sprintf("ticket %d: demo support session", 4700+i), "mode": "read", "minutes": 30}
				}
				row, err := tx.Exec(`INSERT INTO notifications(user_id,kind,params,entity,entity_id,tenant_id,at,read_at) VALUES(?,?,?,?,NULL,?,?,?)`,
					uid, kind, mustJSON(params), "", tid, stamp(at), nil)
				if err != nil {
					return err
				}
				if i >= 4 {
					id, _ := row.LastInsertId()
					if _, err := tx.Exec(`UPDATE notifications SET read_at=? WHERE id=?`, stamp(at.Add(time.Hour)), id); err != nil {
						return err
					}
				}
			}
		}
		return nil
	})
}

func mustJSON(v any) string {
	raw, _ := json.Marshal(v)
	return string(raw)
}
