package main

import (
	"database/sql"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// notificationsSQL is migration 9 (S21): the bell of the staff. Migration 19 moves its rows to klar_notifications.
const notificationsSQL = `
CREATE TABLE notifications(
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  at TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('waitingListPromotion','gradesSubmitted','gradesReturned','registerMissing','coverAssigned','paymentReceived')),
  title TEXT NOT NULL, body TEXT NOT NULL DEFAULT '', link TEXT NOT NULL DEFAULT '',
  read_at TEXT, dismissed_at TEXT);
CREATE INDEX notifications_user ON notifications(user_id, at);
`

// notify adds one row to a user's bell: a code and the parts of its sentence, which src/Bell.elm words in the
// language of the reader, and the record it opens. A guardian has no bell (the portal home shows what is new).
//
//	waitingListPromotion  student, section          section
//	gradesSubmitted       section                   gradeApprovals, 0
//	gradesReturned        section, note             gradebook
//	registerMissing       section, date             lesson
//	coverAssigned         section, date             lesson
//	paymentReceived       number, sum               invoice
//
// date is 2026-12-14 and sum is 1000.00 NOK. No kind has a param body: that marks a row from before migration
// 19 whose sentence was not recognised, which the client shows as it stands.
func notify(db DB, at time.Time, user int64, kind string, params map[string]any, entity string, entityID int64) error {
	return klar.Notify(db, at, klar.Notification{Kind: kind, Params: params, Entity: entity, EntityID: entityID}, user)
}

// notifyRole sends the same row to every active user of a role.
func notifyRole(db DB, at time.Time, role, kind string, params map[string]any, entity string, entityID int64) error {
	rows, err := db.Query(`SELECT id FROM users WHERE role=? AND active=1 AND name<>'System' ORDER BY id`, role)
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			break
		}
		ids = append(ids, id)
	}
	rows.Close()
	if err == nil {
		err = rows.Err()
	}
	if err != nil {
		return err
	}
	return klar.Notify(db, at, klar.Notification{Kind: kind, Params: params, Entity: entity, EntityID: entityID}, ids...)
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
		if err = notify(c.DB, now, user, "registerMissing", map[string]any{"section": section, "date": date}, "lesson", id); err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`UPDATE lessons SET reminded_at=? WHERE id=?`, formatMoment(now), id); err != nil {
			return nil, err
		}
		reminded++
	}
	if reminded == 0 {
		c.NoAudit()
	} else {
		if err := c.Audit("register.remind", "lesson", in.LessonIDs[0], "Reminded teachers about "+plural(reminded, "register", "registers"), map[string]int{"reminded": reminded, "skipped": skipped}); err != nil {
			return nil, err
		}
	}
	return map[string]any{"reminded": reminded, "skipped": skipped, "recentlyReminded": recent, "noAccount": noAccount}, nil
}
