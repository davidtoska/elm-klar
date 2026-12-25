package main

import (
	"database/sql"
	"strings"
)

// What the catalogue shows (H28): the category tree with its counts, the columns of the product
// list, and the product page.

// inBranch keeps the products of a category and of everything under it, by the category's id.
func inBranch(l *List, values []string) error {
	if len(values) != 1 {
		return invalid("branch", say("Use one category.", "Bruk én kategori."))
	}
	l.Where(`EXISTS (SELECT 1 FROM categories c WHERE c.org=records.org AND c.id=? AND (records.category=c.path OR substr(records.category,1,length(c.path)+3)=c.path||' / '))`, values[0])
	return nil
}

const productBelowSQL = `EXISTS (SELECT 1 FROM reorder o LEFT JOIN stock_levels s ON s.org=o.org AND s.product=o.product AND s.warehouse=o.warehouse WHERE o.org=records.org AND o.product=records.id AND coalesce(s.on_hand-s.held-s.reserved,0)<o.point)`

type categoryNode struct {
	ID     string `json:"id"`
	Parent string `json:"parent"`
	NameEN string `json:"nameEn"`
	NameNB string `json:"nameNb"`
	Path   string `json:"path"`
	Count  int    `json:"count"`
}

// categories answers GET P/categories: every category in the order of the tree (a parent before its
// children) with the products in its branch, discontinued ones included, as the list counts them.
func (c *Ctx) categories() (any, error) {
	if c.a.Role == "customer" {
		return nil, fail(403, "forbidden", say("The catalogue is for the people of the organisation.", "Katalogen er for organisasjonens egne folk."))
	}
	counts := map[string]int{}
	total := 0
	rows, e := c.db.Query(`SELECT category,count(*) FROM records WHERE org=? AND kind='products' GROUP BY category`, c.a.Org)
	if e != nil {
		return nil, e
	}
	for rows.Next() {
		var path string
		var n int
		if e = rows.Scan(&path, &n); e != nil {
			rows.Close()
			return nil, e
		}
		total += n
		for parts := strings.Split(path, " / "); len(parts) > 0; parts = parts[:len(parts)-1] {
			counts[strings.Join(parts, " / ")] += n
		}
	}
	if e = rows.Close(); e != nil {
		return nil, e
	}
	rows, e = c.db.Query(`SELECT id,parent,name_en,name_nb,path FROM categories WHERE org=? ORDER BY position,id`, c.a.Org)
	if e != nil {
		return nil, e
	}
	items, e := scanAll(rows, func(rows *sql.Rows) (any, error) {
		var n categoryNode
		e := rows.Scan(&n.ID, &n.Parent, &n.NameEN, &n.NameNB, &n.Path)
		n.Count = counts[n.Path]
		return n, e
	})
	return Object{"items": items, "total": total}, e
}

type productRow struct {
	Row
	Available     int64  `json:"available"`
	Below         bool   `json:"below"`
	SupplierTitle string `json:"supplierTitle"`
	CategoryEN    string `json:"categoryEn"`
	CategoryNB    string `json:"categoryNb"`
}

// levelScope narrows a query over stock_levels `s` to the warehouses of a warehouse member.
func levelScope(db DB, a Actor) (string, []any) {
	own := memberWarehouses(db, a)
	if len(own) == 0 {
		return "", nil
	}
	l := &List{}
	l.WhereIn("s.warehouse", own)
	return " AND " + l.where[0], l.args
}

func productRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	scope, args := levelScope(db, a)
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := productRow{Row: item.(Row)}
		e := db.QueryRow(`SELECT (SELECT coalesce(sum(s.on_hand-s.held-s.reserved),0) FROM stock_levels s WHERE s.org=records.org AND s.product=records.id`+scope+`),
			`+productBelowSQL+`,
			coalesce((SELECT title FROM records p WHERE p.id=json_extract(records.data,'$.preferredSupplier')),''),
			coalesce((SELECT name_en FROM categories c WHERE c.org=records.org AND c.path=records.category),''),
			coalesce((SELECT name_nb FROM categories c WHERE c.org=records.org AND c.path=records.category),'')
			FROM records WHERE org=? AND id=?`, append(args, a.Org, row.ID)...).Scan(&row.Available, &row.Below, &row.SupplierTitle, &row.CategoryEN, &row.CategoryNB)
		if e != nil {
			return nil, e
		}
		out = append(out, row)
	}
	return out, nil
}

// productView is the typed block of the product page; the cost is there for roles that may see it.
func productView(db DB, a Actor, r Record) (Object, error) {
	out := Object{
		"sku": str(r.Data, "sku"), "ean": productEAN(r.Data), "unit": str(r.Data, "unit"), "packSize": max(1, num(r.Data, "packSize")),
		"price": num(r.Data, "price"), "currency": firstNonEmpty(str(r.Data, "currency"), "NOK"), "vatBp": num(r.Data, "vatBp"),
		"tags": stringsIn(r.Data, "tags"), "supplier": str(r.Data, "preferredSupplier"), "supplierTitle": "", "discontinuedAt": str(r.Data, "discontinuedAt"),
		"cost": nil,
	}
	if can(a, "margin.read") {
		out["cost"] = num(r.Data, "cost")
	}
	if s, e := recordByID(db, a.Org, str(r.Data, "preferredSupplier")); e == nil {
		out["supplierTitle"] = s.Title
	}
	category := Object{"id": "", "nameEn": "", "nameNb": ""}
	var id, en, nb string
	// The Norwegian path is put together from the names of the parents.
	e := db.QueryRow(`WITH RECURSIVE up(id,parent,en,nb) AS (
  SELECT id,parent,name_en,name_nb FROM categories WHERE org=? AND path=?
  UNION ALL SELECT c.id,c.parent,c.name_en||' / '||up.en,c.name_nb||' / '||up.nb FROM categories c JOIN up ON c.id=up.parent WHERE c.org=?)
SELECT (SELECT id FROM categories WHERE org=? AND path=?),en,nb FROM up WHERE parent=''`, a.Org, str(r.Data, "category"), a.Org, a.Org, str(r.Data, "category")).Scan(&id, &en, &nb)
	if e == nil {
		category = Object{"id": id, "nameEn": en, "nameNb": nb}
	} else if e != sql.ErrNoRows {
		return nil, e
	}
	out["category"] = category

	substitutes := []Object{}
	for _, id := range substitutesOf(r.Data) {
		if p, e := recordByID(db, a.Org, id); e == nil {
			substitutes = append(substitutes, Object{"id": p.ID, "number": str(p.Data, "sku"), "title": p.Title, "status": p.Status})
		}
	}
	out["substitutes"] = substitutes

	scope, args := levelScope(db, a)
	l := levelsList(a)
	rows, e := db.Query(`SELECT `+l.Columns+` FROM `+l.From+` WHERE s.org=? AND s.product=?`+scope+` ORDER BY w.title,s.warehouse`, append([]any{a.Org, r.ID}, args...)...)
	if e != nil {
		return nil, e
	}
	if out["stock"], e = scanAll(rows, scanLevel(a)); e != nil {
		return nil, e
	}
	if out["reorder"], e = reorderRows(db, a.Org, r.ID); e != nil {
		return nil, e
	}
	if e = productPrices(db, a, r.ID, out); e != nil {
		return nil, e
	}
	if e = productFlow(db, a, r.ID, out); e != nil {
		return nil, e
	}
	out["claims"], out["free"] = []claim{}, 0
	if a.Role != "supplier" {
		claims, free, e := productClaims(db, a.Org, r.ID)
		if e != nil {
			return nil, e
		}
		out["claims"], out["free"] = claims[:min(len(claims), productRowsMax)], free
	}
	return out, productMonths(db, a, r.ID, out)
}

// productPrices adds every price of the product per list, the newest first; `current` is the one in force today.
func productPrices(db DB, a Actor, id string, out Object) error {
	today := todayString()
	rows, e := db.Query(`SELECT p.list,coalesce(l.title,p.list),p.price,p.currency,p.valid_from,
  p.valid_from=(SELECT max(q.valid_from) FROM prices q WHERE q.org=p.org AND q.list=p.list AND q.product=p.product AND q.valid_from<=?)
FROM prices p LEFT JOIN records l ON l.id=p.list WHERE p.org=? AND p.product=? ORDER BY l.number,p.list,p.valid_from DESC`, today, a.Org, id)
	if e != nil {
		return e
	}
	out["prices"], e = scanAll(rows, func(rows *sql.Rows) (any, error) {
		var list, title, currency, from string
		var price int64
		var current sql.NullBool
		e := rows.Scan(&list, &title, &price, &currency, &from, &current)
		return Object{"list": list, "title": title, "price": price, "currency": currency, "validFrom": from, "current": current.Bool}, e
	})
	return e
}

// productFlow adds the open order lines and the open purchase lines, the earliest first. Without
// supply.read or sales.read the matching list stays empty and says so by its permission in the client.
func productFlow(db DB, a Actor, id string, out Object) error {
	flow := func(name, from, columns string) error {
		rows, e := db.Query(`SELECT `+columns+` FROM `+from+` ORDER BY l.due,r.created,r.id LIMIT ?`, a.Org, id, productRowsMax)
		if e != nil {
			return e
		}
		out[name], e = scanAll(rows, func(rows *sql.Rows) (any, error) {
			var record, number, title, status, due string
			var quantity, covered int64
			e := rows.Scan(&record, &number, &title, &status, &due, &quantity, &covered)
			return Object{"id": record, "number": number, "party": title, "status": status, "due": due, "quantity": quantity, "covered": covered}, e
		})
		return e
	}
	demand := `order_lines l JOIN records r ON r.id=l.order_id LEFT JOIN records c ON c.id=r.customer WHERE l.org=? AND l.product=? AND r.status IN (` + openOrderStates + `) AND l.quantity>l.delivered`
	if e := flow("demand", demand, `r.id,r.number,coalesce(c.title,''),r.status,l.due,l.quantity-l.delivered,l.reserved`); e != nil {
		return e
	}
	supply := `purchase_lines l JOIN records r ON r.id=l.purchase_id LEFT JOIN records c ON c.id=r.supplier WHERE l.org=? AND l.product=? AND ` + `r.status IN (` + openPurchaseStates + `) AND l.quantity>l.received`
	if e := flow("supply", supply, `r.id,r.number,coalesce(c.title,''),r.status,l.due,l.quantity-l.received,0`); e != nil {
		return e
	}
	if !can(a, "supply.read") {
		out["supply"] = []any{}
	}
	return nil
}

// productMonths adds the units received and shipped in each of the last twelve months, oldest first.
func productMonths(db DB, a Actor, id string, out Object) error {
	first := monthStart(-11)
	scope, args := levelScope(db, a)
	rows, e := db.Query(`SELECT substr(s.at,1,7),sum(CASE WHEN s.kind='receipt' THEN s.quantity ELSE 0 END),sum(CASE WHEN s.kind='shipment' THEN -s.quantity ELSE 0 END)
FROM movements s WHERE s.org=? AND s.product=? AND s.at>=?`+scope+` GROUP BY 1`, append([]any{a.Org, id, first}, args...)...)
	if e != nil {
		return e
	}
	defer rows.Close()
	received, shipped := map[string]int64{}, map[string]int64{}
	for rows.Next() {
		var month string
		var in, sent int64
		if e = rows.Scan(&month, &in, &sent); e != nil {
			return e
		}
		received[month], shipped[month] = in, sent
	}
	months := []Object{}
	for i := -11; i <= 0; i++ {
		month := monthStart(i)
		months = append(months, Object{"month": month, "received": received[month[:7]], "shipped": shipped[month[:7]]})
	}
	out["months"] = months
	return rows.Err()
}
