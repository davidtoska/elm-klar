package main

import (
	"database/sql"
	"encoding/json"
	"strings"
	"time"
)

// Notifications (plan section 3, S19) and the change feed. A notification is a row for one
// person; the text is made by the client from `kind`, `title` (the ticket's subject) and
// `body` (a name or a number), so it follows the reader's language. Kinds written so far:
// assigned, customerReply, slaBreached, badRating, unassigned, automation, and about an
// article reviewRequested, articlePublished, articleReturned (kb_review.go). A person may
// switch a kind off (users.notification_kinds_off, S27); notify then writes nothing for them.
var notificationKinds = []string{"assigned", "customerReply", "slaBreached", "badRating", "unassigned", "automation", "reviewRequested", "articlePublished", "articleReturned"}

// kindOff says whether the person has switched the kind off.
func kindOff(db DB, user int64, kind string) (bool, error) {
	var raw string
	if err := db.QueryRow(`SELECT notification_kinds_off FROM users WHERE id=?`, user).Scan(&raw); err != nil {
		return false, err
	}
	var off []string
	if raw != "" {
		_ = json.Unmarshal([]byte(raw), &off)
	}
	return contains(off, kind), nil
}

// notify writes one notification. It does nothing for a missing user, so a caller can pass
// a ticket's assignee as it is, and nothing for a ticket the person may not see.
func notify(db DB, now time.Time, user *int64, kind string, ticket int64, title, body string) error {
	if user == nil {
		return nil
	}
	// Nothing about a ticket the person may not know of: its subject would be a leak.
	if !maySee(db, *user, ticket) {
		return nil
	}
	if off, err := kindOff(db, *user, kind); err != nil || off {
		return err
	}
	var seq int64
	if err := db.QueryRow(`SELECT COALESCE(MAX(id),0)+1 FROM klar_audit`).Scan(&seq); err != nil {
		return err
	}
	_, err := db.Exec(`INSERT INTO notifications(user_id,kind,ticket_id,title,body,at,audit_seq) VALUES(?,?,?,?,?,?,?)`,
		*user, kind, ticket, title, body, stamp(now), seq)
	return err
}

// notifyTicket notifies the ticket's assignee (not the person who caused it).
func notifyTicket(db DB, now time.Time, ticket int64, except int64, kind, body string) error {
	var assignee sql.NullInt64
	var subject string
	if err := db.QueryRow(`SELECT assignee_id,subject FROM tickets WHERE id=?`, ticket).Scan(&assignee, &subject); err != nil {
		return err
	}
	if !assignee.Valid || assignee.Int64 == except {
		return nil
	}
	return notify(db, now, &assignee.Int64, kind, ticket, subject, body)
}

type Notification struct {
	ID       int64  `json:"id"`
	Kind     string `json:"kind"`
	TicketID *int64 `json:"ticketId"`
	// ArticleID is set on a notification about an article (S34).
	ArticleID *int64 `json:"articleId"`
	Title     string `json:"title"`
	Body      string `json:"body"`
	At        moment `json:"at"`
	Read      bool   `json:"read"`
}

// visibleNotices keeps out the notices about tickets that have moved out of the person's
// sight since: a queue that became restricted, or that the person left.
func (c *Ctx) visibleNotices() string {
	return `(ticket_id IS NULL OR EXISTS(SELECT 1 FROM tickets t WHERE t.id=ticket_id AND ` + c.visibleTickets() + `))`
}

// listNotifications is GET /notifications: my newest that I have not dismissed (30, or
// `limit` up to 100), and how many of all of mine are unread.
func listNotifications(c *Ctx) (any, error) {
	limit := int64(30)
	if raw := c.Param("limit"); raw != "" {
		n, err := parseID(raw)
		if err != nil || n < 1 || n > 100 {
			return nil, c.Invalid("limit", "Limit must be 1 to 100.", "Grensen må være fra 1 til 100.")
		}
		limit = n
	}
	rows, err := c.DB.Query(`SELECT id,kind,ticket_id,article_id,title,body,at,read_at IS NOT NULL FROM notifications
	  WHERE user_id=? AND dismissed_at IS NULL AND `+c.visibleNotices()+` ORDER BY id DESC LIMIT ?`, c.User.ID, limit)
	if err != nil {
		return nil, err
	}
	items := []Notification{}
	for rows.Next() {
		var n Notification
		var ticket sql.NullInt64
		if err = rows.Scan(&n.ID, &n.Kind, &ticket, &n.ArticleID, &n.Title, &n.Body, &n.At, &n.Read); err != nil {
			rows.Close()
			return nil, err
		}
		if ticket.Valid {
			n.TicketID = &ticket.Int64
		}
		items = append(items, n)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	var unread int
	if err = c.DB.QueryRow(`SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL AND dismissed_at IS NULL AND `+c.visibleNotices(), c.User.ID).Scan(&unread); err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "unread": unread}, nil
}

// changes is GET /changes?since=<audit id> (COMMON 1.17): the newest audit id and the kinds
// of record written after `since`. It is one indexed query, and it writes nothing. Without
// `since` (or with 0) it only says where the feed stands.
func changes(c *Ctx) (any, error) {
	var latest int64
	if err := c.DB.QueryRow(`SELECT COALESCE(MAX(id),0) FROM klar_audit`).Scan(&latest); err != nil {
		return nil, err
	}
	entities := []string{}
	var since int64
	if raw := c.Param("since"); raw != "" {
		n, err := parseID(raw)
		if err != nil || n < 0 {
			return nil, c.Invalid("since", "Since must be an audit id.", "Since må være en revisjons-id.")
		}
		since = n
	}
	if since < 1 || since >= latest {
		return map[string]any{"latest": latest, "entities": entities}, nil
	}
	rows, err := c.DB.Query(`SELECT DISTINCT entity FROM klar_audit WHERE id>? ORDER BY entity`, since)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var e string
		if err = rows.Scan(&e); err != nil {
			rows.Close()
			return nil, err
		}
		entities = append(entities, e)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	var mine int
	if err = c.DB.QueryRow(`SELECT COUNT(*) FROM notifications WHERE user_id=? AND audit_seq>?`, c.User.ID, since).Scan(&mine); err != nil {
		return nil, err
	}
	if mine > 0 {
		entities = append(entities, "notification")
	}
	return map[string]any{"latest": latest, "entities": entities}, nil
}

// markNotifications is POST /notifications/read and /notifications/dismiss: the body names
// ids (or, for read, "all": true). Only the caller's own rows change; an id that is not
// theirs is left alone and not counted, so the answer says how many rows did change.
func markNotifications(column string) handler {
	return func(c *Ctx) (any, error) {
		c.NoAudit() // what a person has read is no change of the desk
		var in struct {
			IDs []int64 `json:"ids"`
			All bool    `json:"all"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		if len(in.IDs) > 100 {
			return nil, c.Invalid("ids", "At most 100 ids at a time.", "Høyst 100 id-er om gangen.")
		}
		if len(in.IDs) == 0 && !(in.All && column == "read_at") {
			return nil, c.Invalid("ids", "Name the notifications.", "Oppgi varslene.")
		}
		query := "UPDATE notifications SET " + column + "=? WHERE user_id=? AND " + column + " IS NULL"
		args := []any{stamp(c.Now()), c.User.ID}
		if column == "read_at" {
			query += " AND dismissed_at IS NULL"
		}
		if !in.All {
			marks := strings.TrimSuffix(strings.Repeat("?,", len(in.IDs)), ",")
			query += " AND id IN (" + marks + ")"
			for _, id := range in.IDs {
				args = append(args, id)
			}
		}
		res, err := c.DB.Exec(query, args...)
		if err != nil {
			return nil, err
		}
		n, _ := res.RowsAffected()
		var unread int
		if err = c.DB.QueryRow(`SELECT COUNT(*) FROM notifications WHERE user_id=? AND read_at IS NULL AND dismissed_at IS NULL AND `+c.visibleNotices(), c.User.ID).Scan(&unread); err != nil {
			return nil, err
		}
		return map[string]any{"changed": n, "unread": unread}, nil
	}
}
