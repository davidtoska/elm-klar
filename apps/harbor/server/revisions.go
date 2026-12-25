package main

import (
	"database/sql"
	"encoding/json"
	"strconv"
)

// Revisions of a record (H14, the Revisions tab of the quotation workspace): `P/{kind}/{id}/revisions`
// lists the stored revisions with the actor, action and time of the command that wrote each, and
// `P/{kind}/{id}/revisions/{n}` answers one snapshot from `versions`, projected for the actor as the
// record itself is. A seeded record has no `versions` row until its first command.

// RevisionEntry is one line of the revision list.
type RevisionEntry struct {
	Revision    int    `json:"revision"`
	Actor       string `json:"actor"`
	Action      string `json:"action"`
	ActionLabel string `json:"actionLabel"`
	At          string `json:"at"`
	Status      string `json:"status"`
}

func (s *Server) revisions(a Actor, kind, id, number string) (any, error) {
	record, e := authorized(s.store.db, a, id)
	if e != nil {
		return nil, e
	}
	if record.Kind != kind {
		return nil, fail(404, "notFound", say("Record unavailable.", "Posten er ikke tilgjengelig."))
	}
	if number != "" {
		n, e := strconv.Atoi(number)
		if e != nil || n < 1 {
			return nil, invalid("revision", say("A revision is a positive whole number.", "En revisjon er et positivt helt tall."))
		}
		var snapshot string
		e = s.store.db.QueryRow(`SELECT snapshot FROM versions WHERE record=? AND revision=?`, id, n).Scan(&snapshot)
		if e == sql.ErrNoRows {
			return nil, fail(404, "notFound", say("No stored revision with that number.", "Ingen lagret revisjon har dette nummeret."))
		}
		if e != nil {
			return nil, e
		}
		var old Record
		if e := json.Unmarshal([]byte(snapshot), &old); e != nil {
			return nil, e
		}
		shown := projected(a, old)
		if lines := objects(shown.Data, "lines"); len(lines) > 0 {
			for _, l := range lines {
				l["productTitle"] = str(l, "product")
				if p, e := recordByID(s.store.db, a.Org, str(l, "product")); e == nil {
					l["productTitle"] = p.Title
				}
			}
			shown.Data["lines"] = lines
		}
		return Object{"revision": n, "record": shown}, nil
	}
	// The audit trail names who wrote each revision (newest first, so the first entry per revision wins).
	history, e := auditEntries(s.store.db, a.Org, id, 500)
	if e != nil {
		return nil, e
	}
	by := map[int]AuditEntry{}
	for _, h := range history {
		if _, seen := by[h.Revision]; !seen {
			by[h.Revision] = h
		}
	}
	rows, e := s.store.db.Query(`SELECT revision, COALESCE(json_extract(snapshot,'$.status'),'') FROM versions WHERE record=? ORDER BY revision`, id)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	items := []RevisionEntry{}
	for rows.Next() {
		var r RevisionEntry
		if e := rows.Scan(&r.Revision, &r.Status); e != nil {
			return nil, e
		}
		h := by[r.Revision]
		r.Actor, r.Action, r.ActionLabel, r.At = firstNonEmpty(h.ActorName, h.Actor), h.Action, h.ActionLabel, h.At
		items = append(items, r)
	}
	return Object{"items": items, "current": record.Revision}, rows.Err()
}
