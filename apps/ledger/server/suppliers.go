package main

import (
	"database/sql"
	"strconv"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Suppliers (plan S25): the customer pattern, plus a bank account number (MOD11), an IBAN for
// foreign suppliers and the default expense account and VAT code that prefill bill lines (S26).

const suppliersSQL = `
CREATE TABLE suppliers(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, name TEXT NOT NULL, org_no TEXT NOT NULL DEFAULT '',
  email TEXT NOT NULL DEFAULT '', address TEXT NOT NULL DEFAULT '', postal_code TEXT NOT NULL DEFAULT '', city TEXT NOT NULL DEFAULT '',
  country TEXT NOT NULL DEFAULT 'NO', currency TEXT NOT NULL DEFAULT 'NOK', bank_account_no TEXT NOT NULL DEFAULT '', iban TEXT NOT NULL DEFAULT '',
  payment_days INTEGER NOT NULL DEFAULT 30, default_account_id INTEGER REFERENCES accounts(id), default_vat_code TEXT NOT NULL DEFAULT '',
  active INTEGER NOT NULL DEFAULT 1, version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL);
CREATE INDEX suppliers_name ON suppliers(name COLLATE NOCASE);
ALTER TABLE journal_lines ADD COLUMN supplier_id INTEGER REFERENCES suppliers(id);
CREATE INDEX journal_lines_supplier ON journal_lines(supplier_id) WHERE supplier_id IS NOT NULL;
`

// Supplier is a party that sends bills.
type Supplier struct {
	ID               int64  `json:"id"`
	Number           string `json:"number"`
	Name             string `json:"name"`
	OrgNo            string `json:"orgNo"`
	Email            string `json:"email"`
	Address          string `json:"address"`
	PostalCode       string `json:"postalCode"`
	City             string `json:"city"`
	Country          string `json:"country"`
	Currency         string `json:"currency"`
	BankAccountNo    string `json:"bankAccountNo"`
	Iban             string `json:"iban"`
	PaymentDays      int    `json:"paymentDays"`
	DefaultAccountID *int64 `json:"defaultAccountId"`
	DefaultAccount   string `json:"defaultAccount"` // code and name, or ""
	DefaultAccountNb string `json:"defaultAccountNb"`
	DefaultVatCode   string `json:"defaultVatCode"`
	Active           bool   `json:"active"`
	Revision         int    `json:"version"`
	Postings         int    `json:"postings"`
	LastPosting      string `json:"lastPosting"`
}

const supplierColumns = `s.id,s.number,s.name,s.org_no,s.email,s.address,s.postal_code,s.city,s.country,s.currency,s.bank_account_no,s.iban,
 s.payment_days,s.default_account_id,COALESCE((SELECT a.code||' '||a.name FROM accounts a WHERE a.id=s.default_account_id),''),
 COALESCE((SELECT a.code||' '||a.name_nb FROM accounts a WHERE a.id=s.default_account_id),''),s.default_vat_code,s.active,s.version,
 (SELECT COUNT(*) FROM journal_lines l WHERE l.supplier_id=s.id),
 COALESCE((SELECT MAX(l.entry_date) FROM journal_lines l WHERE l.supplier_id=s.id),'')`

func scanSupplier(r interface{ Scan(...any) error }) (*Supplier, error) {
	var s Supplier
	var active int
	err := r.Scan(&s.ID, &s.Number, &s.Name, &s.OrgNo, &s.Email, &s.Address, &s.PostalCode, &s.City, &s.Country, &s.Currency, &s.BankAccountNo, &s.Iban,
		&s.PaymentDays, &s.DefaultAccountID, &s.DefaultAccount, &s.DefaultAccountNb, &s.DefaultVatCode, &active, &s.Revision, &s.Postings, &s.LastPosting)
	s.Active = active == 1
	return &s, err
}

// validBankAccount checks a Norwegian bank account number: eleven digits, MOD11 with the weights
// 5 4 3 2 7 6 5 4 3 2 over the first ten.
func validBankAccount(s string) bool {
	if len(s) != 11 {
		return false
	}
	weights := []int{5, 4, 3, 2, 7, 6, 5, 4, 3, 2}
	sum := 0
	for i := 0; i < 11; i++ {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
		if i < 10 {
			sum += int(s[i]-'0') * weights[i]
		}
	}
	check := 11 - sum%11
	if check == 11 {
		check = 0
	}
	return check != 10 && check == int(s[10]-'0')
}

// bankAccountFrom completes ten digits with their MOD11 check digit; ok is false when none exists.
func bankAccountFrom(ten string) (string, bool) {
	weights := []int{5, 4, 3, 2, 7, 6, 5, 4, 3, 2}
	sum := 0
	for i := 0; i < 10; i++ {
		sum += int(ten[i]-'0') * weights[i]
	}
	check := 11 - sum%11
	if check == 11 {
		check = 0
	}
	if check == 10 {
		return "", false
	}
	return ten + strconv.Itoa(check), true
}

func supplierList(c *Ctx) *klar.List {
	l := &klar.List{
		Columns: supplierColumns,
		From:    `suppliers s`,
		Sorts: map[string]string{"number": "s.number", "name": "s.name COLLATE NOCASE", "country": "s.country", "currency": "s.currency",
			"postings":    "(SELECT COUNT(*) FROM journal_lines l WHERE l.supplier_id=s.id)",
			"lastPosting": "(SELECT MAX(l.entry_date) FROM journal_lines l WHERE l.supplier_id=s.id)"},
		Sort: "name", Key: "s.id",
	}
	l.Search(c.str("q"), "s.number", "s.name", "s.email", "s.org_no", "s.bank_account_no")
	if v := c.str("country"); v != "" {
		vals := strings.Split(v, ",")
		for _, x := range vals {
			if !countryPattern.MatchString(x) {
				c.badParam("country", "Use two-letter country codes such as NO.", "Bruk landskoder på to bokstaver, for eksempel NO.")
				vals = nil
				break
			}
		}
		klar.In(l, "s.country", vals)
	}
	if c.oneOf("active", "true", "false") {
		l.Where("s.active = ?", boolInt(c.str("active") == "true"))
	}
	return l
}

func listSuppliers(c *Ctx) (any, error) {
	return c.paged(supplierList(c), func(r *sql.Rows) (any, error) { return scanSupplier(r) })
}

func loadSupplier(db DB, id int64) (*Supplier, error) {
	s, err := scanSupplier(db.QueryRow(`SELECT `+supplierColumns+` FROM suppliers s WHERE s.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That supplier does not exist.")
	}
	return s, err
}

func getSupplier(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	return loadSupplier(c.db, id)
}

type supplierInput struct {
	Name             string `json:"name"`
	OrgNo            string `json:"orgNo"`
	Email            string `json:"email"`
	Address          string `json:"address"`
	PostalCode       string `json:"postalCode"`
	City             string `json:"city"`
	Country          string `json:"country"`
	Currency         string `json:"currency"`
	BankAccountNo    string `json:"bankAccountNo"`
	Iban             string `json:"iban"`
	PaymentDays      int    `json:"paymentDays"`
	DefaultAccountID *int64 `json:"defaultAccountId"`
	DefaultVatCode   string `json:"defaultVatCode"`
	Active           *bool  `json:"active"`
	Revision         int    `json:"version"`
}

func (in *supplierInput) validate(c *Ctx, except int64) fieldErrors {
	v := fieldErrors{}
	in.Name, in.Email, in.Iban = strings.TrimSpace(in.Name), strings.TrimSpace(in.Email), strings.ToUpper(strings.ReplaceAll(in.Iban, " ", ""))
	in.Country = strings.ToUpper(strings.TrimSpace(in.Country))
	in.OrgNo = strings.ReplaceAll(strings.TrimSpace(in.OrgNo), " ", "")
	in.BankAccountNo = strings.NewReplacer(" ", "", ".", "").Replace(strings.TrimSpace(in.BankAccountNo))
	in.Address, in.PostalCode, in.City = strings.TrimSpace(in.Address), strings.TrimSpace(in.PostalCode), strings.TrimSpace(in.City)
	if in.Name == "" {
		v.add("name", "Enter the supplier name.")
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
	if in.OrgNo != "" && in.Country == "NO" && !validOrgNo(in.OrgNo) {
		v.add("orgNo", "This is not a valid organisation number.")
	}
	if in.BankAccountNo != "" && !validBankAccount(in.BankAccountNo) {
		v.add("bankAccountNo", "This is not a valid bank account number (eleven digits with a correct check digit).")
	}
	if in.Iban != "" && (len(in.Iban) < 15 || len(in.Iban) > 34) {
		v.add("iban", "An IBAN has 15 to 34 characters.")
	}
	if utf8.RuneCountInString(in.Address) > 120 {
		v.add("address", "Use at most 120 characters.")
	}
	if in.DefaultAccountID != nil {
		var kind string
		var postable, active int
		err := c.db.QueryRow(`SELECT kind,postable,active FROM accounts WHERE id=?`, *in.DefaultAccountID).Scan(&kind, &postable, &active)
		if err != nil || postable != 1 || active != 1 || (kind != "expense" && kind != "asset") {
			v.add("defaultAccountId", "Choose an active expense or asset account that can be posted to.")
		}
	}
	if in.DefaultVatCode != "" {
		var n int
		_ = c.db.QueryRow(`SELECT COUNT(*) FROM vat_codes WHERE code=? AND active=1`, in.DefaultVatCode).Scan(&n)
		if n == 0 {
			v.add("defaultVatCode", "Unknown value.")
		}
	}
	if len(v) == 0 && in.Country == "NO" && in.OrgNo != "" {
		var n int
		_ = c.db.QueryRow(`SELECT COUNT(*) FROM suppliers WHERE country='NO' AND org_no=? AND id<>?`, in.OrgNo, except).Scan(&n)
		if n > 0 {
			v.add("orgNo", "Another supplier already uses this organisation number.")
		}
	}
	return v
}

func createSupplier(c *Ctx) (any, error) {
	var in supplierInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if e := in.validate(c, 0).err(); e != nil {
		return nil, e
	}
	number, err := nextNumber(c.db, "supplier", "L", 6)
	if err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO suppliers(number,name,org_no,email,address,postal_code,city,country,currency,bank_account_no,iban,payment_days,default_account_id,default_vat_code,created_at)
 VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`, number, in.Name, in.OrgNo, in.Email, in.Address, in.PostalCode, in.City, in.Country, in.Currency,
		in.BankAccountNo, in.Iban, in.PaymentDays, in.DefaultAccountID, in.DefaultVatCode, c.stamp())
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.audit("supplier.create", "supplier", id, number+" "+in.Name); err != nil {
		return nil, err
	}
	c.status = 201
	return loadSupplier(c.db, id)
}

func updateSupplier(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in supplierInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := loadSupplier(c.db, id)
	if err != nil {
		return nil, err
	}
	if in.Revision != cur.Revision {
		p := fail(409, "conflict", "Someone else changed this supplier. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	if e := in.validate(c, id).err(); e != nil {
		return nil, e
	}
	active := cur.Active
	if in.Active != nil {
		active = *in.Active
	}
	res, err := c.db.Exec(`UPDATE suppliers SET name=?,org_no=?,email=?,address=?,postal_code=?,city=?,country=?,currency=?,bank_account_no=?,iban=?,payment_days=?,
 default_account_id=?,default_vat_code=?,active=?,version=version+1 WHERE id=? AND version=?`, in.Name, in.OrgNo, in.Email, in.Address, in.PostalCode, in.City,
		in.Country, in.Currency, in.BankAccountNo, in.Iban, in.PaymentDays, in.DefaultAccountID, in.DefaultVatCode, boolInt(active), id, in.Revision)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, fail(409, "conflict", "Someone else changed this supplier. Review their version before saving.")
	}
	var changes []klar.Change
	for _, f := range []struct {
		name     string
		from, to any
	}{{"name", cur.Name, in.Name}, {"orgNo", cur.OrgNo, in.OrgNo}, {"email", cur.Email, in.Email}, {"country", cur.Country, in.Country},
		{"currency", cur.Currency, in.Currency}, {"bankAccountNo", cur.BankAccountNo, in.BankAccountNo}, {"iban", cur.Iban, in.Iban},
		{"paymentDays", cur.PaymentDays, in.PaymentDays}, {"defaultVatCode", cur.DefaultVatCode, in.DefaultVatCode}, {"active", cur.Active, active}} {
		if f.from != f.to {
			changes = append(changes, klar.Change{Field: f.name, From: f.from, To: f.to})
		}
	}
	if err := c.Audit("supplier.update", "supplier", id, cur.Number+" "+in.Name, changes); err != nil {
		return nil, err
	}
	return loadSupplier(c.db, id)
}

func exportSuppliers(c *Ctx) (any, error) {
	header := []string{c.say("Number", "Nummer"), c.say("Name", "Navn"), c.say("Country", "Land"), c.say("Currency", "Valuta"), c.say("Email", "E-post"),
		c.say("Org. no.", "Org.nr."), c.say("Bank account", "Bankkonto"), c.say("Payment days", "Betalingsdager"), c.say("Postings", "Posteringer"), c.say("Active", "Aktiv")}
	return c.writeCSV("suppliers", header, supplierList(c), func(r *sql.Rows) ([]string, error) {
		s, err := scanSupplier(r)
		if err != nil {
			return nil, err
		}
		return []string{s.Number, s.Name, s.Country, s.Currency, s.Email, s.OrgNo, s.BankAccountNo, strconv.Itoa(s.PaymentDays), strconv.Itoa(s.Postings), strconv.FormatBool(s.Active)}, nil
	})
}
