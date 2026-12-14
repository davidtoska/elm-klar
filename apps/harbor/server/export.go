package main

import (
	"encoding/csv"
	"fmt"
	"io"
	"mime"
	"net/http"
	"strconv"
	"strings"
)

func safeCSV(value string) string {
	trimmed := strings.TrimLeft(value, " \t\r\n")
	if trimmed != "" && strings.ContainsAny(trimmed[:1], "=+-@") {
		return "'" + value
	}
	return value
}

func (s *Server) export(w http.ResponseWriter, r *http.Request, a Actor) {
	kind := r.URL.Query().Get("kind")
	if !contains(resourceKinds, kind) {
		respondError(w, invalid("kind", "Choose a supported resource family."))
		return
	}
	q, e := parseQuery(r)
	if e != nil {
		respondError(w, e)
		return
	}
	where, args := queryWhere(a, kind, q)
	tx, e := s.store.db.Begin()
	if e != nil {
		respondError(w, e)
		return
	}
	defer tx.Rollback()
	records, e := recordsWhere(tx, where+` ORDER BY `+q.Sort+` `+q.Direction+`,id`, args...)
	if e != nil {
		respondError(w, e)
		return
	}
	var buffer strings.Builder
	writer := csv.NewWriter(&buffer)
	_ = writer.Write([]string{"id", "title", "status", "revision", "snapshot"})
	at := now()
	for _, record := range records {
		_ = writer.Write([]string{record.ID, safeCSV(record.Title), record.Status, strconv.Itoa(record.Revision), at})
	}
	writer.Flush()
	if e = writer.Error(); e != nil {
		respondError(w, e)
		return
	}
	_, e = tx.Exec(`INSERT INTO audit(org,actor,command,action,record,revision,at,origin,summary) VALUES(?,?,?,?,?,?,?,?,?)`, a.Org, a.ID, newID("export"), "export", "", 0, at, "human", fmt.Sprintf("%d authorized %s records; query %s", len(records), kind, encoded(q)))
	if e != nil {
		respondError(w, e)
		return
	}
	if e = tx.Commit(); e != nil {
		respondError(w, e)
		return
	}
	w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": "harbor-" + kind + ".csv"}))
	_, _ = io.WriteString(w, buffer.String())
}
