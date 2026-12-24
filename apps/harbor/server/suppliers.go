package main

import (
	"database/sql"
	"net/mail"
	"strconv"
	"strings"
)

// Suppliers (H30): the form's rules, the columns of the list and the supplier page. On time means
// what the delivery report means by it (supplierPurchases): complete by the day the purchase was due.

const supplierRowsMax = 100 // rows of each table on the supplier page

func supplierFields() []Field {
	return []Field{
		field("title", say("Supplier name", "Leverandørnavn"), "").is("text"),
		field("currency", say("Currency", "Valuta"), say("NOK or EUR: what the supplier charges in.", "NOK eller EUR: valutaen leverandøren tar betalt i.")).is("choice"),
		field("leadDays", say("Lead time (days)", "Leveringstid (dager)"), say("From placement to delivery, 0 to 365.", "Fra bestilling til levering, 0 til 365.")).is("integer"),
		field("minOrder", say("Minimum order", "Minstekjøp"), say("Units per product, at least 1.", "Enheter per produkt, minst 1.")).is("quantity"),
		optional("contact", say("Contact", "Kontakt"), "").is("text"),
		optional("email", say("Email", "E-post"), "").is("text"),
		optional("phone", say("Phone", "Telefon"), "").is("text"),
	}
}

const supplierRoles = "procurement manager"

func supplierActions() []Action {
	return []Action{
		entry("edit", text("Edit supplier", "Rediger leverandør"), text("Change the terms and the contact. Purchases already made keep theirs.", "Endre vilkår og kontakt. Innkjøp som alt er laget, beholder sine."), supplierRoles, "active", supplierFields()...),
	}
}

func createSupplierAction() Action {
	return entry("create", text("New supplier", "Ny leverandør"), text("Add a supplier that can be invited to offers and bought from.", "Legg til en leverandør som kan inviteres til tilbud og kjøpes fra."), supplierRoles, "", supplierFields()...)
}

// supplierData checks the form and writes it into data, reporting every problem at once.
func (o Operation) supplierData(self string, data Object) error {
	f := map[string]string{}
	for k, v := range o.command.Fields {
		f[k] = strings.TrimSpace(v)
	}
	problems := map[string]string{}
	if len([]rune(f["title"])) > 160 {
		problems["title"] = say("Enter a name of at most 160 characters.", "Skriv et navn på høyst 160 tegn.")
	} else {
		var taken int
		if e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='suppliers' AND id!=? AND lower(title)=lower(?)`, o.actor.Org, self, f["title"]).Scan(&taken); e != nil {
			return e
		}
		if taken > 0 {
			problems["title"] = say("Another supplier already has this name.", "En annen leverandør har alt dette navnet.")
		}
	}
	if !contains([]string{"NOK", "EUR"}, f["currency"]) {
		problems["currency"] = say("Choose NOK or EUR.", "Velg NOK eller EUR.")
	}
	lead, _ := strconv.ParseInt(f["leadDays"], 10, 64)
	if lead < 0 || lead > 365 {
		problems["leadDays"] = say("Enter a whole number from 0 to 365.", "Skriv et helt tall fra 0 til 365.")
	}
	least, _ := strconv.ParseInt(f["minOrder"], 10, 64)
	if least < 1 || least > 1_000_000 {
		problems["minOrder"] = say("Enter a whole number from 1 to 1 000 000.", "Skriv et helt tall fra 1 til 1 000 000.")
	}
	if v := f["email"]; v != "" {
		if a, e := mail.ParseAddress(v); e != nil || a.Address != v {
			problems["email"] = say("Enter an email address.", "Skriv en e-postadresse.")
		}
	}
	for _, k := range []string{"contact", "phone"} {
		if len([]rune(f[k])) > 100 {
			problems[k] = say("Use at most 100 characters.", "Bruk høyst 100 tegn.")
		}
	}
	if e := fieldProblems(problems); e != nil {
		return e
	}
	data["currency"], data["leadDays"], data["minOrder"] = f["currency"], lead, least
	for _, k := range []string{"contact", "email", "phone"} {
		if f[k] == "" {
			delete(data, k)
		} else {
			data[k] = f[k]
		}
	}
	return nil
}

// fieldProblems is the 422 of a form: nil without problems, one message for one problem.
func fieldProblems(problems map[string]string) error {
	switch len(problems) {
	case 0:
		return nil
	case 1:
		for k, m := range problems {
			return invalid(k, m)
		}
	}
	return &Problem{Status: 422, Code: "validation", Message: sayf("Correct the %d fields marked below.", "Rett de %d feltene som er merket nedenfor.", len(problems)), Fields: problems}
}

func (o Operation) createSupplier() (Record, error) {
	data := Object{"buyer": o.actor.ID}
	if e := o.supplierData("", data); e != nil {
		return Record{}, e
	}
	r, e := o.add("suppliers", strings.TrimSpace(o.command.Fields["title"]), "active", "", "", "", data)
	if e != nil {
		return r, e
	}
	r.Supplier = r.ID // a supplier's own record is in its own scope
	return r, o.save(&r)
}

func (o Operation) changeSupplier(r Record) (Record, error) {
	if e := o.supplierData(r.ID, r.Data); e != nil {
		return r, e
	}
	r.Title = strings.TrimSpace(o.command.Fields["title"])
	return r, o.save(&r)
}

type supplierRow struct {
	Row
	LeadDays      int64 `json:"leadDays"`
	Due           int64 `json:"due"` // purchases due in the last twelve months
	OnTime        int64 `json:"onTime"`
	OpenPurchases int64 `json:"openPurchases"`
}

func supplierRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	ranking, e := supplierRanking(db, a.Org, monthStart(-11), dayFrom(-1))
	if e != nil {
		return nil, e
	}
	score := map[string]*onTimeRow{}
	for _, r := range ranking {
		score[r.Key] = r
	}
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := supplierRow{Row: item.(Row)}
		if s := score[row.ID]; s != nil {
			row.Due, row.OnTime = s.Due, s.OnTime
		}
		if e := db.QueryRow(`SELECT coalesce(json_extract(data,'$.leadDays'),0),(SELECT count(*) FROM records p WHERE p.org=records.org AND p.kind='purchases' AND p.supplier=records.id AND p.status IN (`+openPurchaseStates+`)) FROM records WHERE org=? AND id=?`, a.Org, row.ID).Scan(&row.LeadDays, &row.OpenPurchases); e != nil {
			return nil, e
		}
		out = append(out, row)
	}
	return out, nil
}

// supplierView is the typed block of the supplier page, for the people of the organisation only.
func supplierView(db DB, a Actor, r Record) (Object, error) {
	out := Object{"number": "", "currency": firstNonEmpty(str(r.Data, "currency"), "NOK"), "leadDays": num(r.Data, "leadDays"), "minOrder": num(r.Data, "minOrder"),
		"contact": str(r.Data, "contact"), "email": str(r.Data, "email"), "phone": str(r.Data, "phone")}
	var number string
	var products int64
	if e := db.QueryRow(`SELECT number,(SELECT count(*) FROM records p WHERE p.org=records.org AND p.kind='products' AND p.status='active' AND json_extract(p.data,'$.preferredSupplier')=records.id) FROM records WHERE org=? AND id=?`, a.Org, r.ID).Scan(&number, &products); e != nil {
		return nil, e
	}
	out["number"], out["products"] = number, products

	months, due, onTime, e := supplierMonths(db, a.Org, r.ID)
	if e != nil {
		return nil, e
	}
	out["months"], out["due"], out["onTime"] = months, due, onTime
	if out["lead"], e = supplierLead(db, a.Org, r.ID); e != nil {
		return nil, e
	}
	rows, e := db.Query(`SELECT r.id,r.number,l.product,coalesce(p.title,l.product),coalesce(p.number,''),l.quantity,l.cost,coalesce(nullif(r.currency,''),'NOK'),`+strings.ReplaceAll(strings.ReplaceAll(placedDay, "data", "r.data"), "created", "r.created")+` day
FROM records r JOIN purchase_lines l ON l.purchase_id=r.id LEFT JOIN records p ON p.id=l.product WHERE r.org=? AND r.kind='purchases' AND r.supplier=? AND r.`+orderedPurchase+` ORDER BY day DESC,r.id,l.line LIMIT ?`, a.Org, r.ID, supplierRowsMax)
	if e != nil {
		return nil, e
	}
	if out["prices"], e = scanAll(rows, func(rows *sql.Rows) (any, error) {
		var id, number, product, title, sku, currency, day string
		var quantity, cost int64
		e := rows.Scan(&id, &number, &product, &title, &sku, &quantity, &cost, &currency, &day)
		return Object{"id": id, "number": number, "product": product, "title": title, "sku": sku, "quantity": quantity, "cost": cost, "currency": currency, "date": day}, e
	}); e != nil {
		return nil, e
	}
	documents := func(kind string) (any, error) {
		rows, e := db.Query(`SELECT id,number,title,status,date,amount,coalesce(nullif(currency,''),'NOK') FROM records WHERE org=? AND kind=? AND supplier=? ORDER BY date DESC,id LIMIT ?`, a.Org, kind, r.ID, supplierRowsMax)
		if e != nil {
			return nil, e
		}
		return scanAll(rows, func(rows *sql.Rows) (any, error) {
			var id, number, title, status, date, currency string
			var amount int64
			e := rows.Scan(&id, &number, &title, &status, &date, &amount, &currency)
			return Object{"id": id, "number": number, "title": title, "status": status, "date": date, "amount": amount, "currency": currency}, e
		})
	}
	if out["purchases"], e = documents("purchases"); e != nil {
		return nil, e
	}
	out["offers"], e = documents("offers")
	return out, e
}

// supplierMonths counts, for each of the last twelve months, the purchases due and those on time.
func supplierMonths(db DB, org, supplier string) ([]Object, int64, int64, error) {
	rows, e := db.Query(`SELECT substr(due,1,7),count(*),sum(ontime) FROM (`+supplierPurchases+`) WHERE supplier=? GROUP BY 1`, org, org, monthStart(-11), dayFrom(-1), supplier)
	if e != nil {
		return nil, 0, 0, e
	}
	defer rows.Close()
	due, onTime := map[string]int64{}, map[string]int64{}
	var allDue, allOnTime int64
	for rows.Next() {
		var month string
		var n, ok int64
		if e = rows.Scan(&month, &n, &ok); e != nil {
			return nil, 0, 0, e
		}
		due[month], onTime[month] = n, ok
		allDue += n
		allOnTime += ok
	}
	months := []Object{}
	for i := -11; i <= 0; i++ {
		month := monthStart(i)
		months = append(months, Object{"month": month, "due": due[month[:7]], "onTime": onTime[month[:7]]})
	}
	return months, allDue, allOnTime, rows.Err()
}

// supplierLead is the measured lead time: calendar days from placement to the last receipt of the
// purchases that came complete in the last twelve months. Count 0: nothing measured.
func supplierLead(db DB, org, supplier string) (Object, error) {
	var count int64
	var least, most, average sql.NullFloat64
	e := db.QueryRow(`SELECT count(*),min(d),max(d),avg(d) FROM (
SELECT julianday((SELECT max(substr(coalesce(json_extract(c.data,'$.receivedAt'),c.created),1,10)) FROM records c WHERE c.org=p.org AND c.kind='receipts' AND c.parent=p.id))-julianday(substr(json_extract(p.data,'$.placedAt'),1,10)) d
FROM records p WHERE p.org=? AND p.kind='purchases' AND p.supplier=? AND p.status='received' AND p.date>=?) WHERE d IS NOT NULL AND d>=0`, org, supplier, monthStart(-11)).Scan(&count, &least, &most, &average)
	return Object{"count": count, "min": int64(least.Float64), "max": int64(most.Float64), "average": int64(average.Float64 + 0.5)}, e
}
