package main

import (
	"database/sql"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The register the invoices are written from (plan S31): products and the company itself.

type productInput struct {
	Sku       string `json:"sku"`
	Name      string `json:"name"`
	NameNb    string `json:"nameNb"`
	Unit      string `json:"unit"`
	UnitPrice int64  `json:"unitPrice"`
	AccountID int64  `json:"accountId"`
	VatCode   string `json:"vatCode"`
	Kind      string `json:"kind"`
	Active    bool   `json:"active"`
	Revision  int    `json:"version"`
}

func (in *productInput) validate(c *Ctx, except int64) fieldErrors {
	v := fieldErrors{}
	in.Sku, in.Name, in.NameNb, in.Unit = strings.TrimSpace(in.Sku), strings.TrimSpace(in.Name), strings.TrimSpace(in.NameNb), strings.TrimSpace(in.Unit)
	if in.Sku == "" {
		v.add("sku", "Enter the product number.")
	} else if utf8.RuneCountInString(in.Sku) > 30 {
		v.add("sku", "Use at most 30 characters.")
	}
	if in.Name == "" {
		v.add("name", "Enter the product name.")
	}
	for field, text := range map[string]string{"name": in.Name, "nameNb": in.NameNb} {
		if utf8.RuneCountInString(text) > 120 {
			v.add(field, "Use at most 120 characters.")
		}
	}
	if in.Unit == "" || utf8.RuneCountInString(in.Unit) > 12 {
		v.add("unit", "Enter a unit of 1 to 12 characters.")
	}
	if in.UnitPrice < 0 || in.UnitPrice > 100_000_000_00 {
		v.add("unitPrice", "Enter a price from 0 to 100,000,000.")
	}
	if in.Kind != "goods" && in.Kind != "service" {
		v.add("kind", "Unknown value.")
	}
	var n int
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM accounts WHERE id=? AND kind='revenue' AND postable=1 AND active=1`, in.AccountID).Scan(&n); err != nil || n == 0 {
		v.add("accountId", "Choose an active revenue account that can be posted to.")
	}
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM vat_codes WHERE code=? AND active=1 AND direction IN ('output','none')`, in.VatCode).Scan(&n); err != nil || n == 0 {
		v.add("vatCode", "Choose a VAT code for sales.")
	}
	if v["sku"] == "" {
		if err := c.db.QueryRow(`SELECT COUNT(*) FROM products WHERE sku=? COLLATE NOCASE AND id<>?`, in.Sku, except).Scan(&n); err != nil || n > 0 {
			v.add("sku", "Another product already uses this number.")
		}
	}
	return v
}

func loadProduct(db DB, id int64) (*Product, error) {
	p, err := scanProduct(db.QueryRow(`SELECT `+productColumns+` FROM `+productFrom+` WHERE p.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That product does not exist.")
	}
	return &p, err
}

func createProduct(c *Ctx) (any, error) {
	var in productInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if e := in.validate(c, 0).err(); e != nil {
		return nil, e
	}
	res, err := c.db.Exec(`INSERT INTO products(sku,name,name_nb,unit,unit_price,account_id,vat_code,kind,active) VALUES(?,?,?,?,?,?,?,?,?)`,
		in.Sku, in.Name, in.NameNb, in.Unit, in.UnitPrice, in.AccountID, in.VatCode, in.Kind, boolInt(in.Active))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.audit("product.create", "product", id, in.Sku+" "+in.Name); err != nil {
		return nil, err
	}
	c.status = 201
	return loadProduct(c.db, id)
}

// updateProduct changes what new lines are filled with; the lines of invoices keep their own copy.
func updateProduct(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in productInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := loadProduct(c.db, id)
	if err != nil {
		return nil, err
	}
	if in.Revision != cur.Revision {
		p := fail(409, "conflict", "Someone else changed this product. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	if e := in.validate(c, id).err(); e != nil {
		return nil, e
	}
	if _, err := c.db.Exec(`UPDATE products SET sku=?,name=?,name_nb=?,unit=?,unit_price=?,account_id=?,vat_code=?,kind=?,active=?,version=version+1 WHERE id=?`,
		in.Sku, in.Name, in.NameNb, in.Unit, in.UnitPrice, in.AccountID, in.VatCode, in.Kind, boolInt(in.Active), id); err != nil {
		return nil, err
	}
	changes := changedFields([]fieldChange{{"sku", cur.Sku, in.Sku}, {"name", cur.Name, in.Name}, {"nameNb", cur.NameNb, in.NameNb}, {"unit", cur.Unit, in.Unit},
		{"unitPrice", cur.UnitPrice, in.UnitPrice}, {"accountId", cur.AccountID, in.AccountID}, {"vatCode", cur.VatCode, in.VatCode}, {"kind", cur.Kind, in.Kind}, {"active", cur.Active, in.Active}})
	if err := c.Audit("product.update", "product", id, in.Sku+" "+in.Name, changes); err != nil {
		return nil, err
	}
	return loadProduct(c.db, id)
}

type fieldChange struct {
	name     string
	from, to any
}

func changedFields(all []fieldChange) []klar.Change {
	var out []klar.Change
	for _, f := range all {
		if f.from != f.to {
			out = append(out, klar.Change{Field: f.name, From: f.from, To: f.to})
		}
	}
	return out
}

type companyInput struct {
	Name           string `json:"name"`
	OrgNo          string `json:"orgNo"`
	Address        string `json:"address"`
	PostalCode     string `json:"postalCode"`
	City           string `json:"city"`
	BankAccountNo  string `json:"bankAccountNo"`
	Iban           string `json:"iban"`
	TermsDays      int    `json:"invoiceTermsDays"`
	Threshold      int64  `json:"billApprovalThreshold"`
	ReminderFee    int64  `json:"reminderFee"`
	ReminderFeeMax int64  `json:"reminderFeeMax"`
	Version        int    `json:"version"`
}

// PUT /api/company: what is printed on new invoices, the terms a new customer gets, and the gross
// amount from which a bill needs a second approval.
func updateCompany(c *Ctx) (any, error) {
	var in companyInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := loadCompany(c.db)
	if err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		p := fail(409, "conflict", "Someone else changed the company. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	digits := strings.NewReplacer(" ", "", ".", "")
	in.Name, in.Address, in.PostalCode, in.City = strings.TrimSpace(in.Name), strings.TrimSpace(in.Address), strings.TrimSpace(in.PostalCode), strings.TrimSpace(in.City)
	in.OrgNo, in.BankAccountNo = digits.Replace(in.OrgNo), digits.Replace(in.BankAccountNo)
	in.Iban = strings.ToUpper(digits.Replace(in.Iban))
	v := fieldErrors{}
	if in.Name == "" {
		v.add("name", "Enter the company name.")
	}
	for field, text := range map[string]string{"name": in.Name, "address": in.Address, "postalCode": in.PostalCode, "city": in.City} {
		if utf8.RuneCountInString(text) > 120 {
			v.add(field, "Use at most 120 characters.")
		}
	}
	if !validOrgNo(in.OrgNo) {
		v.add("orgNo", "This is not a valid organisation number.")
	}
	if !validBankAccount(in.BankAccountNo) {
		v.add("bankAccountNo", "This is not a valid bank account number (eleven digits with a correct check digit).")
	}
	if in.Iban != "" && (len(in.Iban) < 15 || len(in.Iban) > 34) {
		v.add("iban", "An IBAN has 15 to 34 characters.")
	}
	if in.TermsDays < 0 || in.TermsDays > 120 {
		v.add("invoiceTermsDays", "Use 0 to 120 days.")
	}
	if in.Threshold < 0 {
		v.add("billApprovalThreshold", "Enter an amount of 0 or more.")
	}
	if in.ReminderFeeMax < 0 || in.ReminderFeeMax > maxAmount {
		v.add("reminderFeeMax", "Enter an amount of 0 or more.")
	} else if in.ReminderFee < 0 || in.ReminderFee > in.ReminderFeeMax {
		v.add("reminderFee", "The fee can be at most "+moneyText(in.ReminderFeeMax, "NOK")+".")
	}
	if e := v.err(); e != nil {
		return nil, e
	}
	if _, err := c.db.Exec(`UPDATE company SET name=?,org_no=?,address=?,postal_code=?,city=?,bank_account_no=?,iban=?,invoice_terms_days=?,bill_approval_threshold=?,reminder_fee=?,reminder_fee_max=?,version=version+1 WHERE id=1`,
		in.Name, in.OrgNo, in.Address, in.PostalCode, in.City, in.BankAccountNo, in.Iban, in.TermsDays, in.Threshold, in.ReminderFee, in.ReminderFeeMax); err != nil {
		return nil, err
	}
	changes := changedFields([]fieldChange{{"name", cur.Name, in.Name}, {"orgNo", cur.OrgNo, in.OrgNo}, {"address", cur.Address, in.Address}, {"postalCode", cur.PostalCode, in.PostalCode},
		{"city", cur.City, in.City}, {"bankAccountNo", cur.BankAccountNo, in.BankAccountNo}, {"iban", cur.Iban, in.Iban}, {"invoiceTermsDays", cur.TermsDays, in.TermsDays},
		{"billApprovalThreshold", cur.Threshold, in.Threshold}, {"reminderFee", cur.ReminderFee, in.ReminderFee}, {"reminderFeeMax", cur.ReminderFeeMax, in.ReminderFeeMax}})
	if err := c.Audit("company.update", "company", 1, in.Name, changes); err != nil {
		return nil, err
	}
	return loadCompany(c.db)
}
