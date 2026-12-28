package main

import (
	"strconv"
	"strings"
	"unicode/utf8"
)

// Internal notes on an exception or an order (D6). Whoever may read the record reads its notes (a
// driver only on the own routes); note.write adds one, in a depot the dispatcher works in. A note
// is never changed or removed.

const notesSQL = `
CREATE TABLE notes(
  id INTEGER PRIMARY KEY, entity TEXT NOT NULL, entity_id INTEGER NOT NULL, user_id INTEGER NOT NULL REFERENCES users(id),
  reply_to INTEGER REFERENCES notes(id),
  body TEXT NOT NULL, at TEXT NOT NULL);
CREATE INDEX notes_record ON notes(entity, entity_id, id);
`

const noteMax = 2000

type noteRow struct {
	ID      int64  `json:"id"`
	ReplyTo *int64 `json:"replyTo"`
	Author  string `json:"author"`
	Body    string `json:"body"`
	At      int64  `json:"at"`
}

// noteRecord is what a note needs to know of its record. The read route asks for order.read, which
// the same roles hold as exception.read.
type noteRecord struct {
	Number   string
	Depot    int64
	Assignee *int64
}

// noteRecordOf finds the record and refuses the one the user may not read.
func (c *Ctx) noteRecordOf(entity string, id int64) (noteRecord, error) {
	var r noteRecord
	switch entity {
	case "exception":
		if !contains(permissions["exception.read"], c.u.Role) {
			return r, notFound()
		}
		e, err := c.loadException(id)
		if err != nil {
			return r, err
		}
		r = noteRecord{e.Number, e.DepotID, e.AssignedTo}
	case "order":
		o, err := c.loadOrder(id)
		if err != nil {
			return r, err
		}
		r = noteRecord{o.Number, o.DepotID, nil}
	default:
		return r, fieldProblem("entity", "Notes are kept on orders and exceptions.", "Notater finnes på ordrer og avvik.")
	}
	return r, nil
}

func (c *Ctx) notesOf(entity string, id int64) (any, error) {
	rows, err := c.db.Query("SELECT n.id,n.reply_to,u.name,n.body,n.at FROM notes n JOIN users u ON u.id=n.user_id WHERE n.entity=? AND n.entity_id=? ORDER BY n.id", entity, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []noteRow{}
	for rows.Next() {
		var n noteRow
		var at string
		if err := rows.Scan(&n.ID, &n.ReplyTo, &n.Author, &n.Body, &at); err != nil {
			return nil, err
		}
		n.At = millis(at)
		out = append(out, n)
	}
	return map[string]any{"items": out}, rows.Err()
}

// noteList is GET /api/notes?entity=order|exception&id=, the oldest first.
func (s *Server) noteList(c *Ctx) (any, error) {
	entity := c.r.URL.Query().Get("entity")
	id, _ := strconv.ParseInt(c.r.URL.Query().Get("id"), 10, 64) // 0, no record, when it is not a number
	if _, err := c.noteRecordOf(entity, id); err != nil {
		return nil, err
	}
	return c.notesOf(entity, id)
}

// noteCreate is POST /api/notes { entity, id, body, replyTo }; the answer is every note of the record. A
// note on an exception tells the person it is assigned to, unless that person wrote it.
func (s *Server) noteCreate(c *Ctx) (any, error) {
	var in struct {
		Entity  string `json:"entity"`
		ID      int64  `json:"id"`
		Body    string `json:"body"`
		ReplyTo *int64 `json:"replyTo"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	record, err := c.noteRecordOf(in.Entity, in.ID)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(record.Depot); err != nil {
		return nil, err
	}
	body := strings.TrimSpace(in.Body)
	if n := utf8.RuneCountInString(body); n == 0 || n > noteMax {
		return nil, fieldProblem("body", "Write a note of at most 2000 characters.", "Skriv et notat på høyst 2000 tegn.")
	}
	if in.ReplyTo != nil {
		var n int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM notes WHERE id=? AND entity=? AND entity_id=?", *in.ReplyTo, in.Entity, in.ID).Scan(&n); err != nil {
			return nil, err
		}
		if n == 0 {
			return nil, fieldProblem("replyTo", "That note belongs to another record.", "Det notatet hører til en annen oppføring.")
		}
	}
	if _, err := c.db.Exec("INSERT INTO notes(entity,entity_id,user_id,reply_to,body,at) VALUES(?,?,?,?,?,?)", in.Entity, in.ID, c.u.ID, in.ReplyTo, body, stamp(c.now())); err != nil {
		return nil, err
	}
	c.audit(in.Entity+".note", in.Entity, in.ID, "Added a note to "+in.Entity+" "+record.Number, nil)
	if record.Assignee != nil && *record.Assignee != c.u.ID {
		short := []rune(strings.Join(strings.Fields(body), " "))
		if len(short) > 120 {
			short = append(short[:119], '…')
		}
		if err := notifyUsers(c.db, []int64{*record.Assignee}, notifyNote, in.Entity, in.ID, map[string]any{"number": record.Number, "by": c.u.Name, "text": string(short)}, c.now()); err != nil {
			return nil, err
		}
	}
	c.Status = 201
	return c.notesOf(in.Entity, in.ID)
}
