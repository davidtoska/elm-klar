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
	return writeAudit(db, auditRow{Org: a.Org, Actor: a.ID, ActorName: name, Command: command, Action: action, Record: r.ID, Revision: r.Revision, At: now(), Origin: originOf(a), Summary: summary, Kind: r.Kind, Number: number}, Object{"changes": changes})
}

// originOf tells the simulated company's acts from a person's.
func originOf(a Actor) string {
	if a.Role == systemActor {
		return "system"
	}
	return "human"
}

// Harbor's audit trail is klar-go's klar_audit (K1): the organisation is tenant_id, the person
// user_id (the membership's rowid) and user_name, the record entity and entity_id; Harbor's own
// fields (org, actor, command, revision, origin, number) are in detail next to "changes". A row
// of the package itself (sign-in, request.write) has no origin and is not part of Harbor's trail.
const (
	auditFrom  = `klar_audit k JOIN organizations o ON o.rowid=k.tenant_id`
	auditOwn   = `json_extract(k.detail,'$.origin') IS NOT NULL`
	auditOrg   = `o.id`
	auditActor = `json_extract(k.detail,'$.actor')`
	// auditDetail is detail without Harbor's own fields: {"changes":[...]}.
	auditDetail = `json_remove(k.detail,'$.org','$.actor','$.command','$.revision','$.origin','$.number')`
)

// writeAudit adds one row of Harbor's trail to klar_audit. In a request a klar-go change could use
// Ctx.Audit, but the trail is also written by commands run outside one (tests, the seed).
func writeAudit(db DB, r auditRow, detail Object) error {
	if detail == nil {
		detail = Object{"changes": []Object{}}
	}
	detail["org"], detail["actor"], detail["command"], detail["revision"], detail["origin"], detail["number"] = r.Org, r.Actor, r.Command, r.Revision, r.Origin, r.Number
	_, e := db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key,tenant_id)
VALUES(?,(SELECT rowid FROM memberships WHERE org=? AND actor=?),?,?,?,?,?,?,'',(SELECT rowid FROM organizations WHERE id=?))`,
		r.At, r.Org, r.Actor, r.ActorName, r.Action, r.Kind, r.Record, r.Summary, encoded(detail), r.Org)
	return e
}

func auditEntries(db DB, org, record string, limit int) ([]AuditEntry, error) {
	where := auditOwn + " AND " + auditOrg + "=?"
	args := []any{org}
	if record != "" {
		where += " AND k.entity_id=?"
		args = append(args, record)
	}
	args = append(args, limit)
	rows, e := db.Query(`SELECT k.id,`+auditActor+`,k.action,k.entity_id,json_extract(k.detail,'$.revision'),k.at,k.summary,json_extract(k.detail,'$.command'),k.user_name,k.entity,json_extract(k.detail,'$.number'),`+auditDetail+`,json_extract(k.detail,'$.origin') FROM `+auditFrom+` WHERE `+where+` ORDER BY k.id DESC LIMIT ?`, args...)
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

func (s *Server) auditList(r *http.Request, a Actor) (any, error) {
	if a.Role == "customer" || a.Role == "supplier" {
		return nil, fail(403, "forbidden", "Internal audit history is not shared with external contacts.")
	}
	items, e := auditEntries(s.store.db, a.Org, r.URL.Query().Get("record"), 100)
	if e != nil {
		return nil, e
	}
	return items, nil
}
