package main

import (
	"encoding/json"
	"net/http"
)

type AuditEntry struct {
	ID       int    `json:"id"`
	Actor    string `json:"actor"`
	Action   string `json:"action"`
	Record   string `json:"record"`
	Revision int    `json:"revision"`
	At       string `json:"at"`
	Summary  string `json:"summary"`
	Command  string `json:"command"`
	// H4: who, what kind of record, its number, and the fields that changed.
	ActorName string          `json:"actorName"`
	Kind      string          `json:"kind"`
	Number    string          `json:"number"`
	Detail    json.RawMessage `json:"detail"`
	Origin    string          `json:"origin"`
}

// appendAudit writes an audit row without a field diff.
func appendAudit(db DB, a Actor, command, action string, r Record, summary string) error {
	return appendAuditDetail(db, a, command, action, r, summary, nil)
}

// appendAuditDetail writes the row with `detail` = {"changes":[{field,from,to}]}.
func appendAuditDetail(db DB, a Actor, command, action string, r Record, summary string, changes []Object) error {
	name := a.Name
	if name == "" {
		_ = db.QueryRow(`SELECT name FROM memberships WHERE org=? AND actor=?`, a.Org, a.ID).Scan(&name)
	}
	var number string
	_ = db.QueryRow(`SELECT number FROM records WHERE org=? AND id=?`, r.Org, r.ID).Scan(&number)
	if changes == nil {
		changes = []Object{}
	}
	_, err := db.Exec(`INSERT INTO audit(org,actor,command,action,record,revision,at,origin,summary,actor_name,kind,number,detail) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		a.Org, a.ID, command, action, r.ID, r.Revision, now(), "human", summary, name, r.Kind, number, encoded(Object{"changes": changes}))
	return err
}

func auditEntries(db DB, org, record string, limit int) ([]AuditEntry, error) {
	where := "org=?"
	args := []any{org}
	if record != "" {
		where += " AND record=?"
		args = append(args, record)
	}
	args = append(args, limit)
	rows, e := db.Query(`SELECT id,actor,action,record,revision,at,summary,command,actor_name,kind,number,detail,origin FROM audit WHERE `+where+` ORDER BY id DESC LIMIT ?`, args...)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []AuditEntry{}
	for rows.Next() {
		var entry AuditEntry
		var detail string
		if e = rows.Scan(&entry.ID, &entry.Actor, &entry.Action, &entry.Record, &entry.Revision, &entry.At, &entry.Summary, &entry.Command, &entry.ActorName, &entry.Kind, &entry.Number, &detail, &entry.Origin); e != nil {
			return nil, e
		}
		entry.Detail = json.RawMessage(detail)
		out = append(out, entry)
	}
	return out, rows.Err()
}

func (s *Server) auditList(w http.ResponseWriter, r *http.Request, a Actor) {
	if a.Role == "customer" || a.Role == "supplier" {
		respondError(w, fail(403, "forbidden", "Internal audit history is not shared with external contacts."))
		return
	}
	items, e := auditEntries(s.store.db, a.Org, r.URL.Query().Get("record"), 100)
	if e != nil {
		respondError(w, e)
		return
	}
	respond(w, 200, items)
}
