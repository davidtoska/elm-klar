package main

import (
	"database/sql"
	"fmt"
	"regexp"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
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
	OrgNo       string `json:"orgNo"`
	Address     string `json:"address"`
	PostalCode  string `json:"postalCode"`
	City        string `json:"city"`
	ContactName string `json:"contactName"`
	Phone       string `json:"phone"`
	Language    string `json:"language"`
	CreditLimit int64  `json:"creditLimit"` // NOK minor units; 0 means no limit
	Notes       string `json:"notes"`
	Outstanding int64  `json:"outstanding"` // base currency
	Overdue     int64  `json:"overdue"`     // base currency, due before today
	LastInvoice string `json:"lastInvoice"` // issue date of the latest issued invoice, or ""
	Invoices    int    `json:"invoices"`
}

const outstandingSQL = `SELECT COALESCE(SUM((i.gross-i.paid_amount)*i.rate_ppm/1000000),0) FROM invoices i WHERE i.customer_id=c.id AND i.kind='invoice' AND i.status='issued'`

// customerColumns is the select list; today is a date the server made (never from the
// request), so it may sit in the text.
func customerColumns(today string) string {
	return `c.id,c.number,c.name,c.email,c.country,c.currency,c.vat_no,c.payment_days,c.active,c.version,
 c.org_no,c.address,c.postal_code,c.city,c.contact_name,c.phone,c.language,c.credit_limit,c.notes,
 COALESCE((` + outstandingSQL + `),0),
 COALESCE((` + outstandingSQL + ` AND i.due_date < '` + today + `'),0),
 COALESCE((SELECT MAX(i.issue_date) FROM invoices i WHERE i.customer_id=c.id AND i.status IN ('issued','paid')),''),
 (SELECT COUNT(*) FROM invoices i WHERE i.customer_id=c.id)`
}

func scanCustomer(r interface{ Scan(...any) error }) (*Customer, error) {
	var c Customer
	var active int
	err := r.Scan(&c.ID, &c.Number, &c.Name, &c.Email, &c.Country, &c.Currency, &c.VatNo, &c.PaymentDays, &active, &c.Revision,
		&c.OrgNo, &c.Address, &c.PostalCode, &c.City, &c.ContactName, &c.Phone, &c.Language, &c.CreditLimit, &c.Notes,
		&c.Outstanding, &c.Overdue, &c.LastInvoice, &c.Invoices)
	c.Active = active == 1
	return &c, err
}

// customerList builds the list of customers with the filters of both the list and its
// CSV export: country and currency (several values with commas), overdue and active.
func customerList(c *Ctx) *klar.List {
	l := &klar.List{
		Columns: customerColumns(c.today),
		From:    `customers c`,
		Sorts: map[string]string{"number": "c.number", "name": "c.name COLLATE NOCASE", "country": "c.country",
			"currency": "c.currency", "outstanding": "(" + outstandingSQL + ")",
			"overdue":     "(" + outstandingSQL + " AND i.due_date < '" + c.today + "')",
			"lastInvoice": "(SELECT MAX(i.issue_date) FROM invoices i WHERE i.customer_id=c.id AND i.status IN ('issued','paid'))"},
		Sort: "name", Key: "c.id",
	}
	l.Search(c.str("q"), "c.number", "c.name", "c.email", "c.org_no", "c.vat_no")
	if v := c.str("country"); v != "" {
		vals := strings.Split(v, ",")
		for _, x := range vals {
			if !countryPattern.MatchString(x) {
				c.badParam("country", "Use two-letter country codes such as NO.", "Bruk landskoder på to bokstaver, for eksempel NO.")
				vals = nil
				break
			}
		}
		klar.In(l, "c.country", vals)
	}
	if v := c.str("currency"); v != "" {
		vals := strings.Split(v, ",")
		for _, x := range vals {
			if !validCurrency(x) {
				c.badParam("currency", "Unknown value.", "Ukjent verdi.")
				vals = nil
				break
			}
		}
		klar.In(l, "c.currency", vals)
	}
	if c.oneOf("active", "true", "false") {
		l.Where("c.active = ?", boolInt(c.str("active") == "true"))
	}
	if c.oneOf("overdue", "true", "false") {
		cond := `EXISTS (SELECT 1 FROM invoices i WHERE i.customer_id=c.id AND i.kind='invoice' AND i.status='issued' AND i.due_date < ?)`
		if c.str("overdue") == "false" {
			cond = "NOT " + cond
		}
		l.Where(cond, c.today)
	}
	return l
}

func listCustomers(c *Ctx) (any, error) {
	return c.paged(customerList(c), func(r *sql.Rows) (any, error) { return scanCustomer(r) })
}

func loadCustomer(db DB, today string, id int64) (*Customer, error) {
	cu, err := scanCustomer(db.QueryRow(`SELECT `+customerColumns(today)+` FROM customers c WHERE c.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That customer does not exist.")
	}
	return cu, err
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
	OrgNo       string `json:"orgNo"`
	Address     string `json:"address"`
	PostalCode  string `json:"postalCode"`
	City        string `json:"city"`
	ContactName string `json:"contactName"`
	Phone       string `json:"phone"`
	Language    string `json:"language"`
	CreditLimit int64  `json:"creditLimit"`
	Notes       string `json:"notes"`
}

var (
	emailPattern   = regexp.MustCompile(`^[^@\s]+@[^@\s]+\.[^@\s]+$`)
	countryPattern = regexp.MustCompile(`^[A-Z]{2}$`)
	vatNoPattern   = regexp.MustCompile(`^[0-9]{9}( ?MVA)?$`)
)

// validOrgNo checks a Norwegian organisation number: nine digits, MOD11 with the weights
// 3 2 7 6 5 4 3 2 over the first eight.
func validOrgNo(s string) bool {
	if len(s) != 9 {
		return false
	}
	weights := []int{3, 2, 7, 6, 5, 4, 3, 2}
	sum := 0
	for i := 0; i < 9; i++ {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
		if i < 8 {
			sum += int(s[i]-'0') * weights[i]
		}
	}
	check := 11 - sum%11
	if check == 11 {
		check = 0
	}
	return check != 10 && check == int(s[8]-'0')
}

func (in *customerInput) validate(c *Ctx) fieldErrors {
	v := fieldErrors{}
	in.Name, in.Email, in.VatNo = strings.TrimSpace(in.Name), strings.TrimSpace(in.Email), strings.ToUpper(strings.TrimSpace(in.VatNo))
	in.Country = strings.ToUpper(strings.TrimSpace(in.Country))
	in.OrgNo = strings.ReplaceAll(strings.TrimSpace(in.OrgNo), " ", "")
	in.Address, in.PostalCode, in.City = strings.TrimSpace(in.Address), strings.TrimSpace(in.PostalCode), strings.TrimSpace(in.City)
	in.ContactName, in.Phone, in.Notes = strings.TrimSpace(in.ContactName), strings.TrimSpace(in.Phone), strings.TrimSpace(in.Notes)
	if in.Name == "" {
		v.add("name", "Enter the customer name.")
	} else if utf8.RuneCountInString(in.Name) > 120 {
		v.add("name", "Use at most 120 characters.")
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
	if in.PaymentDays < 0 || in.PaymentDays > 120 {
		v.add("paymentDays", "Use 0 to 120 days.")
	}
	if in.Country == "NO" && in.VatNo != "" && !vatNoPattern.MatchString(in.VatNo) {
		v.add("vatNo", "A Norwegian VAT number is nine digits, optionally followed by MVA.")
	}
	if in.Language == "" {
		in.Language = "en"
		if in.Country == "NO" {
			in.Language = "nb"
		}
	}
	if in.Language != "nb" && in.Language != "en" {
		v.add("language", "Choose nb or en.")
	}
	if in.CreditLimit < 0 {
		v.add("creditLimit", "The credit limit cannot be negative.")
	}
	for field, max := range map[string]int{"address": 120, "city": 60, "contactName": 100, "phone": 40, "postalCode": 12, "notes": 2000} {
		val := map[string]string{"address": in.Address, "city": in.City, "contactName": in.ContactName, "phone": in.Phone, "postalCode": in.PostalCode, "notes": in.Notes}[field]
		if utf8.RuneCountInString(val) > max {
			v.add(field, fmt.Sprintf("Use at most %d characters.", max))
		}
	}
	if in.OrgNo != "" && in.Country == "NO" && !validOrgNo(in.OrgNo) {
		v.add("orgNo", "This is not a valid organisation number.")
	}
	return v
}

// orgNoTaken reports whether another Norwegian customer already has the organisation number.
func orgNoTaken(db DB, in *customerInput, except int64) bool {
	if in.Country != "NO" || in.OrgNo == "" {
		return false
	}
	var n int
	_ = db.QueryRow(`SELECT COUNT(*) FROM customers WHERE country='NO' AND org_no=? AND id<>?`, in.OrgNo, except).Scan(&n)
	return n > 0
}

func createCustomer(c *Ctx) (any, error) {
	var in customerInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	v := in.validate(c)
	if len(v) == 0 && orgNoTaken(c.db, &in, 0) {
		v.add("orgNo", "Another customer already uses this organisation number.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	number, err := nextNumber(c.db, "customer", "C", 5)
	if err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO customers(number,name,email,country,currency,vat_no,payment_days,org_no,address,postal_code,city,contact_name,phone,language,credit_limit,notes,created_at)
 VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		number, in.Name, in.Email, in.Country, in.Currency, in.VatNo, in.PaymentDays, in.OrgNo, in.Address, in.PostalCode, in.City,
		in.ContactName, in.Phone, in.Language, in.CreditLimit, in.Notes, c.stamp())
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.audit("customer.create", "customer", id, number+" "+in.Name); err != nil {
		return nil, err
	}
	c.status = 201
	return loadCustomer(c.db, c.today, id)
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
	cur, err := loadCustomer(c.db, c.today, id)
	if err != nil {
		return nil, err
	}
	if in.Revision != cur.Revision {
		p := fail(409, "conflict", "Someone else changed this customer. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	v := in.validate(c)
	if len(v) == 0 && orgNoTaken(c.db, &in, id) {
		v.add("orgNo", "Another customer already uses this organisation number.")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	active := cur.Active
	if in.Active != nil {
		active = *in.Active
	}
	res, err := c.db.Exec(`UPDATE customers SET name=?,email=?,country=?,currency=?,vat_no=?,payment_days=?,active=?,org_no=?,address=?,postal_code=?,city=?,
 contact_name=?,phone=?,language=?,credit_limit=?,notes=?,version=version+1 WHERE id=? AND version=?`,
		in.Name, in.Email, in.Country, in.Currency, in.VatNo, in.PaymentDays, boolInt(active), in.OrgNo, in.Address, in.PostalCode, in.City,
		in.ContactName, in.Phone, in.Language, in.CreditLimit, in.Notes, id, in.Revision)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, fail(409, "conflict", "Someone else changed this customer. Review their version before saving.")
	}
	var changes []klar.Change
	for _, f := range []struct {
		name     string
		from, to any
	}{{"name", cur.Name, in.Name}, {"email", cur.Email, in.Email}, {"country", cur.Country, in.Country}, {"currency", cur.Currency, in.Currency},
		{"vatNo", cur.VatNo, in.VatNo}, {"paymentDays", cur.PaymentDays, in.PaymentDays}, {"orgNo", cur.OrgNo, in.OrgNo}, {"address", cur.Address, in.Address},
		{"postalCode", cur.PostalCode, in.PostalCode}, {"city", cur.City, in.City}, {"contactName", cur.ContactName, in.ContactName},
		{"phone", cur.Phone, in.Phone}, {"language", cur.Language, in.Language}, {"creditLimit", cur.CreditLimit, in.CreditLimit}, {"notes", cur.Notes, in.Notes}} {
		if f.from != f.to {
			changes = append(changes, klar.Change{Field: f.name, From: f.from, To: f.to})
		}
	}
	if err := c.Audit("customer.update", "customer", id, cur.Number+" "+in.Name, changes); err != nil {
		return nil, err
	}
	return loadCustomer(c.db, c.today, id)
}
