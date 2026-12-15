package main

import (
	"database/sql"
	"regexp"
	"strings"
	"unicode/utf8"
)

// Customer is a party that is invoiced.
type Customer struct {
	ID          int64  `json:"id"`
	Number      string `json:"number"`
	Name        string `json:"name"`
	Email       string `json:"email"`
	Country     string `json:"country"`
	Currency    string `json:"currency"`
	VatNo       string `json:"vatNo"`
	PaymentDays int    `json:"paymentDays"`
	Active      bool   `json:"active"`
	Revision    int    `json:"version"`
	Outstanding int64  `json:"outstanding"` // base currency
	Invoices    int    `json:"invoices"`
}

const customerColumns = `c.id,c.number,c.name,c.email,c.country,c.currency,c.vat_no,c.payment_days,c.active,c.version,
 COALESCE((SELECT SUM((i.gross-i.paid_amount)*i.rate_ppm/1000000) FROM invoices i WHERE i.customer_id=c.id AND i.kind='invoice' AND i.status='issued'),0),
 (SELECT COUNT(*) FROM invoices i WHERE i.customer_id=c.id)`

func scanCustomer(r interface{ Scan(...any) error }) (*Customer, error) {
	var c Customer
	var active int
	err := r.Scan(&c.ID, &c.Number, &c.Name, &c.Email, &c.Country, &c.Currency, &c.VatNo, &c.PaymentDays, &active, &c.Revision, &c.Outstanding, &c.Invoices)
	c.Active = active == 1
	return &c, err
}

func listCustomers(c *Ctx) (any, error) {
	l := &listSpec{
		columns: customerColumns,
		from:    `customers c`,
		sorts: map[string]string{"number": "c.number", "name": "c.name COLLATE NOCASE", "country": "c.country",
			"currency": "c.currency", "outstanding": "(SELECT COALESCE(SUM((i.gross-i.paid_amount)*i.rate_ppm/1000000),0) FROM invoices i WHERE i.customer_id=c.id AND i.status='issued' AND i.kind='invoice')"},
		defaultSort: "name", defaultDir: "asc",
	}
	l.like(c.str("q"), "c.number", "c.name", "c.email", "c.vat_no")
	if v := c.str("country"); v != "" {
		l.and("c.country = ?", v)
	}
	if c.oneOf("currency", currencies...) {
		l.and("c.currency = ?", c.str("currency"))
	}
	if c.oneOf("active", "true", "false") {
		l.and("c.active = ?", boolInt(c.str("active") == "true"))
	}
	return c.paged(l, func(r *sql.Rows) (any, error) { return scanCustomer(r) })
}

func loadCustomer(db DB, id int64) (*Customer, error) {
	cu, err := scanCustomer(db.QueryRow(`SELECT `+customerColumns+` FROM customers c WHERE c.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That customer does not exist.")
	}
	return cu, err
}

func getCustomer(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return loadCustomer(c.db, id)
}

type customerInput struct {
	Name        string `json:"name"`
	Email       string `json:"email"`
	Country     string `json:"country"`
	Currency    string `json:"currency"`
	VatNo       string `json:"vatNo"`
	PaymentDays int    `json:"paymentDays"`
	Active      *bool  `json:"active"`
	Revision    int    `json:"version"`
}

var (
	emailPattern   = regexp.MustCompile(`^[^@\s]+@[^@\s]+\.[^@\s]+$`)
	countryPattern = regexp.MustCompile(`^[A-Z]{2}$`)
)

func (in *customerInput) validate() fieldErrors {
	v := fieldErrors{}
	in.Name, in.Email, in.VatNo = strings.TrimSpace(in.Name), strings.TrimSpace(in.Email), strings.ToUpper(strings.TrimSpace(in.VatNo))
	in.Country = strings.ToUpper(strings.TrimSpace(in.Country))
	if in.Name == "" {
		v.add("name", "Enter the customer name.")
	} else if utf8.RuneCountInString(in.Name) > 100 {
		v.add("name", "Use at most 100 characters.")
	}
	if in.Email != "" && !emailPattern.MatchString(in.Email) {
		v.add("email", "Enter a valid email address.")
	}
	if !countryPattern.MatchString(in.Country) {
		v.add("country", "Use a two-letter country code such as NO.")
	}
	if !validCurrency(in.Currency) {
		v.add("currency", "Choose a supported currency.")
	}
	if in.PaymentDays < 0 || in.PaymentDays > 180 {
		v.add("paymentDays", "Use 0 to 180 days.")
	}
	if in.Country == "NO" && in.VatNo != "" && !regexp.MustCompile(`^[0-9]{9}( ?MVA)?$`).MatchString(in.VatNo) {
		v.add("vatNo", "A Norwegian VAT number is nine digits, optionally followed by MVA.")
	}
	return v
}

func createCustomer(c *Ctx) (any, error) {
	var in customerInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if e := in.validate().err(); e != nil {
		return nil, e
	}
	number, err := nextNumber(c.db, "customer", "C", 5)
	if err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO customers(number,name,email,country,currency,vat_no,payment_days,created_at) VALUES(?,?,?,?,?,?,?,?)`,
		number, in.Name, in.Email, in.Country, in.Currency, in.VatNo, in.PaymentDays, c.stamp())
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.audit("customer.create", "customer", id, number+" "+in.Name); err != nil {
		return nil, err
	}
	c.status = 201
	return loadCustomer(c.db, id)
}

func updateCustomer(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in customerInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := loadCustomer(c.db, id)
	if err != nil {
		return nil, err
	}
	if in.Revision != cur.Revision {
		p := fail(409, "conflict", "Someone else changed this customer. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	if e := in.validate().err(); e != nil {
		return nil, e
	}
	active := cur.Active
	if in.Active != nil {
		active = *in.Active
	}
	if _, err := c.db.Exec(`UPDATE customers SET name=?,email=?,country=?,currency=?,vat_no=?,payment_days=?,active=?,version=version+1 WHERE id=?`,
		in.Name, in.Email, in.Country, in.Currency, in.VatNo, in.PaymentDays, boolInt(active), id); err != nil {
		return nil, err
	}
	if err := c.audit("customer.update", "customer", id, cur.Number+" "+in.Name); err != nil {
		return nil, err
	}
	return loadCustomer(c.db, id)
}
