package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"fmt"
	"net/http"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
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

func (s *Server) export(r *http.Request, a Actor) (any, error) {
	kind := r.URL.Query().Get("kind")
	if !contains(resourceKinds, kind) {
		return nil, invalid("kind", say("Choose a supported resource family.", "Velg en type som støttes."))
	}
	q, e := parseQuery(r)
	if e != nil {
		return nil, e
	}
	where, args := queryWhere(a, kind, q)
	tx, e := s.store.db.Begin()
	if e != nil {
		return nil, e
	}
	defer tx.Rollback()
	records, e := recordsWhere(tx, where+` ORDER BY `+q.Sort+` `+q.Direction+`,id`, args...)
	if e != nil {
		return nil, e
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
		return nil, e
	}
	e = writeAudit(tx, auditRow{Org: a.Org, Actor: a.ID, ActorName: a.Name, Command: newID("export"), Action: "export", At: at, Origin: "human", Summary: fmt.Sprintf("%d authorized %s records; query %s", len(records), kind, encoded(q))}, nil)
	if e != nil {
		return nil, e
	}
	if e = tx.Commit(); e != nil {
		return nil, e
	}
	return klar.File{Name: "harbor-" + kind + ".csv", Type: "text/csv; charset=utf-8", Body: []byte(buffer.String())}, nil
}

// exportRows is the most rows one export writes (COMMON 1.18); a last line says when it cut.
const exportRows = 100000

// exportKinds are the record kinds `P/{kind}/export.csv` answers for besides the ledger lists.
var exportKinds = []string{"orders", "customers", "invoices", "requests", "quotations", "purchases", "products", "suppliers", "rfqs"}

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
func (c *Ctx) exportList() (any, error) {
	s, a, r := c.s, c.a, c.r
	kind := c.params["kind"]
	var l *List
	var search, header []string
	var scan func(*sql.Rows) (any, error)
	var cells func(any) []string
	nb := s.languageOf(r, a) == "nb"
	pick := func(en, no string) string {
		if nb {
			return no
		}
		return en
	}
	names, e := partyNames(s.store.db, a.Org)
	if e != nil {
		return nil, e
	}
	switch {
	case kind == "stock-levels" || kind == "movements" || kind == "audit":
		permission := "stock.read"
		if kind == "audit" {
			permission = "audit.read"
		}
		if !can(a, permission) {
			return nil, forbidden(permission)
		}
		switch kind {
		case "stock-levels":
			l, search, scan = levelsList(a), levelSearch, scanLevel(a)
			header = []string{pick("product", "produkt"), pick("number", "nummer"), pick("title", "tittel"), pick("warehouse", "lager"), pick("on hand", "på lager"), pick("held", "sperret"), pick("reserved", "reservert"), pick("incoming", "på vei inn"), pick("available", "disponibelt"), pick("value", "verdi"), "currency"}
			cells = func(v any) []string {
				x := v.(stockLevelRow)
				return []string{x.Product, safeCSV(x.Number), safeCSV(x.Title), names(x.Warehouse), strconv.FormatInt(x.OnHand, 10), strconv.FormatInt(x.Held, 10), strconv.FormatInt(x.Reserved, 10), strconv.FormatInt(x.Incoming, 10), strconv.FormatInt(x.Available, 10), costCell(a, x.Value), "NOK"}
			}
		case "movements":
			l, search, scan = movementsList(a), movementSearch, scanMovement(a)
			header = []string{"id", pick("date", "dato"), pick("batch", "parti"), pick("product", "produkt"), pick("title", "tittel"), pick("warehouse", "lager"), pick("record", "dokument"), pick("kind", "type"), pick("quantity", "antall"), pick("unit cost", "enhetskost"), "currency", pick("reason", "årsak")}
			cells = func(v any) []string {
				x := v.(movementRow)
				return []string{strconv.FormatInt(x.ID, 10), day(x.At), x.Batch, x.Product, safeCSV(x.Title), names(x.Warehouse), x.Record, x.Kind, strconv.FormatInt(x.Quantity, 10), costCell(a, x.UnitCost), "NOK", safeCSV(x.Reason)}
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
			return nil, forbidden(p)
		}
		l, search, scan = recordList(a, kind), recordSearch, scanRow(a)
		header = []string{pick("number", "nummer"), pick("title", "tittel"), pick("state", "status"), pick("date", "dato"), pick("amount", "beløp"), pick("currency", "valuta"), pick("owner", "eier"), pick("customer", "kunde"), pick("supplier", "leverandør"), pick("warehouse", "lager")}
		cells = func(v any) []string {
			x := v.(Row)
			return []string{safeCSV(x.Number), safeCSV(x.Title), x.Status, x.Date, money(x.Amount), x.Currency, safeCSV(x.Owner), names(x.Customer), names(x.Supplier), names(x.Warehouse)}
		}
	default:
		return nil, fail(404, "notFound", say("This list has no export.", "Denne listen kan ikke eksporteres."))
	}
	if e := s.exportScope(l, a, kind); e != nil {
		return nil, e
	}
	v := r.URL.Query()
	// Validate the request before anything is sent: the same checks as the list, on a copy.
	probe := *l
	probe.where, probe.args = append([]string{}, l.where...), append([]any{}, l.args...)
	if e := probe.apply(v, v.Get("q")); e != nil {
		return nil, e
	}
	if _, e := probe.orderBy(v); e != nil {
		return nil, e
	}
	at := now()
	if e := writeAudit(s.store.db, auditRow{Org: a.Org, Actor: a.ID, ActorName: a.Name, Command: newID("export"), Action: "export.csv", At: at, Origin: "human", Summary: kind + " " + v.Encode(), Kind: kind}, nil); e != nil {
		return nil, e
	}
	var out bytes.Buffer
	out.WriteString("\xef\xbb\xbf")
	writer := csv.NewWriter(&out)
	_ = writer.Write(header)
	written := 0
	total, e := s.eachRow(c.kc, l, search, exportRows, func(rows *sql.Rows) error {
		item, e := scan(rows)
		if e != nil {
			return e
		}
		written++
		row := cells(item)
		for i := range row {
			row[i] = inLanguage(row[i], s.languageOf(r, a))
		}
		return writer.Write(row)
	})
	if e == nil && total > written {
		_ = writer.Write([]string{pick(fmt.Sprintf("Cut at %d of %d rows.", written, total), fmt.Sprintf("Kuttet ved %d av %d rader.", written, total))})
	}
	writer.Flush()
	if e == nil {
		e = writer.Error()
	}
	if e != nil {
		return nil, e
	}
	return klar.File{Name: "harbor-" + kind + "-" + day(at) + ".csv", Type: "text/csv; charset=utf-8", Body: out.Bytes()}, nil
}

// partyNames gives the cells of an export the names of the customers, suppliers and warehouses.
func partyNames(db DB, org string) (func(string) string, error) {
	rows, e := db.Query(`SELECT id,title FROM records WHERE org=? AND kind IN ('customers','suppliers','warehouses')`, org)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	titles := map[string]string{}
	for rows.Next() {
		var id, title string
		if e = rows.Scan(&id, &title); e != nil {
			return nil, e
		}
		titles[id] = safeCSV(title)
	}
	return func(id string) string { return firstNonEmpty(titles[id], id) }, rows.Err()
}

// costCell is a cost in an export, empty for a role that may not see it.
func costCell(a Actor, cost int64) string {
	if !can(a, "margin.read") {
		return ""
	}
	return money(cost)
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
