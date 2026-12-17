package main

import (
	"database/sql"
	"errors"
)

// The guardian's inbox and the Messages tabs of a student and a guardian (S25).

// portalMessageColumns picks the guardian's language version when there is one.
const portalMessageColumns = `m.id,
	CASE WHEN gu.language='nb' AND m.subject_nb<>'' THEN m.subject_nb ELSE m.subject END,
	CASE WHEN gu.language='nb' AND m.body_nb<>'' THEN m.body_nb ELSE m.body END,
	(gu.language='nb' AND m.subject_nb<>''),
	u.name,m.sent_at,COALESCE(r.read_at,''),st.first_name||' '||st.last_name`

const portalMessageFrom = `message_recipients r JOIN messages m ON m.id=r.message_id JOIN users u ON u.id=m.sender_id
	JOIN guardians gu ON gu.id=r.guardian_id JOIN students st ON st.id=r.student_id`

func scanPortalMessage(row interface{ Scan(...any) error }, withBody bool) (map[string]any, error) {
	var id int64
	var subject, body, sender, sentAt, readAt, student string
	var norwegian bool
	if err := row.Scan(&id, &subject, &body, &norwegian, &sender, &sentAt, &readAt, &student); err != nil {
		return nil, err
	}
	out := map[string]any{"id": id, "subject": subject, "sender": sender, "sentAt": millis(sentAt), "student": student, "norwegian": norwegian}
	if readAt != "" {
		out["readAt"] = millis(readAt)
	}
	if withBody {
		out["body"] = body
	}
	return out, nil
}

func (s *Server) portalMessages(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT `+portalMessageColumns+` FROM `+portalMessageFrom+`
		WHERE r.guardian_id=? AND m.status='sent' ORDER BY m.sent_at DESC, m.id DESC LIMIT 100`, c.User.GuardianID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []map[string]any{}
	unread := 0
	for rows.Next() {
		m, err := scanPortalMessage(rows, true)
		if err != nil {
			return nil, err
		}
		if _, read := m["readAt"]; !read {
			unread++
		}
		items = append(items, m)
	}
	return map[string]any{"items": items, "total": len(items), "unread": unread}, rows.Err()
}

func (s *Server) portalMessage(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	m, err := scanPortalMessage(c.DB.QueryRow(`SELECT `+portalMessageColumns+` FROM `+portalMessageFrom+`
		WHERE r.guardian_id=? AND r.message_id=? AND m.status='sent'`, c.User.GuardianID, id), true)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	return m, err
}

// portalMessageRead marks the guardian's own copy read, once.
func (s *Server) portalMessageRead(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE message_recipients SET read_at=? WHERE message_id=? AND guardian_id=? AND read_at IS NULL`,
		formatMoment(c.Now()), id, c.User.GuardianID)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n > 0 {
		if _, err = c.DB.Exec(`UPDATE messages SET read_count=read_count+1 WHERE id=?`, id); err != nil {
			return nil, err
		}
		return map[string]any{"read": true}, nil
	}
	var found int
	if err = c.DB.QueryRow(`SELECT count(*) FROM message_recipients WHERE message_id=? AND guardian_id=?`, id, c.User.GuardianID).Scan(&found); err != nil {
		return nil, err
	}
	if found == 0 {
		return nil, c.NotFound()
	}
	return map[string]any{"read": true}, nil
}

// recipientMessages lists the messages that reached the guardians matched by `cond` (a teacher
// sees only their own messages there).
func (c *Ctx) recipientMessages(cond string, arg int64) (any, error) {
	query := `SELECT m.id,m.subject,u.name,m.sent_at,m.recipient_count,m.read_count,MAX(r.read_at IS NOT NULL)
		FROM message_recipients r JOIN messages m ON m.id=r.message_id JOIN users u ON u.id=m.sender_id
		WHERE m.status='sent' AND ` + cond
	args := []any{arg}
	if c.User.Role == roleTeacher {
		query += ` AND m.sender_id=?`
		args = append(args, c.User.ID)
	}
	items, err := rowsToList(c.DB, query+` GROUP BY m.id ORDER BY m.sent_at DESC,m.id DESC LIMIT 100`,
		[]string{"id", "subject", "sender", "sentAt", "recipientCount", "readCount", "read"}, args...)
	if err != nil {
		return nil, err
	}
	for _, it := range items {
		it["sentAt"] = millis(it["sentAt"].(string))
		it["read"] = it["read"].(int64) > 0
	}
	return map[string]any{"items": items, "total": len(items)}, nil
}

func (s *Server) studentMessages(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var group sql.NullInt64
	if err = c.DB.QueryRow(`SELECT group_id FROM students WHERE id=?`, id).Scan(&group); errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	} else if err != nil {
		return nil, err
	}
	if !c.studentFull(group, c.fullGroups()) {
		return nil, forbidden(c, "student.read")
	}
	return c.recipientMessages(`r.guardian_id IN (SELECT guardian_id FROM student_guardians WHERE student_id=?)`, id)
}

func (s *Server) guardianMessages(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	if cond, args := c.visibleGuardianCond(); cond != "" {
		var n int
		q := `SELECT count(*) FROM guardians g WHERE g.id=? AND ` + cond
		if err = c.DB.QueryRow(q, append([]any{id}, args...)...).Scan(&n); err != nil {
			return nil, err
		}
		if n == 0 {
			return nil, forbidden(c, "guardian.read")
		}
	}
	return c.recipientMessages(`r.guardian_id=?`, id)
}
