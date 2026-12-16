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

var customerSegments = []string{"private", "public", "education", "health", "export"}

// customerFields are the fields of `create` and `edit`, in form order.
func customerFields() []Field {
	return []Field{
		field("title", "Customer name", "").is("text"),
		field("orgNumber", "Organisation number", "Nine digits, checked with modulus 11.").is("text"),
		optional("segment", "Segment", strings.Join(customerSegments, ", ")).is("text"),
		optional("email", "Contact email", "Synthetic addresses only.").is("text"),
		optional("priceList", "Price list", "A price list id; empty uses the standard list.").is("text"),
		optional("paymentTerms", "Payment terms (days)", "0-120").is("integer"),
		optional("creditLimit", "Credit limit (minor units)", "0 means no limit.").money(""),
		optional("currency", "Currency", "NOK or EUR").is("choice"),
		optional("vatExempt", "VAT exempt", "true or false").is("text"),
		optional("vatReason", "VAT exemption reason", "Required when exempt.").is("text"),
		optional("language", "Document language", "nb or en").is("text"),
		optional("warehouse", "Default warehouse", "").lookup("warehouses"),
		optional("accountManager", "Account manager", "").is("text"),
	}
}

func customerActions() []Action {
	return []Action{
		action("edit", "Edit customer", "Change the account. The organisation number stays unique in the organisation.", "sales commercial", "active|on hold", customerFields()...),
		action("set-sites", "Set delivery sites", "Replace the delivery sites. Access is a day range and hours, for example \"Weekdays 09:00-16:00\".", "sales commercial", "active|on hold", field("sites", "Sites (JSON)", "[{id,name,address,postcode,contact,access}]").is("json")),
		action("edit-site", "Update site contact", "Repair the contact or access instructions before preparing the offer.", "sales commercial", "active|on hold", field("site", "Site", "Choose a delivery location.").is("choice"), field("contact", "Site contact", "Name of the receiving contact.").is("text"), field("access", "Access instructions", "Permitted delivery window and restrictions.").is("text")),
		action("hold", "Put on hold", "New orders for this customer wait for finance until the hold is released.", "commercial finance manager", "active", reasonField),
		action("release", "Release hold", "Orders for this customer may be confirmed again.", "commercial finance manager", "on hold", reasonField),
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
		return invalid("title", "Enter a name of at most 160 characters.")
	}
	number, ok := validOrgNumber(f["orgNumber"])
	if !ok {
		return invalid("orgNumber", "Enter a valid nine-digit organisation number.")
	}
	var n int
	if e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='customers' AND id!=? AND json_extract(data,'$.orgNumber')=?`, o.actor.Org, self, number).Scan(&n); e != nil {
		return e
	}
	if n > 0 {
		return invalid("orgNumber", "Another customer already has this organisation number.")
	}
	data["orgNumber"] = number
	if s := f["segment"]; s != "" {
		if !contains(customerSegments, s) {
			return invalid("segment", "Choose a known segment.")
		}
		data["segment"] = s
	}
	if v, ok := f["email"]; ok {
		data["email"] = strings.TrimSpace(v)
	}
	if v := f["priceList"]; v != "" {
		if _, e := o.sameKind(v, "price-lists"); e != nil {
			return invalid("priceList", "Choose a price list of this organisation.")
		}
		data["priceList"] = v
	}
	if v := f["paymentTerms"]; v != "" {
		days, e := strconv.Atoi(v)
		if e != nil || days < 0 || days > 120 {
			return invalid("paymentTerms", "Enter whole days from 0 to 120.")
		}
		data["paymentTerms"] = days
	}
	if v := f["creditLimit"]; v != "" {
		limit, e := strconv.ParseInt(v, 10, 64)
		if e != nil || limit < 0 || limit > 100_000_000_000 {
			return invalid("creditLimit", "Enter an amount from 0 to 1 000 000 000.")
		}
		data["creditLimit"] = limit
	}
	if v := f["currency"]; v != "" {
		if !contains([]string{"NOK", "EUR"}, v) {
			return invalid("currency", "Choose NOK or EUR.")
		}
		data["currency"] = v
	}
	if f["vatExempt"] == "true" {
		if strings.TrimSpace(f["vatReason"]) == "" {
			return invalid("vatReason", "Give the reason for the VAT exemption.")
		}
		data["vat"], data["vatReason"] = "exempt", strings.TrimSpace(f["vatReason"])
	} else if f["vatExempt"] == "false" {
		delete(data, "vat")
		delete(data, "vatReason")
	}
	if v := f["language"]; v != "" {
		if v != "nb" && v != "en" {
			return invalid("language", "Choose nb or en.")
		}
		data["language"] = v
	}
	if v := f["warehouse"]; v != "" {
		if _, e := o.sameKind(v, "warehouses"); e != nil {
			return invalid("warehouse", "Choose a warehouse of this organisation.")
		}
		data["warehouse"] = v
	}
	if v := f["accountManager"]; v != "" {
		if e := o.owner(v); e != nil {
			return invalid("accountManager", "Choose an active internal person.")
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
	r, e := o.add("customers", strings.TrimSpace(o.command.Fields["title"]), "active", "", "", "", data)
	if e != nil {
		return r, e
	}
	r.Customer = r.ID
	return r, o.save(&r)
}

func (o Operation) changeCustomer(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "edit":
		if e := o.customerData(r.ID, r.Data); e != nil {
			return r, e
		}
		r.Title = strings.TrimSpace(f["title"])
	case "set-sites":
		var sites []Object
		if e := json.Unmarshal([]byte(f["sites"]), &sites); e != nil {
			return r, invalid("sites", "The sites could not be read.")
		}
		open, e := o.openQuotations(r.ID)
		if e != nil {
			return r, e
		}
		for i, site := range sites {
			key := fmt.Sprintf("sites.%d.", i)
			if strings.TrimSpace(str(site, "name")) == "" {
				return r, invalid(key+"name", "Enter the site's name.")
			}
			if pc := str(site, "postcode"); pc != "" && !postcode.MatchString(pc) {
				return r, invalid(key+"postcode", "A postal code has four digits.")
			}
			if open > 0 && strings.TrimSpace(str(site, "contact")) == "" {
				return r, invalid(key+"contact", "This customer has open quotations: every site needs a contact.")
			}
			if str(site, "id") == "" {
				site["id"] = fmt.Sprintf("site-%02d", i+1)
			}
			if e := setAccess(site, str(site, "access"), key+"access"); e != nil {
				return r, e
			}
		}
		r.Data["sites"] = sites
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
			return r, invalid("site", "Choose an existing site.")
		}
		r.Data["sites"] = sites
	case "hold":
		r.Status = "on hold"
		r.Data["hold"] = true
	case "release":
		r.Status = "active"
		delete(r.Data, "hold")
	}
	return r, o.save(&r)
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
		return invalid(key, "Write the access as days and hours, for example \"Weekdays 09:00-16:00\".")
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
	e := db.QueryRow(`SELECT COALESCE(SUM(COALESCE(json_extract(data,'$.gross'),amount_nok)-COALESCE(json_extract(data,'$.paid'),0)),0) FROM records
		WHERE org=? AND kind='invoices' AND customer=? AND COALESCE(json_extract(data,'$.direction'),'customer')='customer' AND status NOT IN ('settled','cancelled','draft','rejected','paid')`, org, customer.ID).Scan(&invoices)
	if e != nil {
		return 0, e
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
	return Object{"exposure": exposure, "creditLimit": limit, "overLimit": limit > 0 && exposure > limit, "openOrders": open, "overdueInvoices": overdue, "sites": objects(r.Data, "sites"), "orgNumber": str(r.Data, "orgNumber"), "segment": str(r.Data, "segment"), "accountManager": str(r.Data, "accountManager"), "paymentTerms": num(r.Data, "paymentTerms"), "currency": str(r.Data, "currency")}, nil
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
		var city sql.NullString
		e := db.QueryRow(`SELECT json_extract(data,'$.address.city'),
			(SELECT count(*) FROM records o WHERE o.org=c.org AND o.kind='orders' AND o.customer=c.id AND o.status IN ('draft','confirmed','fulfilling','on hold')),
			(SELECT COALESCE(SUM(COALESCE(json_extract(i.data,'$.gross'),i.amount_nok)-COALESCE(json_extract(i.data,'$.paid'),0)),0) FROM records i WHERE i.org=c.org AND i.kind='invoices' AND i.customer=c.id AND COALESCE(json_extract(i.data,'$.direction'),'customer')='customer' AND i.status NOT IN ('settled','cancelled','draft','rejected','paid')),
			(SELECT COALESCE(MAX(o.date),'') FROM records o WHERE o.org=c.org AND o.kind='orders' AND o.customer=c.id)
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
