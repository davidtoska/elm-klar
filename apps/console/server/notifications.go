package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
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
	// The notice has no tenant of its own: the client reads which one it is about from the params.
	said := map[string]any{}
	for name, value := range params {
		said[name] = value
	}
	if tenantID != 0 {
		said["tenantId"] = tenantID
	}
	if err := klar.Notify(db, at, klar.Notification{Kind: kind, Params: said, Entity: entity, EntityID: entityID}, userID); err != nil {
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

// seedNotifications gives each demo user twelve notifications, four of them unread. Kari's
// include "support accessed your organisation" (section 3, S10). They are written from the oldest
// to the newest: the inbox is ordered by id. Anchor: klar_notifications.
func seedNotifications(store *Store, today time.Time) error {
	empty, err := isEmpty(store.db, "klar_notifications")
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
			for i := 11; i >= 0; i-- {
				at := today.Add(-time.Duration(3+i*7+n) * time.Hour)
				kind, params := kindInvitationAccepted, map[string]any{"name": fmt.Sprintf("Demo person %d", i+1), "email": fmt.Sprintf("demo%d@example.test", i+1)}
				if d.Kind == "member" && i%3 == 0 {
					kind, params = kindImpersonationStarted, map[string]any{"staff": "Ingrid Solberg", "reason": fmt.Sprintf("ticket %d: demo support session", 4700+i), "mode": "read", "minutes": 30}
				}
				if tid.Valid {
					params["tenantId"] = tid.Int64
				}
				if err := klar.Notify(tx, at, klar.Notification{Kind: kind, Params: params}, uid); err != nil {
					return err
				}
				if i >= 4 {
					if _, err := tx.Exec(`UPDATE klar_notifications SET read_at=? WHERE id=(SELECT MAX(id) FROM klar_notifications)`, stamp(at.Add(time.Hour))); err != nil {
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
