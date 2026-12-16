package main

import (
	"database/sql"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// lineIn is one line of a draft as the editor sends it. A line may name a product; the account
// and VAT code are the user's only with ledger.read (plan 5.6), otherwise they come from the
// product, or from the defaults for a free-text line. vatBp is the old way to give a rate and is
// still read for a user who may set codes.
type lineIn struct {
	ProductID   *int64 `json:"productId"`
	Description string `json:"description"`
	Quantity    int64  `json:"quantity"`
	Unit        string `json:"unit"`
	UnitPrice   int64  `json:"unitPrice"`
	DiscountBp  int    `json:"discountBp"`
	VatCode     string `json:"vatCode"`
	VatBp       *int   `json:"vatBp"`
	AccountID   *int64 `json:"accountId"`
}

// resolvedLine is a line after the product, the account and the VAT code are settled.
type resolvedLine struct {
	ProductID   *int64
	Description string
	Unit        string
	Quantity    int64
	UnitPrice   int64
	DiscountBp  int
	VatBp       int
	VatCode     string
	AccountID   int64
}

// Product is one row of the product list.
type Product struct {
	ID          int64  `json:"id"`
	Sku         string `json:"sku"`
	Name        string `json:"name"`
	NameNb      string `json:"nameNb"`
	Unit        string `json:"unit"`
	UnitPrice   int64  `json:"unitPrice"` // NOK minor units
	AccountID   int64  `json:"accountId"`
	VatCode     string `json:"vatCode"`
	VatBp       int    `json:"vatBp"`
	Kind        string `json:"kind"`
	Active      bool   `json:"active"`
	Revision    int    `json:"version"`
	AccountCode string `json:"-"`
}

const productColumns = `p.id,p.sku,p.name,p.name_nb,p.unit,p.unit_price,p.account_id,p.vat_code,COALESCE(v.rate_bp,0),p.kind,p.active,p.version`
const productFrom = `products p LEFT JOIN vat_codes v ON v.code=p.vat_code`

func scanProduct(r interface{ Scan(...any) error }) (Product, error) {
	var p Product
	var active int
	err := r.Scan(&p.ID, &p.Sku, &p.Name, &p.NameNb, &p.Unit, &p.UnitPrice, &p.AccountID, &p.VatCode, &p.VatBp, &p.Kind, &active, &p.Revision)
	p.Active = active == 1
	return p, err
}

func listProducts(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: productColumns,
		From:    productFrom,
		Sorts:   map[string]string{"name": "p.name COLLATE NOCASE", "sku": "p.sku", "unitPrice": "p.unit_price"},
		Sort:    "name", Key: "p.id",
	}
	l.Search(c.str("q"), "p.sku", "p.name", "p.name_nb")
	if c.oneOf("kind", "goods", "service") {
		l.Where("p.kind = ?", c.str("kind"))
	}
	if c.oneOf("active", "true", "false") {
		if c.str("active") == "true" {
			l.Where("p.active = 1")
		} else {
			l.Where("p.active = 0")
		}
	}
	return c.paged(l, func(r *sql.Rows) (any, error) { return scanProduct(r) })
}

func withWarnings(inv *Invoice, err error) func([]string) (any, error) {
	return func(w []string) (any, error) {
		if err != nil {
			return nil, err
		}
		inv.Warnings = w
		return inv, nil
	}
}

// resolveLines settles product, account and VAT code of every line and reports what is wrong
// in v. A code with a rate on an invoice to a customer outside Norway is allowed but answered
// as a warning (the plan's `warnings` list).
func resolveLines(c *Ctx, in []lineIn, cust *Customer, v fieldErrors) ([]resolvedLine, []string, error) {
	var out []resolvedLine
	var warnings []string
	if len(in) == 0 {
		v.add("lines", "Add at least one line.")
	}
	if len(in) > 100 {
		v.add("lines", "An invoice may have at most 100 lines.")
	}
	mayCode := c.user.can("ledger.read")
	foreign := cust != nil && cust.Country != "" && cust.Country != "NO"
	for i, l := range in {
		key := func(f string) string { return "lines." + strconv.Itoa(i) + "." + f }
		r := resolvedLine{Description: strings.TrimSpace(l.Description), Unit: strings.TrimSpace(l.Unit), Quantity: l.Quantity, UnitPrice: l.UnitPrice, DiscountBp: l.DiscountBp}
		var productCode string
		var productAccount int64
		if l.ProductID != nil {
			var name, nameNb, unit string
			var active int
			err := c.db.QueryRow(`SELECT name,name_nb,unit,account_id,vat_code,active FROM products WHERE id=?`, *l.ProductID).
				Scan(&name, &nameNb, &unit, &productAccount, &productCode, &active)
			switch {
			case err == sql.ErrNoRows || (err == nil && active != 1):
				v.add(key("productId"), "Choose an active product.")
			case err != nil:
				return nil, nil, err
			default:
				id := *l.ProductID
				r.ProductID = &id
				if r.Description == "" {
					r.Description = c.say(name, firstNonEmpty(nameNb, name))
				}
				if r.Unit == "" {
					r.Unit = unit
				}
			}
		}
		if r.Description == "" {
			v.add(key("description"), "Describe the line.")
		}
		if r.Quantity <= 0 || r.Quantity > 1_000_000 {
			v.add(key("quantity"), "Use a whole quantity from 1 to 1000000.")
		}
		if r.UnitPrice < 0 || r.UnitPrice > maxAmount {
			v.add(key("unitPrice"), "Enter a price that is not negative.")
		}
		if r.DiscountBp < 0 || r.DiscountBp > 10000 {
			v.add(key("discountBp"), "Use a discount from 0 to 100 percent.")
		}
		// Account: the user's only with ledger.read, else the product's, else sales of services.
		r.AccountID = productAccount
		if mayCode && l.AccountID != nil {
			var kind string
			var postable, active int
			err := c.db.QueryRow(`SELECT kind,postable,active FROM accounts WHERE id=?`, *l.AccountID).Scan(&kind, &postable, &active)
			switch {
			case err == sql.ErrNoRows || (err == nil && (kind != "revenue" || postable != 1 || active != 1)):
				v.add(key("accountId"), "Choose an active revenue account.")
			case err != nil:
				return nil, nil, err
			default:
				r.AccountID = *l.AccountID
			}
		}
		if r.AccountID == 0 {
			id, err := accountIDByCode(c.db, codeRevenue)
			if err != nil {
				return nil, nil, err
			}
			r.AccountID = id
		}
		// VAT code: the user's only with ledger.read; the default is the product's code for a
		// customer in Norway and 52 for one outside it.
		code := ""
		switch {
		case mayCode && l.VatCode != "":
			code = l.VatCode
		case mayCode && l.VatBp != nil:
			if !validVatBp(*l.VatBp) {
				v.add(key("vatBp"), "Use 0, 12, 15 or 25 percent.")
			}
			code = vatCodeForBp(*l.VatBp)
		case foreign:
			code = "52"
		case productCode != "":
			code = productCode
		default:
			code = "3"
		}
		info, found, err := loadVat(c.db, code)
		if err != nil {
			return nil, nil, err
		}
		switch {
		case !found || (info.Direction != "output" && info.Direction != "none"):
			if _, bad := v[key("vatBp")]; !bad {
				v.add(key("vatCode"), "Use an output VAT code or one without tax.")
			}
		default:
			r.VatCode, r.VatBp = code, int(info.RateBp)
			if foreign && info.RateBp > 0 {
				warnings = append(warnings, c.say(
					"Line "+strconv.Itoa(i+1)+": VAT code "+code+" charges VAT, but the customer is outside Norway. Export is normally code 52.",
					"Linje "+strconv.Itoa(i+1)+": mva-kode "+code+" gir mva, men kunden er utenfor Norge. Eksport er vanligvis kode 52."))
			}
		}
		out = append(out, r)
	}
	return out, warnings, nil
}

func firstNonEmpty(a, b string) string {
	if a != "" {
		return a
	}
	return b
}
