package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"sort"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// seedHistoryRows is how many changes of tickets the audit trail starts with.
const seedHistoryRows = 240

// seedHistory writes the changes that led the newest tickets to what they are now: who took
// it, the last move and the last change of priority. Each says what it changed, lies between
// the creation of the ticket and its last change, and ends in the value the ticket has.
func seedHistory(db DB) error {
	type line struct {
		at     time.Time
		user   int64
		name   string
		ticket int64
		change klar.Change
	}
	rows, err := db.Query(`SELECT t.id,t.status,t.priority,t.created_at,t.updated_at,t.resolved_at,u.id,u.name
	  FROM tickets t JOIN users u ON u.id=t.assignee_id ORDER BY t.updated_at DESC,t.id DESC LIMIT ?`, seedHistoryRows)
	if err != nil {
		return err
	}
	var lines []line
	for rows.Next() {
		var id, user int64
		var status, priority, created, updated, name string
		var resolved sql.NullString
		if err = rows.Scan(&id, &status, &priority, &created, &updated, &resolved, &user, &name); err != nil {
			rows.Close()
			return err
		}
		start, end := parseStamp(created), parseStamp(updated)
		if resolved.Valid && resolved.String != "" {
			end = parseStamp(resolved.String)
		}
		span := end.Sub(start)
		if span < 4*time.Minute || len(lines) >= seedHistoryRows {
			continue
		}
		add := func(quarter int, field, from, to string) {
			at := start.Add(span / 4 * time.Duration(quarter)).Truncate(time.Second)
			lines = append(lines, line{at, user, name, id, klar.Change{Field: field, From: from, To: to}})
		}
		add(1, "assigneeId", "none", fmt.Sprint(user))
		add(2, "priority", map[string]string{"urgent": "high", "high": "normal", "normal": "low", "low": "normal"}[priority], priority)
		switch status {
		case "open":
			add(3, "status", "new", "open")
		case "pending":
			add(3, "status", "open", "pending")
		case "solved", "closed":
			add(4, "status", "open", "solved")
		}
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	sort.SliceStable(lines, func(a, b int) bool { return lines[a].at.Before(lines[b].at) })
	for _, l := range lines {
		detail, err := json.Marshal(map[string]any{"changes": []klar.Change{l.change}})
		if err != nil {
			return err
		}
		if _, err = db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail) VALUES(?,?,?,'ticket.update','ticket',?,'Ticket updated',?)`,
			stamp(l.at), l.user, l.name, l.ticket, string(detail)); err != nil {
			return err
		}
	}
	return nil
}
