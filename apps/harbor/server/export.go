package main

import (
	"database/sql"
	"encoding/csv"
	"fmt"
	"io"
	"mime"
	"net/http"
	"strconv"
	"strings"
)

// safeCSV guards a text cell a spreadsheet would read as a formula (COMMON 1.18).
func safeCSV(value string) string {
	if value == "" {
		return value
	}
	if value[0] == '\t' || value[0] == '\r' {
		return "'" + value
	}
	if trimmed := strings.TrimLeft(value, " \n"); trimmed != "" && strings.ContainsAny(trimmed[:1], "=+-@") {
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

// exportRows is the most rows one export writes (COMMON 1.18); a last line says when it cut.
const exportRows = 100000

// exportKinds are the record kinds `P/{kind}/export.csv` answers for besides the ledger lists.
var exportKinds = []string{"orders", "customers", "invoices", "requests", "quotations", "purchases"}

// money writes minor units as a plain decimal with a dot.
func money(minor int64) string {
	sign := ""
	if minor < 0 {
		sign, minor = "-", -minor
	}
	return fmt.Sprintf("%s%d.%02d", sign, minor/100, minor%100)
}

func norwegian(r *http.Request) bool {
	l := strings.ToLower(r.Header.Get("Accept-Language"))
	return strings.HasPrefix(l, "nb") || strings.HasPrefix(l, "no") || strings.HasPrefix(l, "nn")
}

// exportList streams everything a list matches, with the list's own parameters and no paging.
func (c *Ctx) exportList() {
	s, a, r, w := c.s, c.a, c.r, c.w
	kind := c.params["kind"]
	var l *List
	var search, header []string
	var scan func(*sql.Rows) (any, error)
	var cells func(any) []string
	nb := norwegian(r)
	pick := func(en, no string) string {
		if nb {
			return no
		}
		return en
	}
	switch {
	case kind == "stock-levels" || kind == "movements" || kind == "audit":
		permission := "stock.read"
		if kind == "audit" {
			permission = "audit.read"
		}
		if !can(a, permission) {
			respondError(w, fail(403, "forbidden", "Your role does not hold the permission "+permission+"."))
			return
		}
		switch kind {
		case "stock-levels":
			l, search, scan = levelsList(a), levelSearch, scanLevel
			header = []string{pick("product", "produkt"), pick("number", "nummer"), pick("title", "tittel"), pick("warehouse", "lager"), pick("on hand", "på lager"), pick("held", "sperret"), pick("reserved", "reservert"), pick("incoming", "på vei inn"), pick("available", "disponibelt"), pick("value", "verdi"), "currency"}
			cells = func(v any) []string {
				x := v.(stockLevelRow)
				return []string{x.Product, safeCSV(x.Number), safeCSV(x.Title), x.Warehouse, strconv.FormatInt(x.OnHand, 10), strconv.FormatInt(x.Held, 10), strconv.FormatInt(x.Reserved, 10), strconv.FormatInt(x.Incoming, 10), strconv.FormatInt(x.Available, 10), money(x.Value), "NOK"}
			}
		case "movements":
			l, search, scan = movementsList(a), movementSearch, scanMovement
			header = []string{"id", pick("date", "dato"), pick("batch", "parti"), pick("product", "produkt"), pick("title", "tittel"), pick("warehouse", "lager"), pick("record", "dokument"), pick("kind", "type"), pick("quantity", "antall"), pick("unit cost", "enhetskost"), "currency", pick("reason", "årsak")}
			cells = func(v any) []string {
				x := v.(movementRow)
				return []string{strconv.FormatInt(x.ID, 10), day(x.At), x.Batch, x.Product, safeCSV(x.Title), x.Warehouse, x.Record, x.Kind, strconv.FormatInt(x.Quantity, 10), money(x.UnitCost), "NOK", safeCSV(x.Reason)}
			}
		default:
			l, search, scan = auditList(a), auditSearch, scanAuditRow
			header = []string{"id", pick("time", "tidspunkt"), pick("person", "person"), pick("action", "handling"), pick("kind", "type"), pick("number", "nummer"), pick("record", "dokument"), pick("summary", "sammendrag")}
			cells = func(v any) []string {
				x := v.(auditRow)
				return []string{strconv.FormatInt(x.ID, 10), x.At, safeCSV(x.ActorName), x.Action, x.Kind, safeCSV(x.Number), x.Record, safeCSV(x.Summary)}
			}
		}
	case contains(exportKinds, kind):
		if p := readPermission(kind); p != "" && !can(a, p) {
			respondError(w, fail(403, "forbidden", "Your role does not hold the permission "+p+"."))
			return
		}
		l, search, scan = recordList(a, kind), recordSearch, scanRow(a)
		header = []string{pick("number", "nummer"), pick("title", "tittel"), pick("state", "status"), pick("date", "dato"), pick("amount", "beløp"), pick("currency", "valuta"), pick("owner", "eier"), pick("customer", "kunde"), pick("supplier", "leverandør"), pick("warehouse", "lager")}
		cells = func(v any) []string {
			x := v.(Row)
			return []string{safeCSV(x.Number), safeCSV(x.Title), x.Status, x.Date, money(x.Amount), x.Currency, x.Owner, x.Customer, x.Supplier, x.Warehouse}
		}
	default:
		respondError(w, fail(404, "notFound", "This list has no export."))
		return
	}
	if e := s.exportScope(l, a, kind); e != nil {
		respondError(w, e)
		return
	}
	v := r.URL.Query()
	// Validate the request before anything is sent: the same checks as the list, on a copy.
	probe := *l
	probe.where, probe.args = append([]string{}, l.where...), append([]any{}, l.args...)
	if e := probe.apply(v, v.Get("q")); e != nil {
		respondError(w, e)
		return
	}
	if _, e := probe.orderBy(v); e != nil {
		respondError(w, e)
		return
	}
	at := now()
	if _, e := s.store.db.Exec(`INSERT INTO audit(org,actor,command,action,record,revision,at,origin,summary,actor_name,kind) VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
		a.Org, a.ID, newID("export"), "export.csv", "", 0, at, "human", kind+" "+v.Encode(), a.Name, kind); e != nil {
		respondError(w, e)
		return
	}
	w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": "harbor-" + kind + "-" + day(at) + ".csv"}))
	_, _ = io.WriteString(w, "\xef\xbb\xbf")
	writer := csv.NewWriter(w)
	_ = writer.Write(header)
	written := 0
	total, e := s.eachRow(l, v, search, exportRows, func(rows *sql.Rows) error {
		item, e := scan(rows)
		if e != nil {
			return e
		}
		written++
		return writer.Write(cells(item))
	})
	if e == nil && total > written {
		_ = writer.Write([]string{pick(fmt.Sprintf("Cut at %d of %d rows.", written, total), fmt.Sprintf("Kuttet ved %d av %d rader.", written, total))})
	}
	writer.Flush()
}

// exportScope gives an export the warehouse scope of the list it exports.
func (s *Server) exportScope(l *List, a Actor, kind string) error {
	switch kind {
	case "stock-levels":
		return s.scopeWarehouses(l, a, "s.warehouse")
	case "movements":
		return s.scopeWarehouses(l, a, "m.warehouse")
	}
	return nil
}
