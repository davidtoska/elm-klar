package main

import (
	"fmt"
	"net/http"
	"sort"
	"strconv"
	"strings"
)

type Fact struct {
	Label string `json:"label"`
	Value string `json:"value"`
}

type Section struct {
	Title   string     `json:"title"`
	Columns []string   `json:"columns"`
	Rows    [][]string `json:"rows"`
}

func (s *Server) detail(r *http.Request, a Actor, kind, id string) (any, error) {
	record, e := authorized(s.store.db, a, id)
	if e != nil {
		return nil, e
	}
	if record.Kind != kind {
		return nil, fail(404, "notFound", say("Record unavailable.", "Posten er ikke tilgjengelig."))
	}
	actions := []Action{}
	for _, action := range actionCatalog(kind) {
		if kind == "memberships" {
			break // the page People has typed forms for them (H25)
		}
		if action.ID == tourAction && !(s.demo && tourCustomer(record)) {
			continue
		}
		if action.ID == "release-credit" && str(record.Data, "exception") != "credit" {
			continue
		}
		if kind == "counts" && action.ID == "approve" && record.Status == "counted" && !countMayApprove(s.store.db, a, record) {
			continue
		}
		if contains(action.Roles, a.Role) && contains(action.States, record.Status) {
			s.fillFields(a, record, &action)
			actions = append(actions, action.inLanguage(s.languageOf(r, a)))
		}
	}
	where, args := scopeSQL(a)
	related, e := recordsWhere(s.store.db, where+` AND (parent=? OR id=? OR (customer=? AND kind='customers')) ORDER BY updated DESC,id LIMIT 50`, append(args, id, record.Parent, record.Customer)...)
	if e != nil {
		return nil, e
	}
	for i := range related {
		related[i] = projected(a, related[i])
	}
	history := []AuditEntry{}
	if a.Role != "customer" && a.Role != "supplier" {
		history, e = auditEntries(s.store.db, a.Org, id, 100)
		if e != nil {
			return nil, e
		}
	}
	visible := projected(a, record)
	if kind == "shipments" {
		// What a scan of the product reads as, for the count on the shipment's page.
		if product, e := authorized(s.store.db, a, str(record.Data, "product")); e == nil {
			visible.Data["sku"], visible.Data["ean"] = str(product.Data, "sku"), productEAN(product.Data)
		}
	}
	facts, sections := s.presentation(a, visible)
	out := Object{"record": visible, "actions": actions, "related": related, "history": history, "facts": facts, "sections": sections, "snapshot": now()}
	if kind == "customers" && a.Role != "customer" {
		if out["view"], e = customerView(s.store.db, a.Org, record); e != nil {
			return nil, e
		}
	}
	if kind == "requests" {
		view, e := requestView(s.store.db, a.Org, record)
		if e != nil {
			return nil, e
		}
		if a.Role == "customer" {
			// The customer reads its own request, never the draft that was prepared from it.
			view["quotation"], view["quotationStatus"], view["quotationTitle"] = "", "", ""
		}
		out["view"] = view
	}
	if kind == "quotations" && a.Role != "customer" {
		if out["view"], e = quotationView(s.store.db, a.Org, record, clock()); e != nil {
			return nil, e
		}
	}
	if kind == "products" {
		if out["view"], e = productView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "suppliers" && a.Role != "supplier" {
		if out["view"], e = supplierView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "rfqs" {
		if out["view"], e = rfqView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "returns" {
		if out["view"], e = returnView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "price-lists" {
		if out["view"], e = priceListView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "price-changes" {
		if out["view"], e = priceChangeView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "credits" {
		if out["view"], e = creditView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "counts" {
		if out["view"], e = countView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "incidents" {
		if out["view"], e = incidentView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "stock" && can(a, "stock.read") {
		if out["view"], e = batchView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "purchases" {
		view, e := purchaseView(s.store.db, a.Org, record, clock())
		if e != nil {
			return nil, e
		}
		if a.Role == "supplier" {
			view["approval"], view["overlimit"], view["order"], view["requestedBy"] = nil, false, "", ""
		}
		out["view"] = view
	}
	if kind == "invoices" {
		if out["view"], e = invoiceView(s.store.db, a, record); e != nil {
			return nil, e
		}
	}
	if kind == "orders" && a.Role != "customer" {
		if out["view"], e = orderView(s.store.db, a.Org, record, clock()); e != nil {
			return nil, e
		}
	}
	return out, nil
}

func (s *Server) fillFields(a Actor, r Record, action *Action) {
	defer s.fillRfqFields(a, r, action)
	for i := range action.Fields {
		f := &action.Fields[i]
		if v, ok := r.Data[f.Key]; ok {
			switch v := v.(type) {
			case string:
				f.Value = v
			case float64:
				f.Value = strconv.FormatInt(int64(v), 10)
			}
		}
		if f.Key == "title" {
			f.Value = r.Title
		}
		if f.Key == "reason" {
			f.Value = ""
		}
		switch f.Key {
		case "discount":
			if f.Value == "" {
				f.Value = "500"
			}
		case "currency":
			if f.Value == "" {
				f.Value = "NOK"
			}
			f.Options = []Option{{"NOK", say("NOK — Norwegian krone", "NOK — norsk krone")}, {"EUR", say("EUR — Euro", "EUR — euro")}}
		case "role":
			for _, v := range memberRoles {
				f.Options = append(f.Options, Option{v, codeName(v)})
			}
		case "scenario":
			f.Value = "correct"
			for _, v := range []string{"correct", "discontinued", "wrong-total", "missing-citation", "outdated", "malformed", "hostile"} {
				f.Options = append(f.Options, Option{v, codeName(v)})
			}
		case "reasonCode":
			codes := lostReasonCodes
			if r.Kind == "invoices" {
				codes = disputeReasonCodes
			}
			for _, v := range codes {
				f.Options = append(f.Options, Option{v, codeName(v)})
			}
		case "severity":
			f.Value = firstNonEmpty(f.Value, "medium")
			for _, v := range incidentSeverities {
				f.Options = append(f.Options, Option{v, codeName(v)})
			}
		case "credit":
			if left, e := creditable(s.store.db, r); e == nil {
				f.Value = describeInt(left)
			}
		case "batch":
			if r.Kind == "incidents" {
				s.fillIncidentBatch(r, action.ID, f)
			}
		case "disposition":
			for _, v := range []string{"restock", "repair", "replace", "reject"} {
				f.Options = append(f.Options, Option{v, codeName(v)})
			}
		case "resource":
			if resources, e := resourcesOf(s.store.db, r.Org); e == nil {
				for _, x := range resources {
					f.Options = append(f.Options, Option{x.ID, x.Name})
				}
			}
		case "owner":
			for _, p := range personas {
				if !contains([]string{"customer", "supplier", "auditor"}, p.Role) {
					f.Options = append(f.Options, Option{p.ID, p.Name + " · " + codeName(p.Role)})
				}
			}
		case "site":
			for _, site := range objects(r.Data, "sites") {
				f.Options = append(f.Options, Option{str(site, "id"), str(site, "name") + " · " + firstNonEmpty(str(site, "contact"), say("no contact", "ingen kontakt"))})
			}
		case "line":
			for _, line := range objects(r.Data, "lines") {
				f.Options = append(f.Options, Option{str(line, "id"), str(line, "site") + " · " + describeInt(num(line, "quantity")) + say(" units", " enheter")})
			}
		case "offer":
			of := `json_extract(data,'$.order')`
			if r.Kind == "rfqs" {
				of = "parent"
			}
			options, err := recordsWhere(s.store.db, `org=? AND kind='offers' AND `+of+`=? AND status='submitted' ORDER BY title,id`, a.Org, r.ID)
			if err == nil {
				for _, option := range options {
					f.Options = append(f.Options, Option{option.ID, offerSummary(option)})
				}
			}
		case "nodes", "edges":
			f.Value = encoded(r.Data[f.Key])
		case "branch":
			nodes := objects(r.Data, "nodes")
			index := int(num(r.Data, "index"))
			if index >= 0 && index < len(nodes) {
				for _, edge := range objects(r.Data, "edges") {
					if str(edge, "from") == str(nodes[index], "id") {
						f.Options = append(f.Options, Option{str(edge, "to"), str(edge, "label") + " → " + str(edge, "to")})
					}
				}
			}
		case "zone":
			f.Value = "Europe/Oslo"
		case "customer", "supplier", "product", "warehouse", "purchase", "dependency", "target":
			lookup := map[string]string{"customer": "customers", "supplier": "suppliers", "product": "products", "warehouse": "warehouses", "purchase": "purchases", "dependency": "work-items"}[f.Key]
			if lookup != "" {
				where, args := scopeSQL(a)
				options, e := recordsWhere(s.store.db, where+` AND kind=? ORDER BY title,id LIMIT 100`, append(args, lookup)...)
				if e == nil {
					for _, option := range options {
						f.Options = append(f.Options, Option{option.ID, option.Title})
					}
				}
				f.Hint = strings.TrimSpace(f.Hint + " " + say("Type to search; the first 100 are listed.", "Skriv for å søke; de første 100 vises."))
			}
		}
		if f.Key == "quantity" && r.Kind == "orders" {
			var reserved int64
			_ = s.store.db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM reservations WHERE org=? AND order_id=?`, r.Org, r.ID).Scan(&reserved)
			f.Value = describeInt(max(0, orderedQuantity(r)-deliveredQuantity(r)-reserved))
		}
		if f.Key == "amount" {
			f.Value = describeInt(num(r.Data, "total") - num(r.Data, "paid"))
			if open, e := openAmount(s.store.db, r); e == nil && r.Kind == "invoices" {
				f.Value = describeInt(open)
			}
		}
		if f.Type == "money" && f.Currency == "" {
			f.Currency = str(r.Data, "currency")
			if f.Currency == "" {
				f.Currency = "NOK"
			}
		}
	}
}

func (s *Server) presentation(a Actor, r Record) ([]Fact, []Section) {
	facts := []Fact{{say("Revision", "Revisjon"), strconv.Itoa(r.Revision)}, {say("Last saved", "Sist lagret"), r.Updated}}
	sections := []Section{}
	if r.Kind == "stock" {
		rows, e := s.store.db.Query(`SELECT at,quantity,`+movementReason+`,record FROM movements WHERE org=? AND batch=? ORDER BY at,id LIMIT 100`, r.Org, r.ID)
		if e == nil {
			section := Section{Title: say("Stock movement ledger · first 100", "Lagerbevegelser · de første 100"), Columns: []string{say("Time", "Tid"), say("Quantity", "Antall"), say("Reason", "Begrunnelse"), say("Source record", "Kildepost")}, Rows: [][]string{}}
			for rows.Next() {
				var at, reason, source string
				var quantity int64
				if rows.Scan(&at, &quantity, &reason, &source) == nil {
					section.Rows = append(section.Rows, []string{at, describeInt(quantity), movementText(reason), source})
				}
			}
			rows.Close()
			sections = append(sections, section)
		}
		rows, e = s.store.db.Query(`SELECT order_id,quantity FROM reservations WHERE org=? AND batch=? AND quantity>0 ORDER BY order_id`, r.Org, r.ID)
		if e == nil {
			section := Section{Title: say("Active reservations", "Aktive reservasjoner"), Columns: []string{say("Order", "Ordre"), say("Quantity", "Antall")}, Rows: [][]string{}}
			for rows.Next() {
				var order string
				var quantity int64
				if rows.Scan(&order, &quantity) == nil {
					section.Rows = append(section.Rows, []string{order, describeInt(quantity)})
				}
			}
			rows.Close()
			sections = append(sections, section)
		}
	}
	if r.Kind == "orders" && a.Role != "customer" && a.Role != "supplier" {
		offers, e := recordsWhere(s.store.db, `org=? AND kind='offers' AND json_extract(data,'$.order')=? ORDER BY title,id`, r.Org, r.ID)
		if e == nil && len(offers) > 0 {
			section := Section{Title: say("Supplier comparison · original offers", "Sammenligning av leverandører · opprinnelige tilbud"), Columns: []string{say("Offer ID", "Tilbuds-id"), say("Supplier", "Leverandør"), say("Available", "Tilgjengelig"), say("Minimum", "Minstekjøp"), say("Unit price", "Enhetspris"), say("Shipping", "Frakt"), say("Delivery", "Levering"), say("Constraint", "Begrensning")}, Rows: [][]string{}}
			for _, offer := range offers {
				constraint := say("Within original delivery date", "Innen den opprinnelige leveringsdatoen")
				if str(offer.Data, "due") > str(r.Data, "due") {
					constraint = say("Later than original promise; customer-approved change required", "Senere enn det opprinnelige løftet; kunden må godkjenne en endring")
				}
				section.Rows = append(section.Rows, []string{offer.ID, offer.Supplier, describeInt(num(offer.Data, "quantity")), describeInt(num(offer.Data, "minimum")), humanAmount(num(offer.Data, "price"), str(offer.Data, "currency")), humanAmount(num(offer.Data, "shipping"), str(offer.Data, "currency")), str(offer.Data, "due"), constraint})
			}
			sections = append(sections, section)
		}
	}
	if r.Kind == "bulk-jobs" {
		section := Section{Title: say("Captured task outcomes", "Resultat for oppgavene"), Columns: []string{say("Task", "Oppgave"), say("Before", "Før"), say("After", "Etter"), say("Expected revision", "Ventet revisjon"), say("Result", "Resultat"), say("Reason", "Begrunnelse")}, Rows: [][]string{}}
		for _, item := range objects(r.Data, "rows") {
			section.Rows = append(section.Rows, []string{str(item, "title"), str(item, "before"), str(item, "after"), describeInt(num(item, "revision")), str(item, "status"), str(item, "reason")})
		}
		sections = append(sections, section)
	}
	labels := map[string]string{"due": say("Original delivery date", "Opprinnelig leveringsdato"), "revisedDue": say("Revised delivery date", "Ny leveringsdato"), "currency": say("Currency", "Valuta"), "financial": say("Settlement", "Oppgjør"), "exception": say("Exception", "Unntak"), "quantity": say("Quantity", "Antall"), "received": say("Received", "Mottatt"), "damaged": say("Damaged", "Skadet"), "unallocated": say("Unallocated at last allocation", "Ikke reservert ved siste reservasjon"), "owner": say("Responsible", "Ansvarlig"), "provider": say("Provider", "Tjeneste"), "policy": say("Automation policy", "Regler for automatikk"), "field": say("Proposed field", "Foreslått felt"), "before": say("Before", "Før"), "after": say("After", "Etter"), "evidenceRevision": say("Evidence revision", "Dokumentasjonens revisjon"), "definitionRevision": say("Definition revision", "Definisjonens revisjon"), "index": say("Completed steps", "Fullførte trinn"), "disposition": say("Disposition", "Avgjørelse"), "reference": say("Invoice reference", "Fakturareferanse"), "configuration": say("Configuration version", "Versjon av oppsettet"), "format": say("Numeric format", "Tallformat"), "count": say("Rows", "Rader"), "start": say("Start (UTC)", "Start (UTC)"), "end": say("End (UTC)", "Slutt (UTC)"), "zone": say("Appointment time zone", "Tidssone for avtalen"), "resource": say("Installation team", "Monteringslag"), "visibility": say("Visibility", "Synlighet"), "approvedBy": say("Approved by", "Godkjent av"), "role": say("Role", "Rolle"), "email": say("Email", "E-post"), "quotationRevision": say("Accepted offer revision", "Akseptert tilbudsrevisjon")}
	keys := []string{}
	for k := range labels {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		if v, ok := r.Data[k]; ok {
			facts = append(facts, Fact{labels[k], codeName(fmt.Sprint(v))})
		}
	}
	for _, amount := range []Option{{"total", say("Total", "Sum")}, {"paid", say("Paid", "Betalt")}, {"price", say("Price", "Pris")}, {"cost", say("Cost", "Kostnad")}, {"amount", say("Amount", "Beløp")}} {
		k := amount.Value
		if _, ok := r.Data[k]; ok {
			facts = append(facts, Fact{amount.Label, humanAmount(num(r.Data, k), str(r.Data, "currency"))})
		}
	}
	if r.Kind == "stock" {
		balance, reserved, e := stockBalance(s.store.db, r.Org, r.ID)
		if e == nil {
			available := max(0, balance-reserved)
			if r.Status != "available" {
				available = 0
			}
			facts = append(facts, Fact{say("On hand", "På lager"), describeInt(balance)}, Fact{say("Reserved", "Reservert"), describeInt(reserved)}, Fact{say("Eligible available", "Ledig"), describeInt(available)})
		}
	}
	if lines := objects(r.Data, "lines"); len(lines) > 0 {
		section := Section{Title: say("Delivery lines", "Leveringslinjer"), Columns: []string{say("Site", "Sted"), say("Product", "Produkt"), say("Ordered", "Bestilt"), say("Delivered", "Levert"), say("Unit price", "Enhetspris"), say("Discount", "Rabatt"), say("Line net", "Linje netto")}, Rows: [][]string{}}
		for _, l := range lines {
			p, e := getRecord(s.store.db, r.Org, str(l, "product"))
			product := str(l, "product")
			if e == nil {
				product = p.Title
			}
			section.Rows = append(section.Rows, []string{str(l, "site"), product, describeInt(num(l, "quantity")), describeInt(num(l, "delivered")), humanAmount(num(l, "price"), str(r.Data, "currency")), fmt.Sprintf("%.2f%%", float64(num(l, "discount"))/100), humanAmount(lineTotal([]Object{l}), str(r.Data, "currency"))})
		}
		sections = append(sections, section)
	}
	for _, group := range []struct {
		key, title   string
		keys, labels []string
	}{
		{"sites", say("Delivery sites", "Leveringssteder"), []string{"id", "name", "contact", "access"}, []string{"ID", say("Location", "Sted"), say("Contact", "Kontakt"), say("Access window", "Tilgang")}},
		{"nodes", say("Frozen process steps", "Låste prosesstrinn"), []string{"id", "kind", "label", "role", "action"}, []string{"ID", say("Kind", "Type"), say("Step", "Trinn"), say("Review role", "Rolle som kontrollerer"), say("Binding", "Handling")}},
		{"steps", say("Completed attempts", "Fullførte forsøk"), []string{"node", "kind", "actor", "at", "evidence"}, []string{say("Node", "Trinn"), say("Kind", "Type"), say("Actor", "Person"), say("Time", "Tid"), say("Evidence", "Dokumentasjon")}},
		{"rows", say("Captured import plan", "Importplan"), []string{"row", "sku", "before", "after", "currency", "revision"}, []string{say("Original row", "Opprinnelig rad"), "SKU", say("Before (minor)", "Før (øre/cent)"), say("After (minor)", "Etter (øre/cent)"), say("Currency", "Valuta"), say("Expected revision", "Ventet revisjon")}},
		{"allocations", say("Batch traceability", "Sporing av partier"), []string{"batch", "quantity"}, []string{say("Batch", "Parti"), say("Dispatched", "Sendt")}},
	} {
		if r.Kind == "bulk-jobs" && group.key == "rows" {
			continue
		}
		items := objects(r.Data, group.key)
		if len(items) == 0 {
			continue
		}
		section := Section{Title: group.title, Columns: group.labels, Rows: [][]string{}}
		for _, item := range items {
			row := []string{}
			for _, k := range group.keys {
				v := item[k]
				if v == nil {
					v = ""
				}
				row = append(row, fmt.Sprint(v))
			}
			section.Rows = append(section.Rows, row)
		}
		sections = append(sections, section)
	}
	return facts, sections
}
