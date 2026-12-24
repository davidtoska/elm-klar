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
		return nil, fail(404, "notFound", "Record unavailable.")
	}
	actions := []Action{}
	for _, action := range actionCatalog(kind) {
		if kind == "memberships" {
			break // the page People has typed forms for them (H25)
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
			f.Options = []Option{{"NOK", "NOK — Norwegian krone"}, {"EUR", "EUR — Euro"}}
		case "role":
			for _, v := range memberRoles {
				f.Options = append(f.Options, Option{v, v})
			}
		case "scenario":
			f.Value = "correct"
			for _, v := range []string{"correct", "discontinued", "wrong-total", "missing-citation", "outdated", "malformed", "hostile"} {
				f.Options = append(f.Options, Option{v, v})
			}
		case "reasonCode":
			codes := lostReasonCodes
			if r.Kind == "invoices" {
				codes = disputeReasonCodes
			}
			for _, v := range codes {
				f.Options = append(f.Options, Option{v, v})
			}
		case "severity":
			f.Value = firstNonEmpty(f.Value, "medium")
			for _, v := range incidentSeverities {
				f.Options = append(f.Options, Option{v, v})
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
				f.Options = append(f.Options, Option{v, v})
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
					f.Options = append(f.Options, Option{p.ID, p.Name + " · " + p.Role})
				}
			}
		case "site":
			for _, site := range objects(r.Data, "sites") {
				f.Options = append(f.Options, Option{str(site, "id"), str(site, "name") + " · " + str(site, "contact")})
			}
		case "line":
			for _, line := range objects(r.Data, "lines") {
				f.Options = append(f.Options, Option{str(line, "id"), str(line, "site") + " · " + describeInt(num(line, "quantity")) + " units"})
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
				f.Hint = strings.TrimSpace(f.Hint + " Type to search; the first 100 are listed.")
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
	facts := []Fact{{"Revision", strconv.Itoa(r.Revision)}, {"Last saved", r.Updated}}
	sections := []Section{}
	if r.Kind == "stock" {
		rows, e := s.store.db.Query(`SELECT at,quantity,`+movementReason+`,record FROM movements WHERE org=? AND batch=? ORDER BY at,id LIMIT 100`, r.Org, r.ID)
		if e == nil {
			section := Section{Title: "Stock movement ledger · first 100", Columns: []string{"Time", "Quantity", "Reason", "Source record"}, Rows: [][]string{}}
			for rows.Next() {
				var at, reason, source string
				var quantity int64
				if rows.Scan(&at, &quantity, &reason, &source) == nil {
					section.Rows = append(section.Rows, []string{at, describeInt(quantity), reason, source})
				}
			}
			rows.Close()
			sections = append(sections, section)
		}
		rows, e = s.store.db.Query(`SELECT order_id,quantity FROM reservations WHERE org=? AND batch=? AND quantity>0 ORDER BY order_id`, r.Org, r.ID)
		if e == nil {
			section := Section{Title: "Active reservations", Columns: []string{"Order", "Quantity"}, Rows: [][]string{}}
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
			section := Section{Title: "Supplier comparison · original offers", Columns: []string{"Offer ID", "Supplier", "Available", "Minimum", "Unit price", "Shipping", "Delivery", "Constraint"}, Rows: [][]string{}}
			for _, offer := range offers {
				constraint := "Within original delivery date"
				if str(offer.Data, "due") > str(r.Data, "due") {
					constraint = "Later than original promise; customer-approved change required"
				}
				section.Rows = append(section.Rows, []string{offer.ID, offer.Supplier, describeInt(num(offer.Data, "quantity")), describeInt(num(offer.Data, "minimum")), humanAmount(num(offer.Data, "price"), str(offer.Data, "currency")), humanAmount(num(offer.Data, "shipping"), str(offer.Data, "currency")), str(offer.Data, "due"), constraint})
			}
			sections = append(sections, section)
		}
	}
	if r.Kind == "bulk-jobs" {
		section := Section{Title: "Captured task outcomes", Columns: []string{"Task", "Before", "After", "Expected revision", "Result", "Reason"}, Rows: [][]string{}}
		for _, item := range objects(r.Data, "rows") {
			section.Rows = append(section.Rows, []string{str(item, "title"), str(item, "before"), str(item, "after"), describeInt(num(item, "revision")), str(item, "status"), str(item, "reason")})
		}
		sections = append(sections, section)
	}
	labels := map[string]string{"due": "Original delivery date", "revisedDue": "Revised delivery date", "currency": "Currency", "financial": "Settlement", "exception": "Exception", "quantity": "Quantity", "received": "Received", "damaged": "Damaged", "unallocated": "Unallocated at last allocation", "owner": "Responsible", "provider": "Provider", "policy": "Automation policy", "field": "Proposed field", "before": "Before", "after": "After", "evidenceRevision": "Evidence revision", "definitionRevision": "Definition revision", "index": "Completed steps", "disposition": "Disposition", "reference": "Invoice reference", "configuration": "Configuration version", "format": "Numeric format", "count": "Rows", "start": "Start (UTC)", "end": "End (UTC)", "zone": "Appointment time zone", "resource": "Installation team", "visibility": "Visibility", "approvedBy": "Approved by", "role": "Role", "email": "Email", "quotationRevision": "Accepted offer revision"}
	keys := []string{}
	for k := range labels {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		if v, ok := r.Data[k]; ok {
			facts = append(facts, Fact{labels[k], fmt.Sprint(v)})
		}
	}
	for _, k := range []string{"total", "paid", "price", "cost", "amount"} {
		if _, ok := r.Data[k]; ok {
			facts = append(facts, Fact{strings.ToUpper(k[:1]) + k[1:], humanAmount(num(r.Data, k), str(r.Data, "currency"))})
		}
	}
	if r.Kind == "stock" {
		balance, reserved, e := stockBalance(s.store.db, r.Org, r.ID)
		if e == nil {
			available := max(0, balance-reserved)
			if r.Status != "available" {
				available = 0
			}
			facts = append(facts, Fact{"On hand", describeInt(balance)}, Fact{"Reserved", describeInt(reserved)}, Fact{"Eligible available", describeInt(available)})
		}
	}
	if lines := objects(r.Data, "lines"); len(lines) > 0 {
		section := Section{Title: "Delivery lines", Columns: []string{"Site", "Product", "Ordered", "Delivered", "Unit price", "Discount", "Line net"}, Rows: [][]string{}}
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
		{"sites", "Delivery sites", []string{"id", "name", "contact", "access"}, []string{"ID", "Location", "Contact", "Access window"}},
		{"nodes", "Frozen process steps", []string{"id", "kind", "label", "role", "action"}, []string{"ID", "Kind", "Step", "Review role", "Binding"}},
		{"steps", "Completed attempts", []string{"node", "kind", "actor", "at", "evidence"}, []string{"Node", "Kind", "Actor", "Time", "Evidence"}},
		{"rows", "Captured import plan", []string{"row", "sku", "before", "after", "currency", "revision"}, []string{"Original row", "SKU", "Before (minor)", "After (minor)", "Currency", "Expected revision"}},
		{"allocations", "Batch traceability", []string{"batch", "quantity"}, []string{"Batch", "Dispatched"}},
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
