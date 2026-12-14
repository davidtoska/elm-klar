package main

import (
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
}

func auditEntries(db DB, org, record string, limit int) ([]AuditEntry, error) {
	where := "org=?"
	args := []any{org}
	if record != "" {
		where += " AND record=?"
		args = append(args, record)
	}
	args = append(args, limit)
	rows, e := db.Query(`SELECT id,actor,action,record,revision,at,summary,command FROM audit WHERE `+where+` ORDER BY id DESC LIMIT ?`, args...)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []AuditEntry{}
	for rows.Next() {
		var entry AuditEntry
		if e = rows.Scan(&entry.ID, &entry.Actor, &entry.Action, &entry.Record, &entry.Revision, &entry.At, &entry.Summary, &entry.Command); e != nil {
			return nil, e
		}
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
