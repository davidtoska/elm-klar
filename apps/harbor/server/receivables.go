package main

import "sort"

// What customers owe. The credit exposure of a customer, the dashboard's overdue tile and the
// receivables report all read the open customer invoices written here, in NOK.

// openInvoiceStates are the states in which an invoice still is to be paid.
const closedInvoiceStates = `'settled','credited','cancelled','draft','rejected','voided','paid'`

// openNOK is what is left of an invoice, VAT included, in NOK: the open share of its amount at the
// rate the invoice was recorded with.
const openNOK = `(CASE WHEN status IN (` + closedInvoiceStates + `) THEN 0
 WHEN amount=0 OR amount=amount_nok THEN coalesce(json_extract(data,'$.gross'),amount)-coalesce(json_extract(data,'$.paid'),0)
 ELSE CAST(round((coalesce(json_extract(data,'$.gross'),amount)-coalesce(json_extract(data,'$.paid'),0))*1.0*amount_nok/amount) AS INTEGER) END)`

const openNOKSum = `sum(` + openNOK + `)`

// openReceivableSQL is a customer invoice with something left to pay.
const openReceivableSQL = `(kind='invoices' AND coalesce(json_extract(data,'$.direction'),'customer')='customer' AND status NOT IN (` + closedInvoiceStates + `))`

// openInvoice is one open customer invoice.
type openInvoice struct {
	ID, Number, Customer, Name, Due string
	Open                            int64
}

// openReceivables are the open customer invoices of the organisation, or of one customer.
func openReceivables(db DB, org, customer string) ([]openInvoice, error) {
	from, where, args := "records", "", []any{org}
	if customer != "" {
		from = "records INDEXED BY records_customer" // SQLite would read every open invoice
		where, args = " AND customer=?", append(args, customer)
	}
	rows, e := db.Query(`SELECT id,number,customer,coalesce((SELECT c.title FROM records c WHERE c.id=records.customer),customer),date,`+openNOK+` FROM `+from+` WHERE org=? AND `+openReceivableSQL+where+` ORDER BY date,id`, args...)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	var out []openInvoice
	for rows.Next() {
		var r openInvoice
		if e = rows.Scan(&r.ID, &r.Number, &r.Customer, &r.Name, &r.Due, &r.Open); e != nil {
			return nil, e
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// ageBuckets are the names of the ages, from not due to more than 90 days late.
var ageBuckets = []string{"notDue", "d30", "d60", "d90", "over90"}

// ageOf is the position of an invoice's bucket on a day.
func ageOf(due, today string) int {
	if due == "" || due >= today {
		return 0
	}
	days := int(mustDay(today).Sub(mustDay(due)).Hours() / 24)
	return min(4, 1+(days-1)/30)
}

// agedCustomer is one customer's open invoices by age.
type agedCustomer struct {
	Customer string   `json:"customer"`
	Name     string   `json:"name"`
	Invoices int      `json:"invoices"`
	Buckets  [5]int64 `json:"buckets"`
	Total    int64    `json:"total"`
	Overdue  int64    `json:"overdue"`
	Query    string   `json:"query"`
}

// agedReceivables are the open invoices by customer and age, the largest debt first.
func agedReceivables(db DB, org string) ([]agedCustomer, error) {
	open, e := openReceivables(db, org, "")
	if e != nil {
		return nil, e
	}
	today, at := todayString(), map[string]int{}
	out := []agedCustomer{}
	for _, r := range open {
		i, ok := at[r.Customer]
		if !ok {
			i = len(out)
			at[r.Customer] = i
			out = append(out, agedCustomer{Customer: r.Customer, Name: r.Name})
		}
		bucket := ageOf(r.Due, today)
		out[i].Buckets[bucket] += r.Open
		out[i].Total += r.Open
		out[i].Invoices++
		if bucket > 0 {
			out[i].Overdue += r.Open
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Total > out[j].Total })
	return out, nil
}
