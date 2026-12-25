package main

// Customers (H10): the full create and edit, sites with a structured access window, hold and
// release, the exposure the detail page shows against the credit limit, and the computed columns
// of the customer list. Later kinds copy this file's shape; it is not a framework.

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"regexp"
	"strconv"
	"strings"
)

// standardTerms are the days a customer without terms of its own has to pay.
const standardTerms = 30

// termsOf are the payment terms of a customer: its own, also 0 days, else the standard.
func termsOf(customer Object) int64 {
	if _, own := customer["paymentTerms"]; own {
		return num(customer, "paymentTerms")
	}
	return standardTerms
}

var customerSegments = []string{"private", "public", "education", "health", "export"}

// customerFields are the fields of `create` and `edit`, in form order.
func customerFields() []Field {
	return []Field{
		field("title", say("Customer name", "Kundenavn"), "").is("text"),
		field("orgNumber", say("Organisation number", "Organisasjonsnummer"), say("Nine digits, checked with modulus 11.", "Ni sifre, kontrollert med modulus 11.")).is("text"),
		optional("segment", say("Segment", "Segment"), say("One of "+strings.Join(customerSegments, ", ")+".", "En av "+strings.Join(customerSegments, ", ")+".")).is("text"),
		optional("email", say("Contact email", "E-post til kontakten"), say("Synthetic addresses only.", "Bare oppdiktede adresser.")).is("text"),
		optional("priceList", say("Price list", "Prisliste"), say("A price list id; empty uses the standard list.", "Id for en prisliste; tomt bruker standardlisten.")).is("text"),
		optional("paymentTerms", say("Payment terms (days)", "Betalingsfrist (dager)"), say("0 to 120. Empty: 30 days.", "0 til 120. Tomt: 30 dager.")).is("integer"),
		optional("creditLimit", say("Credit limit (minor units)", "Kredittgrense (i øre)"), say("0 means no limit.", "0 betyr ingen grense.")).money(""),
		optional("currency", say("Currency", "Valuta"), say("NOK or EUR", "NOK eller EUR")).is("choice"),
		optional("vatExempt", say("VAT exempt", "Fritatt for mva."), say("true or false", "true eller false")).is("text"),
		optional("vatReason", say("VAT exemption reason", "Grunn til mva.-fritaket"), say("Required when exempt.", "Må fylles ut når kunden er fritatt.")).is("text"),
		optional("language", say("Document language", "Språk på dokumenter"), say("nb or en", "nb eller en")).is("text"),
		optional("warehouse", say("Default warehouse", "Standardlager"), "").lookup("warehouses"),
		optional("accountManager", say("Account manager", "Kundeansvarlig"), "").lookup(colleagues),
		optional("sites", say("Sites (JSON)", "Steder (JSON)"), "[{id,name,address,postcode,contact,access}]").is("json"),
	}
}

func customerActions() []Action {
	return []Action{
		entry("edit", text("Edit customer", "Rediger kunde"), text("Change the account. The organisation number stays unique in the organisation.", "Endre kunden. Organisasjonsnummeret er fortsatt unikt i organisasjonen."), "sales commercial", "active|on hold", customerFields()...),
		entry("set-sites", text("Set delivery sites", "Sett leveringssteder"), text("Replace the delivery sites. Access is a day range and hours, for example \"Weekdays 09:00-16:00\".", "Erstatt leveringsstedene. Tilgangen er dager og klokkeslett, for eksempel \"Weekdays 09:00-16:00\"."), "sales commercial", "active|on hold", field("sites", say("Sites (JSON)", "Steder (JSON)"), "[{id,name,address,postcode,contact,access}]").is("json")),
		entry("edit-site", text("Update site contact", "Oppdater stedskontakt"), text("Repair the contact or access instructions before preparing the offer.", "Rett kontakten eller tilgangen før tilbudet lages."), "sales commercial", "active|on hold", field("site", say("Site", "Sted"), say("Choose a delivery location.", "Velg et leveringssted.")).is("choice"), field("contact", say("Site contact", "Stedskontakt"), say("Name of the receiving contact.", "Navnet på den som tar imot.")).is("text"), field("access", say("Access instructions", "Tilgang til stedet"), say("Permitted delivery window and restrictions.", "Når det kan leveres, og hva som er begrenset.")).is("text")),
		entry("hold", text("Put on hold", "Sperr kunden"), text("New orders for this customer wait for finance until the hold is released.", "Nye ordrer for kunden venter på økonomi til sperren er opphevet."), "commercial finance manager", "active", reasonField),
		entry("release", text("Release hold", "Opphev sperren"), text("Orders for this customer may be confirmed again.", "Ordrer for kunden kan bekreftes igjen."), "commercial finance manager", "on hold", reasonField),
		entry(tourAction, text("Start the tour again", "Start omvisningen på nytt"), text("Demo only: makes a new copy of the request for twelve locations. Everything from earlier rounds stays, also what they reserved of the stock.", "Bare i demoen: lager en ny kopi av forespørselen om tolv steder. Alt fra tidligere runder blir stående, også det de reserverte av lageret."), "sales commercial", "active"),
	}
}

// validOrgNumber is the Norwegian organisation number check: nine digits, weights 3 2 7 6 5 4 3 2,
// check digit 11 - sum mod 11 (11 gives 0, 10 is never valid).
func validOrgNumber(raw string) (string, bool) {
	digits := strings.ReplaceAll(strings.TrimSpace(raw), " ", "")
	if len(digits) != 9 {
		return digits, false
	}
	sum := 0
	for k, w := range []int{3, 2, 7, 6, 5, 4, 3, 2} {
		d := digits[k]
		if d < '0' || d > '9' {
			return digits, false
		}
		sum += int(d-'0') * w
	}
	if digits[8] < '0' || digits[8] > '9' {
		return digits, false
	}
	check := 11 - sum%11
	if check == 11 {
		check = 0
	}
	return digits, check < 10 && int(digits[8]-'0') == check
}

// customerData checks the account fields and writes them into data. self is the customer's own id
// on edit (its own number is not a duplicate), empty on create.
func (o Operation) customerData(self string, data Object) error {
	f := o.command.Fields
	name := strings.TrimSpace(f["title"])
	if name == "" || len(name) > 160 {
		return invalid("title", say("Enter a name of at most 160 characters.", "Skriv et navn på høyst 160 tegn."))
	}
	number, ok := validOrgNumber(f["orgNumber"])
	if !ok {
		return invalid("orgNumber", say("Enter a valid nine-digit organisation number.", "Skriv et gyldig organisasjonsnummer på ni sifre."))
	}
	var n int
	if e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='customers' AND id!=? AND json_extract(data,'$.orgNumber')=?`, o.actor.Org, self, number).Scan(&n); e != nil {
		return e
	}
	if n > 0 {
		return invalid("orgNumber", say("Another customer already has this organisation number.", "En annen kunde har alt dette organisasjonsnummeret."))
	}
	data["orgNumber"] = number
	if s := f["segment"]; s != "" {
		if !contains(customerSegments, s) {
			return invalid("segment", say("Choose a known segment.", "Velg et segment som finnes."))
		}
		data["segment"] = s
	}
	if v, ok := f["email"]; ok {
		v = strings.TrimSpace(v)
		if v != "" && !validEmail(v) {
			return invalid("email", say("Enter an email address.", "Skriv en e-postadresse."))
		}
		data["email"] = v
	}
	if v := f["priceList"]; v != "" {
		if _, e := o.sameKind(v, "price-lists"); e != nil {
			return invalid("priceList", say("Choose a price list of this organisation.", "Velg en av organisasjonens prislister."))
		}
		data["priceList"] = v
	}
	if v, sent := f["paymentTerms"]; sent && v == "" {
		delete(data, "paymentTerms")
	} else if sent {
		days, e := strconv.Atoi(v)
		if e != nil || days < 0 || days > 120 {
			return invalid("paymentTerms", say("Enter whole days from 0 to 120.", "Skriv hele dager fra 0 til 120."))
		}
		data["paymentTerms"] = days
	}
	if v := f["creditLimit"]; v != "" {
		limit, e := strconv.ParseInt(v, 10, 64)
		if e != nil || limit < 0 || limit > 100_000_000_000 {
			return invalid("creditLimit", say("Enter an amount from 0 to 1 000 000 000.", "Skriv et beløp fra 0 til 1 000 000 000."))
		}
		data["creditLimit"] = limit
	}
	if v := f["currency"]; v != "" {
		if !contains([]string{"NOK", "EUR"}, v) {
			return invalid("currency", say("Choose NOK or EUR.", "Velg NOK eller EUR."))
		}
		data["currency"] = v
	}
	if f["vatExempt"] == "true" {
		if strings.TrimSpace(f["vatReason"]) == "" {
			return invalid("vatReason", say("Give the reason for the VAT exemption.", "Oppgi grunnen til mva.-fritaket."))
		}
		data["vat"], data["vatReason"] = "exempt", strings.TrimSpace(f["vatReason"])
	} else if f["vatExempt"] == "false" {
		delete(data, "vat")
		delete(data, "vatReason")
	}
	if v := f["language"]; v != "" {
		if v != "nb" && v != "en" {
			return invalid("language", say("Choose nb or en.", "Velg nb eller en."))
		}
		data["language"] = v
	}
	if v := f["warehouse"]; v != "" {
		if _, e := o.sameKind(v, "warehouses"); e != nil {
			return invalid("warehouse", say("Choose a warehouse of this organisation.", "Velg et av organisasjonens lagre."))
		}
		data["warehouse"] = v
	}
	if v := f["accountManager"]; v != "" {
		if e := o.owner(v); e != nil {
			return invalid("accountManager", say("Choose an active internal person.", "Velg en aktiv intern person."))
		}
		data["accountManager"] = v
	}
	return nil
}

func (o Operation) createCustomer() (Record, error) {
	data := Object{"currency": "NOK", "accountManager": o.actor.ID, "sites": []Object{}}
	if e := o.customerData("", data); e != nil {
		return Record{}, e
	}
	if e := o.sitesFrom("", data); e != nil {
		return Record{}, e
	}
	// A customer is its own customer; the id is made here, so creating it is one event.
	r := Record{ID: newID("customers"), Org: o.actor.Org, Kind: "customers", Title: strings.TrimSpace(o.command.Fields["title"]), Status: "active", CreatedBy: o.actor.ID, Data: data}
	r.Customer = r.ID
	if e := insertRecord(o.db, &r); e != nil {
		return r, e
	}
	o.touchRecord(r)
	return r, appendAuditDetail(o.db, o.actor, o.command.ID, o.command.Action, r, "Created "+r.Title, changesOf(nil, data))
}

func (o Operation) changeCustomer(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "edit":
		if e := o.customerData(r.ID, r.Data); e != nil {
			return r, e
		}
		if e := o.sitesFrom(r.ID, r.Data); e != nil {
			return r, e
		}
		r.Title = strings.TrimSpace(f["title"])
	case "set-sites":
		if e := o.sitesFrom(r.ID, r.Data); e != nil {
			return r, e
		}
	case "edit-site":
		sites := objects(r.Data, "sites")
		found := false
		for _, site := range sites {
			if str(site, "id") == f["site"] {
				site["contact"] = f["contact"]
				if e := setAccess(site, f["access"], "access"); e != nil {
					return r, e
				}
				found = true
			}
		}
		if !found {
			return r, invalid("site", say("Choose an existing site.", "Velg et sted som finnes."))
		}
		r.Data["sites"] = sites
	case tourAction:
		return o.startTour(r)
	case "hold":
		r.Status = "on hold"
		r.Data["hold"] = true
	case "release":
		r.Status = "active"
		delete(r.Data, "hold")
	}
	return r, o.save(&r)
}

// sitesFrom reads the delivery sites a command sends, if it sends any, into the customer's data. Every
// problem is reported at once, as sites.<index>.<field>, and nothing is saved.
func (o Operation) sitesFrom(customer string, data Object) error {
	raw := strings.TrimSpace(o.command.Fields["sites"])
	if raw == "" {
		return nil
	}
	sites := []Object{}
	if e := json.Unmarshal([]byte(raw), &sites); e != nil {
		return invalid("sites", say("The sites could not be read.", "Stedene kunne ikke leses."))
	}
	open := 0
	if customer != "" {
		var e error
		if open, e = o.openQuotations(customer); e != nil {
			return e
		}
	}
	problems := map[string]string{}
	taken := map[string]bool{}
	for _, site := range sites {
		taken[str(site, "id")] = true
	}
	for i, site := range sites {
		key := fmt.Sprintf("sites.%d.", i)
		if strings.TrimSpace(str(site, "name")) == "" {
			problems[key+"name"] = say("Enter the site's name.", "Skriv navnet på stedet.")
		}
		if pc := str(site, "postcode"); pc != "" && !postcode.MatchString(pc) {
			problems[key+"postcode"] = say("A postal code has four digits.", "Et postnummer har fire sifre.")
		}
		if open > 0 && strings.TrimSpace(str(site, "contact")) == "" {
			problems[key+"contact"] = say("This customer has open quotations: every site needs a contact.", "Kunden har åpne tilbud: hvert sted må ha en kontakt.")
		}
		for n := i + 1; str(site, "id") == ""; n++ {
			if id := fmt.Sprintf("site-%02d", n); !taken[id] {
				site["id"], taken[id] = id, true
			}
		}
		if e := setAccess(site, str(site, "access"), key+"access"); e != nil {
			for field, message := range e.(*Problem).Fields {
				problems[field] = message
			}
		}
	}
	if len(problems) > 0 {
		return &Problem{Status: 422, Code: "validation", Message: say("Correct the sites marked below. Nothing is saved.", "Rett stedene som er merket nedenfor. Ingenting er lagret."), Fields: problems}
	}
	data["sites"] = sites
	return nil
}

var postcode = regexp.MustCompile(`^\d{4}$`)

func (o Operation) openQuotations(customer string) (int, error) {
	var n int
	e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='quotations' AND customer=? AND status IN ('draft','in review','approved','rejected','sent')`, o.actor.Org, customer).Scan(&n)
	return n, e
}

// setAccess stores the access text and its structure (days 1-7, minutes from midnight).
func setAccess(site Object, text, key string) error {
	days, from, to, ok := parseAccess(text)
	if !ok {
		return invalid(key, say("Write the access as days and hours, for example \"Weekdays 09:00-16:00\".", "Skriv tilgangen som dager og klokkeslett, for eksempel \"Weekdays 09:00-16:00\"."))
	}
	site["access"], site["accessDays"], site["accessFrom"], site["accessTo"] = strings.TrimSpace(text), days, from, to
	return nil
}

var accessHours = regexp.MustCompile(`(\d{1,2})(?:[:.](\d{2}))?\s*[-–]\s*(\d{1,2})(?:[:.](\d{2}))?`)

var dayNames = map[string]int{"mon": 1, "man": 1, "tue": 2, "tir": 2, "wed": 3, "ons": 3, "thu": 4, "tor": 4, "fri": 5, "fre": 5, "sat": 6, "lør": 6, "sun": 7, "søn": 7}

// parseAccess reads the old free text of a site's access window: "Weekdays 09:00–16:00",
// "Mon-Sat 7-15", "Daily 08.00-20.00", "09–16" (weekdays when no day is named).
func parseAccess(text string) (days []int, from, to int, ok bool) {
	lower := strings.ToLower(text)
	m := accessHours.FindStringSubmatch(lower)
	if m == nil {
		return nil, 0, 0, false
	}
	clock := func(h, mm string) (int, bool) {
		hour, _ := strconv.Atoi(h)
		minute := 0
		if mm != "" {
			minute, _ = strconv.Atoi(mm)
		}
		return hour*60 + minute, hour <= 24 && minute < 60
	}
	from, okFrom := clock(m[1], m[2])
	to, okTo := clock(m[3], m[4])
	if !okFrom || !okTo || to <= from || to > 1440 {
		return nil, 0, 0, false
	}
	prefix := strings.TrimSpace(lower[:strings.Index(lower, m[0])])
	switch {
	case prefix == "" || strings.Contains(prefix, "weekday") || strings.Contains(prefix, "hverdag"):
		days = []int{1, 2, 3, 4, 5}
	case strings.Contains(prefix, "daily") || strings.Contains(prefix, "every day") || strings.Contains(prefix, "alle dager"):
		days = []int{1, 2, 3, 4, 5, 6, 7}
	default:
		names := regexp.MustCompile(`[a-zøæå]{3}`).FindAllString(prefix, -1)
		if len(names) == 0 {
			return nil, 0, 0, false
		}
		first, okA := dayNames[names[0]]
		if !okA {
			return nil, 0, 0, false
		}
		last := first
		if len(names) > 1 {
			if l, okB := dayNames[names[len(names)-1]]; okB {
				last = l
			}
		}
		if strings.ContainsAny(prefix, "-–") {
			for d := first; d <= last; d++ {
				days = append(days, d)
			}
		} else {
			for _, n := range names {
				if d, okC := dayNames[n]; okC {
					days = append(days, d)
				}
			}
		}
		if len(days) == 0 {
			return nil, 0, 0, false
		}
	}
	return days, from, to, true
}

// customerExposure is the credit the customer uses, gross, in NOK minor units: unpaid customer
// invoices (gross less paid) plus confirmed orders not yet invoiced (net in NOK with VAT 25 % unless
// the customer is VAT exempt).
func customerExposure(db DB, org string, customer Record) (int64, error) {
	var invoices, orders int64
	open, e := openReceivables(db, org, customer.ID)
	if e != nil {
		return 0, e
	}
	for _, r := range open {
		invoices += r.Open
	}
	e = db.QueryRow(`SELECT COALESCE(SUM(amount_nok),0) FROM records WHERE org=? AND kind='orders' AND customer=? AND status IN ('confirmed','fulfilling','on hold') AND flags NOT LIKE '%fin:invoiced%'`, org, customer.ID).Scan(&orders)
	if e != nil {
		return 0, e
	}
	if str(customer.Data, "vat") != "exempt" {
		orders += orders / 4
	}
	return invoices + orders, nil
}

// customerView is the typed block of the customer detail page.
func customerView(db DB, org string, r Record) (Object, error) {
	exposure, e := customerExposure(db, org, r)
	if e != nil {
		return nil, e
	}
	var open, overdue int
	if e = db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='orders' AND customer=? AND status IN ('draft','confirmed','fulfilling','on hold')`, org, r.ID).Scan(&open); e != nil {
		return nil, e
	}
	where, args := overdueSQL()
	if e = db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND customer=? AND `+where, append([]any{org, r.ID}, args...)...).Scan(&overdue); e != nil {
		return nil, e
	}
	limit := num(r.Data, "creditLimit")
	return Object{"exposure": exposure, "creditLimit": limit, "overLimit": limit > 0 && exposure > limit, "openOrders": open, "overdueInvoices": overdue, "sites": objects(r.Data, "sites"), "orgNumber": str(r.Data, "orgNumber"), "segment": str(r.Data, "segment"), "accountManager": str(r.Data, "accountManager"), "accountManagerName": memberName(db, r.Org, str(r.Data, "accountManager")), "paymentTerms": num(r.Data, "paymentTerms"), "currency": str(r.Data, "currency")}, nil
}

// customerRow is a row of the customer list with the three columns computed for the page only.
type customerRow struct {
	Row
	City       string `json:"city"`
	OpenOrders int    `json:"openOrders"`
	BalanceDue int64  `json:"balanceDue"`
	LastOrder  string `json:"lastOrder"`
}

func customerRows(db DB, org string, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := customerRow{Row: item.(Row)}
		// INDEXED BY: SQLite would read every order and invoice of the organisation for each row.
		var city sql.NullString
		e := db.QueryRow(`SELECT json_extract(data,'$.address.city'),
			(SELECT count(*) FROM records o INDEXED BY records_customer WHERE o.org=c.org AND o.kind='orders' AND o.customer=c.id AND o.status IN ('draft','confirmed','fulfilling','on hold')),
			(SELECT COALESCE(SUM(COALESCE(json_extract(i.data,'$.gross'),i.amount_nok)-COALESCE(json_extract(i.data,'$.paid'),0)),0) FROM records i INDEXED BY records_customer WHERE i.org=c.org AND i.kind='invoices' AND i.customer=c.id AND COALESCE(json_extract(i.data,'$.direction'),'customer')='customer' AND i.status NOT IN ('settled','credited','cancelled','draft','rejected','paid')),
			(SELECT COALESCE(MAX(substr(COALESCE(json_extract(o.data,'$.placedAt'),o.created),1,10)),'') FROM records o INDEXED BY records_customer WHERE o.org=c.org AND o.kind='orders' AND o.customer=c.id)
			FROM records c WHERE c.org=? AND c.id=?`, org, row.ID).Scan(&city, &row.OpenOrders, &row.BalanceDue, &row.LastOrder)
		if e != nil {
			return nil, e
		}
		row.City = city.String
		out = append(out, row)
	}
	return out, nil
}

// overdueCustomer is the list filter "has an overdue invoice".
func overdueCustomer() (string, []any) {
	where, args := overdueSQL()
	return `EXISTS (SELECT 1 FROM records i WHERE i.org=records.org AND i.customer=records.id AND ` + where + `)`, args
}
