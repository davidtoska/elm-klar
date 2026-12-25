package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"regexp"
	"strconv"
	"strings"
)

// The catalogue (H28): the category tree, the product form's rules, discontinuing, substitutes,
// reorder points, and what the product page shows. A product stores the path of its category in
// English (`data.category`); the commands name a category by its id.

const (
	maxSubstitutes = 5
	maxProductTags = 10
	productRowsMax = 100 // open demand and supply rows the product page lists
)

var vatRates = []string{"0", "1200", "1500", "2500"}

func productFields() []Field {
	return []Field{
		field("title", say("Product name", "Produktnavn"), "").is("text"),
		field("sku", "SKU", say("Unique within this organization.", "Unik i organisasjonen.")).is("text"),
		field("category", say("Category", "Kategori"), say("The id of a category at the lowest level.", "Id for en kategori på det laveste nivået.")).is("text"),
		field("price", say("Price", "Pris"), say("Standard price per unit; a changed price is valid from today.", "Standardpris per enhet; en endret pris gjelder fra i dag.")).money(""),
		optional("cost", say("Unit cost", "Enhetskostnad"), say("What the preferred supplier charges.", "Det den foretrukne leverandøren tar.")).money(""),
		field("currency", say("Currency", "Valuta"), say("NOK or EUR", "NOK eller EUR")).is("choice"),
		optional("ean", "EAN-13", say("Empty: made from the SKU.", "Tomt: lages av SKU-en.")).is("text"),
		optional("vatBp", say("VAT rate (basis points)", "Mva.-sats (basispunkter)"), say("One of "+strings.Join(vatRates, ", ")+".", "En av "+strings.Join(vatRates, ", ")+".")).is("integer"),
		optional("unit", say("Unit", "Enhet"), say("pcs, kit, box", "pcs, kit eller box")).is("text"),
		optional("packSize", say("Pack size", "Pakningsstørrelse"), say("Units in one package.", "Enheter i én pakning.")).is("quantity"),
		optional("supplier", say("Preferred supplier", "Foretrukket leverandør"), "").lookup("suppliers"),
		optional("tags", say("Tags (JSON)", "Stikkord (JSON)"), say("A list of words.", "En liste med ord.")).is("json"),
		optional("substitutes", say("Substitutes (JSON)", "Erstatninger (JSON)"), say("A list of product ids, the best one first.", "En liste med produkt-id-er, den beste først.")).is("json"),
		optional("reorder", say("Reorder points (JSON)", "Bestillingspunkter (JSON)"), "[{warehouse,point,quantity}]").is("json"),
	}
}

func productActions() []Action {
	const who = "procurement manager"
	return []Action{
		entry("edit", text("Edit product", "Rediger produkt"), text("Change the catalogue entry. Quotations and orders keep the price they were made with.", "Endre katalogposten. Tilbud og ordrer beholder prisen de ble laget med."), who, "active|discontinued", productFields()...),
		entry("discontinue", text("Discontinue", "Utgå produktet"), text("The product can no longer be offered, ordered or replenished. Stock and open orders stay as they are.", "Produktet kan ikke lenger tilbys, bestilles eller etterfylles. Lager og åpne ordrer blir som de er."), who, "active", optional("substitute", say("Substitute", "Erstatning"), say("What to offer instead.", "Hva som skal tilbys i stedet.")).lookup("products"), reasonField),
		entry("set-substitutes", text("Set substitutes", "Velg erstatninger"), text("Up to five active products to offer instead, the best one first.", "Opptil fem aktive produkter som kan tilbys i stedet, det beste først."), who, "active|discontinued", field("substitutes", say("Substitutes (JSON)", "Erstatninger (JSON)"), say("A list of product ids; an empty list removes them.", "En liste med produkt-id-er; en tom liste fjerner dem.")).is("json")),
		entry("set-reorder", text("Set reorder points", "Sett bestillingspunkter"), text("Replace the reorder point and quantity per warehouse.", "Erstatt bestillingspunkt og antall per lager."), who, "active|discontinued", field("reorder", say("Reorder points (JSON)", "Bestillingspunkter (JSON)"), "[{warehouse,point,quantity}]").is("json")),
		productTransferAction(),
	}
}

var skuFormat = regexp.MustCompile(`^[A-Z0-9][A-Z0-9-]{1,29}$`)

// validEAN reports whether code is an EAN-13 with a right check digit.
func validEAN(code string) bool {
	if len(code) != 13 {
		return false
	}
	for _, c := range code {
		if c < '0' || c > '9' {
			return false
		}
	}
	return ean13(code[:12]) == code
}

// productEAN is the code a scanner reads for a product: its own, else the one made from the SKU.
func productEAN(data Object) string {
	if code := str(data, "ean"); code != "" {
		return code
	}
	return eanOf(str(data, "sku"))
}

// substitutesOf are the ids of the products to offer instead, the best one first.
func substitutesOf(data Object) []string {
	if ids := stringsIn(data, "substitutes"); len(ids) > 0 {
		return ids
	}
	if id := str(data, "substitute"); id != "" {
		return []string{id}
	}
	return []string{}
}

// productData checks the form and writes it into data, reporting every problem at once.
// self is the product's own id on an edit, "" on a create.
func (o Operation) productData(self string, data Object) error {
	f := o.command.Fields
	problems := map[string]string{}
	was := struct {
		price, cost int64
		currency    string
	}{num(data, "price"), num(data, "cost"), str(data, "currency")}
	if name := strings.TrimSpace(f["title"]); len([]rune(name)) > 160 {
		problems["title"] = say("Enter a name of at most 160 characters.", "Skriv et navn på høyst 160 tegn.")
	}
	sku := strings.ToUpper(strings.TrimSpace(f["sku"]))
	if !skuFormat.MatchString(sku) {
		problems["sku"] = say("Use 2 to 30 letters, digits and hyphens.", "Bruk 2 til 30 bokstaver, sifre og bindestreker.")
	} else if taken, e := o.productWhere(self, `number=?`, sku); e != nil {
		return e
	} else if taken {
		problems["sku"] = say("This SKU already exists.", "Denne SKU-en finnes fra før.")
	}
	path, e := o.leafCategory(f["category"])
	if e != nil {
		return e
	}
	if path == "" {
		problems["category"] = say("Choose a category at the lowest level.", "Velg en kategori på det laveste nivået.")
	}
	if price, _ := strconv.ParseInt(f["price"], 10, 64); price < 1 || price > 100_000_000 {
		problems["price"] = say("Enter a price above zero, at most 1 000 000.", "Skriv en pris over null, høyst 1 000 000.")
	} else {
		data["price"] = price
	}
	if v := f["cost"]; v != "" {
		if cost, _ := strconv.ParseInt(v, 10, 64); cost < 0 || cost > 100_000_000 {
			problems["cost"] = say("Enter a cost from 0 to 1 000 000.", "Skriv en kostnad fra 0 til 1 000 000.")
		} else {
			data["cost"] = cost
		}
	}
	if !contains([]string{"NOK", "EUR"}, f["currency"]) {
		problems["currency"] = say("Choose NOK or EUR.", "Velg NOK eller EUR.")
	}
	ean := strings.TrimSpace(f["ean"])
	if ean == "" {
		ean = eanOf(sku)
	}
	if !validEAN(ean) {
		problems["ean"] = say("Enter the thirteen digits of a valid EAN-13.", "Skriv de tretten sifrene i en gyldig EAN-13.")
	} else if taken, e := o.productWhere(self, `json_extract(data,'$.ean')=?`, ean); e != nil {
		return e
	} else if taken {
		problems["ean"] = say("Another product already has this EAN.", "Et annet produkt har alt denne EAN-koden.")
	}
	if v := f["vatBp"]; v != "" {
		if !contains(vatRates, v) {
			problems["vatBp"] = say("Choose 0, 12, 15 or 25 %.", "Velg 0, 12, 15 eller 25 %.")
		} else {
			data["vatBp"], _ = strconv.ParseInt(v, 10, 64)
		}
	} else if _, known := data["vatBp"]; !known {
		data["vatBp"] = 2500
	}
	if v := f["unit"]; v != "" {
		if !contains([]string{"pcs", "kit", "box"}, v) {
			problems["unit"] = say("Choose pcs, kit or box.", "Velg pcs, kit eller box.")
		} else {
			data["unit"] = v
		}
	}
	if v := f["packSize"]; v != "" {
		if size, _ := strconv.ParseInt(v, 10, 64); size < 1 || size > 10_000 {
			problems["packSize"] = say("Enter a whole number from 1 to 10 000.", "Skriv et helt tall fra 1 til 10 000.")
		} else {
			data["packSize"] = size
		}
	}
	if v := f["supplier"]; v != "" {
		if s, e := o.sameKind(v, "suppliers"); e != nil || s.Status != "active" {
			problems["supplier"] = say("Choose an active supplier.", "Velg en aktiv leverandør.")
		} else {
			data["preferredSupplier"] = v
		}
	}
	if v := f["tags"]; v != "" {
		tags, problem := productTags(v)
		if problem != "" {
			problems["tags"] = problem
		} else {
			data["tags"] = tags
		}
	}
	switch len(problems) {
	case 0:
		// The same rule as for a price change; a product that is not priced anew keeps what it has.
		if price, cost := num(data, "price"), num(data, "cost"); price != was.price || cost != was.cost || f["currency"] != was.currency {
			if below := belowCost(price, cost, f["currency"]); below != "" {
				return invalid("price", below)
			}
		}
	case 1:
		for k, m := range problems {
			return invalid(k, m)
		}
	default:
		return &Problem{Status: 422, Code: "validation", Message: sayf("Correct the %d fields marked below.", "Rett de %d feltene som er merket nedenfor.", len(problems)), Fields: problems}
	}
	data["sku"], data["category"], data["currency"], data["ean"] = sku, path, f["currency"], ean
	return nil
}

func productTags(raw string) ([]string, string) {
	var typed []string
	if json.Unmarshal([]byte(raw), &typed) != nil {
		return nil, say("Send the tags as a JSON list of words.", "Send stikkordene som en JSON-liste med ord.")
	}
	tags := []string{}
	for _, t := range typed {
		t = strings.TrimSpace(t)
		if len([]rune(t)) > 30 {
			return nil, say("A tag has at most 30 characters.", "Et stikkord har høyst 30 tegn.")
		}
		if t != "" && !contains(tags, t) {
			tags = append(tags, t)
		}
	}
	if len(tags) > maxProductTags {
		return nil, say("Use at most ten tags.", "Bruk høyst ti stikkord.")
	}
	return tags, ""
}

// productWhere reports whether another product of the organisation meets the condition.
func (o Operation) productWhere(self, condition string, arg any) (bool, error) {
	var n int
	e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='products' AND id!=? AND `+condition, o.actor.Org, self, arg).Scan(&n)
	return n > 0, e
}

// leafCategory is the path of a category that has no children, "" for any other id.
func (o Operation) leafCategory(id string) (string, error) {
	var path string
	e := o.db.QueryRow(`SELECT path FROM categories c WHERE c.org=? AND c.id=? AND NOT EXISTS (SELECT 1 FROM categories k WHERE k.org=c.org AND k.parent=c.id)`, o.actor.Org, id).Scan(&path)
	if e == sql.ErrNoRows {
		return "", nil
	}
	return path, e
}

func (o Operation) createProduct() (Record, error) {
	data := Object{"unit": "pcs"}
	if e := o.productData("", data); e != nil {
		return Record{}, e
	}
	if e := o.typedSubstitutes(&Record{Data: data}); e != nil {
		return Record{}, e
	}
	r, e := o.add("products", strings.TrimSpace(o.command.Fields["title"]), "active", "", "", "", data)
	if e != nil {
		return r, e
	}
	if e = o.standardPrice(r); e != nil {
		return r, e
	}
	if o.command.Fields["reorder"] != "" {
		_, _, e = o.writeReorder(r)
	}
	return r, e
}

func (o Operation) changeProduct(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "transfer":
		return o.transferProduct(r)
	case "edit":
		price, currency := num(r.Data, "price"), str(r.Data, "currency")
		if e := o.productData(r.ID, r.Data); e != nil {
			return r, e
		}
		if e := o.typedSubstitutes(&r); e != nil {
			return r, e
		}
		r.Title = strings.TrimSpace(f["title"])
		if e := o.save(&r); e != nil {
			return r, e
		}
		if num(r.Data, "price") != price || str(r.Data, "currency") != currency {
			if e := o.standardPrice(r); e != nil {
				return r, e
			}
		}
		if f["reorder"] == "" {
			return r, nil
		}
		before, after, e := o.writeReorder(r)
		if e == nil && before != after {
			e = o.auditReorder(r, before, after)
		}
		return r, e
	case "discontinue":
		if id := f["substitute"]; id != "" {
			ids := []string{id}
			for _, old := range substitutesOf(r.Data) {
				if old != id && len(ids) < maxSubstitutes {
					ids = append(ids, old)
				}
			}
			if e := o.substitutes(&r, ids, "substitute"); e != nil {
				return r, e
			}
		}
		r.Status = "discontinued"
		r.Data["discontinuedAt"] = todayString()
	case "set-substitutes":
		if e := o.typedSubstitutes(&r); e != nil {
			return r, e
		}
	case "set-reorder":
		before, after, e := o.writeReorder(r)
		if e != nil {
			return r, e
		}
		// The points are rows of their own; the product's revision still moves, so two people see each other.
		if e = saveRecord(o.db, &r); e != nil {
			return r, e
		}
		return r, o.auditReorder(r, before, after)
	default:
		return r, fail(422, "action", say("Unsupported action.", "Handlingen støttes ikke."))
	}
	return r, o.save(&r)
}

func (o Operation) auditReorder(r Record, before, after string) error {
	return appendAuditDetail(o.db, o.actor, o.command.ID, "set-reorder", r, "Reorder points", changesOf(Object{"reorder": before}, Object{"reorder": after}))
}

// typedSubstitutes stores the `substitutes` field; without one nothing changes.
func (o Operation) typedSubstitutes(r *Record) error {
	raw := o.command.Fields["substitutes"]
	if raw == "" {
		return nil
	}
	var ids []string
	if json.Unmarshal([]byte(raw), &ids) != nil {
		return invalid("substitutes", say("Send the substitutes as a JSON list of product ids.", "Send erstatningene som en JSON-liste med produkt-id-er."))
	}
	return o.substitutes(r, ids, "substitutes")
}

// substitutes stores what to offer instead: other active products, each once.
func (o Operation) substitutes(r *Record, ids []string, key string) error {
	if len(ids) > maxSubstitutes {
		return invalid(key, say("Choose at most five substitutes.", "Velg høyst fem erstatninger."))
	}
	seen := map[string]bool{}
	for _, id := range ids {
		if id == r.ID {
			return invalid(key, say("A product cannot replace itself.", "Et produkt kan ikke erstatte seg selv."))
		}
		p, e := o.sameKind(id, "products")
		if e != nil {
			return invalid(key, say("Choose a product of this organisation.", "Velg et av organisasjonens produkter."))
		}
		if p.Status != "active" {
			return invalid(key, p.Title+say(" is discontinued.", " er utgått."))
		}
		if seen[id] {
			return invalid(key, p.Title+say(" is chosen twice.", " er valgt to ganger."))
		}
		seen[id] = true
	}
	delete(r.Data, "substitute")
	delete(r.Data, "substitutes")
	if len(ids) > 0 {
		r.Data["substitutes"] = ids
	}
	return nil
}

// standardPrice writes the product's price into the standard list, valid from today; the rows
// before it stay as the price history.
func (o Operation) standardPrice(r Record) error {
	list := o.actor.Org + "-pricelist-standard"
	l, e := o.sameKind(list, "price-lists")
	if e != nil || str(l.Data, "currency") != str(r.Data, "currency") {
		return nil // no standard list, or one in another currency: the product's own price is used
	}
	_, e = o.db.Exec(`INSERT INTO prices(org,list,product,price,currency,valid_from) VALUES(?,?,?,?,?,?)
ON CONFLICT(org,list,product,valid_from) DO UPDATE SET price=excluded.price, currency=excluded.currency`, o.actor.Org, list, r.ID, num(r.Data, "price"), str(r.Data, "currency"), todayString())
	return e
}

// reorderRow is one warehouse's reorder point of a product.
type reorderRow struct {
	Warehouse string `json:"warehouse"`
	Title     string `json:"title"`
	Point     int64  `json:"point"`
	Quantity  int64  `json:"quantity"`
}

// writeReorder replaces the reorder rows with the `reorder` field and gives both as text.
func (o Operation) writeReorder(r Record) (string, string, error) {
	var rows []reorderRow
	if json.Unmarshal([]byte(o.command.Fields["reorder"]), &rows) != nil {
		return "", "", invalid("reorder", say("Send the reorder points as a JSON list.", "Send bestillingspunktene som en JSON-liste."))
	}
	problems := map[string]string{}
	seen := map[string]bool{}
	for i, row := range rows {
		key := fmt.Sprintf("reorder.%d.", i)
		if _, e := o.sameKind(row.Warehouse, "warehouses"); e != nil {
			problems[key+"warehouse"] = say("Choose a warehouse.", "Velg et lager.")
		} else if seen[row.Warehouse] {
			problems[key+"warehouse"] = say("This warehouse is already in the list.", "Lageret står alt i listen.")
		}
		seen[row.Warehouse] = true
		if row.Point < 0 || row.Point > 1_000_000 {
			problems[key+"point"] = say("Enter a whole number from 0 to 1 000 000.", "Skriv et helt tall fra 0 til 1 000 000.")
		}
		if row.Quantity < 1 || row.Quantity > 1_000_000 {
			problems[key+"quantity"] = say("Enter a whole number from 1 to 1 000 000.", "Skriv et helt tall fra 1 til 1 000 000.")
		}
	}
	if len(problems) > 0 {
		return "", "", &Problem{Status: 422, Code: "validation", Message: say("Correct the reorder points marked below.", "Rett bestillingspunktene som er merket nedenfor."), Fields: problems}
	}
	before, e := reorderText(o.db, o.actor.Org, r.ID)
	if e != nil {
		return "", "", e
	}
	if _, e = o.db.Exec(`DELETE FROM reorder WHERE org=? AND product=?`, o.actor.Org, r.ID); e != nil {
		return "", "", e
	}
	for _, row := range rows {
		if _, e = o.db.Exec(`INSERT INTO reorder(org,product,warehouse,point,quantity,supplier) VALUES(?,?,?,?,?,?)`, o.actor.Org, r.ID, row.Warehouse, row.Point, row.Quantity, str(r.Data, "preferredSupplier")); e != nil {
			return "", "", e
		}
	}
	after, e := reorderText(o.db, o.actor.Org, r.ID)
	return before, after, e
}

func reorderRows(db DB, org, product string) ([]reorderRow, error) {
	rows, e := db.Query(`SELECT o.warehouse,coalesce(w.title,o.warehouse),o.point,o.quantity FROM reorder o LEFT JOIN records w ON w.id=o.warehouse WHERE o.org=? AND o.product=? ORDER BY 2,1`, org, product)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []reorderRow{}
	for rows.Next() {
		var r reorderRow
		if e = rows.Scan(&r.Warehouse, &r.Title, &r.Point, &r.Quantity); e != nil {
			return nil, e
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func reorderText(db DB, org, product string) (string, error) {
	rows, e := reorderRows(db, org, product)
	parts := []string{}
	for _, r := range rows {
		parts = append(parts, fmt.Sprintf("%s: %d / %d", r.Title, r.Point, r.Quantity))
	}
	return strings.Join(parts, ", "), e
}

// insteadOf names the first active substitute of a discontinued product, for the message that refuses it.
func (o Operation) insteadOf(p Record) string {
	for _, id := range substitutesOf(p.Data) {
		if s, e := o.sameKind(id, "products"); e == nil && s.Status == "active" {
			return say(" Offer ", " Tilby ") + str(s.Data, "sku") + " " + s.Title + say(" instead.", " i stedet.")
		}
	}
	return ""
}
