package main

import (
	"database/sql"
	"fmt"
	"time"
)

// notificationsSQL is migration 9 (S21): the bell of the staff.
const notificationsSQL = `
CREATE TABLE notifications(
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  at TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('waitingListPromotion','gradesSubmitted','gradesReturned','registerMissing','coverAssigned','paymentReceived')),
  title TEXT NOT NULL, body TEXT NOT NULL DEFAULT '', link TEXT NOT NULL DEFAULT '',
  read_at TEXT, dismissed_at TEXT);
CREATE INDEX notifications_user ON notifications(user_id, at);
`

// notify adds one row to a user's bell. A guardian has no bell (the portal home shows what is new).
func notify(db DB, at time.Time, user int64, kind, title, body, link string) error {
	_, err := db.Exec(`INSERT INTO notifications(user_id,at,kind,title,body,link) VALUES(?,?,?,?,?,?)`,
		user, formatMoment(at), kind, title, body, link)
	return err
}

// notifyRole sends the same row to every active user of a role.
func notifyRole(db DB, at time.Time, role, kind, title, body, link string) error {
	rows, err := db.Query(`SELECT id FROM users WHERE role=? AND active=1 AND name<>'System'`, role)
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err == nil {
			ids = append(ids, id)
		}
	}
	rows.Close()
	for _, id := range ids {
		if err = notify(db, at, id, kind, title, body, link); err != nil {
			return err
		}
	}
	return nil
}

func (s *Server) notificationsList(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT id,at,kind,title,body,link,read_at FROM notifications
		WHERE user_id=? AND dismissed_at IS NULL ORDER BY at DESC,id DESC LIMIT 50`, c.User.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id int64
		var at, kind, title, body, link string
		var read sql.NullString
		if err = rows.Scan(&id, &at, &kind, &title, &body, &link, &read); err != nil {
			return nil, err
		}
		items = append(items, map[string]any{"id": id, "at": at, "kind": kind, "title": c.stored(kind, title), "body": c.stored(kind, body), "link": link, "read": read.Valid})
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	var unread int
	if err = c.DB.QueryRow(`SELECT count(*) FROM notifications WHERE user_id=? AND dismissed_at IS NULL AND read_at IS NULL`, c.User.ID).Scan(&unread); err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "unread": unread}, nil
}

type notificationIn struct {
	IDs []int64 `json:"ids"` // empty means all of the user's own rows
}

func (c *Ctx) markNotifications(column string) (any, error) {
	var in notificationIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	at := formatMoment(c.Now())
	query := `UPDATE notifications SET ` + column + `=? WHERE user_id=? AND ` + column + ` IS NULL`
	args := []any{at, c.User.ID}
	if len(in.IDs) > 0 {
		query += ` AND id IN (` + placeholders(len(in.IDs)) + `)`
		for _, id := range in.IDs {
			args = append(args, id)
		}
	}
	res, err := c.DB.Exec(query, args...)
	if err != nil {
		return nil, err
	}
	n, _ := res.RowsAffected()
	return map[string]any{"changed": n}, nil
}

func (s *Server) notificationsRead(c *Ctx) (any, error) { return c.markNotifications("read_at") }
func (s *Server) notificationsDismiss(c *Ctx) (any, error) {
	return c.markNotifications("dismissed_at")
}

type remindIn struct {
	LessonIDs []int64 `json:"lessonIds"`
}

// attendanceRemind notifies the teacher (or the substitute) of each lesson whose period has started and
// whose register is not taken. The answer counts what was skipped by its reason: reminded in the last 30
// minutes, or a teacher without a user account, whom no notification can reach.
func (s *Server) attendanceRemind(c *Ctx) (any, error) {
	var in remindIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if len(in.LessonIDs) == 0 || len(in.LessonIDs) > 200 {
		return nil, c.Invalid("lessonIds", "Choose between 1 and 200 lessons.", "Velg mellom 1 og 200 timer.")
	}
	now := c.Now()
	today := schoolDate(now)
	reminded, skipped, recent, noAccount := 0, 0, 0, 0
	for _, id := range in.LessonIDs {
		var date, status, register, section string
		var startsMin int
		var remindedAt sql.NullString
		var teacher, substitute sql.NullInt64
		err := c.DB.QueryRow(`SELECT l.date,l.status,l.register_status,s.name,p.starts_min,l.reminded_at,l.teacher_id,l.substitute_id
			FROM lessons l JOIN sections s ON s.id=l.section_id JOIN periods p ON p.id=l.period_id WHERE l.id=?`, id).
			Scan(&date, &status, &register, &section, &startsMin, &remindedAt, &teacher, &substitute)
		if err == sql.ErrNoRows {
			skipped++
			continue
		}
		if err != nil {
			return nil, err
		}
		if register != "none" || status == "cancelled" || date != today || startsMin > nowMinutes(now) {
			skipped++
			continue
		}
		if remindedAt.Valid {
			if at, perr := time.Parse(time.RFC3339, remindedAt.String); perr == nil && now.Sub(at) < 30*time.Minute {
				skipped++
				recent++
				continue
			}
		}
		staff := teacher
		if substitute.Valid {
			staff = substitute
		}
		var user int64
		if !staff.Valid || c.DB.QueryRow(`SELECT id FROM users WHERE staff_id=? AND active=1`, staff.Int64).Scan(&user) != nil {
			skipped++
			noAccount++
			continue
		}
		if err = notify(c.DB, now, user, "registerMissing", "Register missing: "+section,
			fmt.Sprintf("The register of %s on %s has not been taken.", section, date), fmt.Sprintf("/attendance/lessons/%d", id)); err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`UPDATE lessons SET reminded_at=? WHERE id=?`, formatMoment(now), id); err != nil {
			return nil, err
		}
		reminded++
	}
	if reminded > 0 {
		if err := c.Audit("register.remind", "lesson", in.LessonIDs[0], "Reminded teachers about "+plural(reminded, "register", "registers"), map[string]int{"reminded": reminded, "skipped": skipped}); err != nil {
			return nil, err
		}
	}
	return map[string]any{"reminded": reminded, "skipped": skipped, "recentlyReminded": recent, "noAccount": noAccount}, nil
}
