package main

import (
	"bytes"
	"database/sql"
	stdcsv "encoding/csv"
	"encoding/json"
	"strconv"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// auditList is the list of the audit screen: filters and visibility are the same for the
// page and the export (rows about a ticket, a queue or a macro the person may not see stay out). A row
// about many tickets, a bulk change, has the ticket 0.
func (c *Ctx) auditList() (*klar.List, error) {
	l := &klar.List{Columns: `a.id,a.at,a.user_id,a.user_name,a.action,a.entity,a.entity_id,a.summary,a.detail`, From: `klar_audit a`, Sorts: auditSorts, Sort: "at", Desc: true, Key: "a.id"}
	l.Where(`(a.entity<>'ticket' OR a.entity_id=0 OR a.entity_id IN (SELECT t.id FROM tickets t WHERE ` + c.visibleTickets() + `))`)
	l.Where(`(a.entity<>'queue' OR a.entity_id IN (SELECT q.id FROM queues q WHERE ` + c.visibleQueues() + `))`)
	l.Where(`(a.entity<>'macro' OR a.entity_id NOT IN (SELECT m.id FROM macros m WHERE NOT ` + c.visibleMacros() + `))`)
	l.Search(c.Param("q"), "a.summary", "a.user_name", "a.action")
	if v := c.Param("entity"); v != "" {
		l.Where("a.entity=?", v)
	}
	if v := c.Param("action"); v != "" {
		klar.In(l, "a.action", csv(v))
	}
	if v := c.Param("user"); v != "" {
		n, err := parseID(v)
		if err != nil {
			return nil, c.Invalid("user", "User must be a user id.", "Bruker må være en bruker-id.")
		}
		l.Where("a.user_id=?", n)
	}
	if v := c.Param("entityId"); v != "" {
		n, err := parseID(v)
		if err != nil {
			return nil, c.Invalid("entityId", "Entity id must be a number.", "Post-id må være et tall.")
		}
		l.Where("a.entity_id=?", n)
	}
	if err := c.dateRange(l, "a.at"); err != nil {
		return nil, err
	}
	return l, nil
}

func scanAudit(rows *sql.Rows) (AuditEntry, error) {
	var e AuditEntry
	var actor sql.NullInt64
	if err := rows.Scan(&e.ID, &e.At, &actor, &e.User, &e.Action, &e.Entity, &e.EntityID, &e.Summary, &e.Detail); err != nil {
		return e, err
	}
	if actor.Valid {
		e.UserID = &actor.Int64
	}
	return e, nil
}

// exportAudit is GET /audit/export.csv: the rows of the list's filters, without paging.
func exportAudit(c *Ctx) (any, error) {
	l, err := c.auditList()
	if err != nil {
		return nil, err
	}
	var out bytes.Buffer
	w := stdcsv.NewWriter(&out)
	_ = w.Write([]string{"id", "at", "user", "action", "entity", "entityId", "summary", "changes"})
	var entries []AuditEntry
	if _, err = c.All(l, exportLimit, func(rows *sql.Rows) error {
		e, err := scanAudit(rows)
		entries = append(entries, e)
		return err
	}); err != nil {
		return nil, err
	}
	names := c.changeNames()
	for _, e := range entries {
		cells := []string{strconv.FormatInt(e.ID, 10), string(e.At), e.User, e.Action, e.Entity, strconv.FormatInt(e.EntityID, 10), e.Summary, names.text(e.Detail)}
		for i := range cells {
			cells[i] = csvCell(cells[i])
		}
		if err = w.Write(cells); err != nil {
			return nil, err
		}
	}
	w.Flush()
	return klar.File{Name: "audit.csv", Type: "text/csv; charset=utf-8", Body: out.Bytes()}, w.Error()
}

type PrintMessage struct {
	Author string `json:"author"`
	Kind   string `json:"kind"`
	Body   string `json:"body"`
	At     moment `json:"at"`
	// Files are the names of the files sent with the message.
	Files []string `json:"files"`
}

type PrintTicket struct {
	ID        int64          `json:"id"`
	Subject   string         `json:"subject"`
	Status    string         `json:"status"`
	Priority  string         `json:"priority"`
	Queue     string         `json:"queue"`
	Assignee  string         `json:"assignee"`
	Customer  string         `json:"customer"`
	Org       string         `json:"org"`
	CreatedAt moment         `json:"createdAt"`
	Messages  []PrintMessage `json:"messages"`
}

// printTicket is GET /print/ticket/{id}: the transcript a customer may be given. Internal
// notes never leave the server in it.
func printTicket(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	t, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	out := PrintTicket{ID: t.ID, Subject: t.Subject, Status: t.Status, Priority: t.Priority, Queue: t.Queue, Customer: t.Customer, Org: t.Org, CreatedAt: t.CreatedAt, Messages: []PrintMessage{}}
	if t.Assignee != nil {
		out.Assignee = *t.Assignee
	}
	rows, err := c.DB.Query(`SELECT m.author_name,m.author_kind,m.body,m.created_at,(SELECT COALESCE(json_group_array(a.name),'[]') FROM attachments a WHERE a.message_id=m.id)
	  FROM messages m WHERE m.ticket_id=? AND m.internal=0 ORDER BY m.id`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var m PrintMessage
		var files string
		if err = rows.Scan(&m.Author, &m.Kind, &m.Body, &m.At, &files); err != nil {
			return nil, err
		}
		if err = json.Unmarshal([]byte(files), &m.Files); err != nil {
			return nil, err
		}
		out.Messages = append(out.Messages, m)
	}
	return out, rows.Err()
}
