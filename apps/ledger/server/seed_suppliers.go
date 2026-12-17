package main

import (
	"fmt"
	"math/rand"
)

// seedSuppliers creates the suppliers (plan 3.5): the vendors the seed already pays by bank
// line come first (domestic goods suppliers, foreign goods suppliers, then the running costs),
// the rest are generated; 12 at the small seed, 400 at the full one. Domestic suppliers have a
// bank account number with a correct MOD11 check digit, foreign ones an IBAN.
func (e *seedEnv) seedSuppliers() error {
	rng := rand.New(rand.NewSource(20260215))
	type named struct{ name, country, currency, account, vat string }
	list := []named{}
	for _, n := range domesticSuppliers {
		list = append(list, named{n, "NO", "NOK", "4300", "1"})
	}
	foreign := []named{{foreignSuppliers[0], "DE", "EUR", "4300", "11"}, {foreignSuppliers[1], "NL", "EUR", "4300", "11"}, {foreignSuppliers[2], "PL", "EUR", "4300", "11"},
		{foreignSuppliers[3], "GB", "GBP", "4300", "11"}, {foreignSuppliers[4], "SE", "SEK", "4300", "11"}}
	list = append(list, foreign...)
	for _, o := range opex {
		list = append(list, named{o.who, "NO", "NOK", o.account, o.vat})
	}
	count := 400
	if e.size.scale > 1 {
		count = 12
	}
	words := []string{"Nord", "Vest", "Fjord", "Kyst", "Havn", "Berg", "Sol", "Storm", "Tind", "Dal"}
	things := []string{"Verktoy", "Emballasje", "Transport", "Service", "Maskin", "Elektro", "Kontor", "Rengjoring", "Data", "Bygg"}
	for i := 0; i < count; i++ {
		var n named
		if i < len(list) {
			n = list[i]
		} else {
			n = named{fmt.Sprintf("%s %s %d AS", words[rng.Intn(len(words))], things[rng.Intn(len(things))], i+1), "NO", "NOK", "6800", "1"}
		}
		number, err := nextNumber(e.db, "supplier", "L", 6)
		if err != nil {
			return err
		}
		bank, iban, org := "", "", ""
		if n.country == "NO" {
			for {
				if b, ok := bankAccountFrom(fmt.Sprintf("%010d", 1000000000+rng.Intn(8999999999))); ok {
					bank = b
					break
				}
			}
			for {
				o := fmt.Sprintf("%08d", 80000000+rng.Intn(19999999))
				if full := o + "0"; validOrgNo(full) {
					org = full
					break
				}
				for d := 1; d <= 9; d++ {
					if full := fmt.Sprintf("%s%d", o, d); validOrgNo(full) {
						org = full
						break
					}
				}
				if org != "" {
					break
				}
			}
		} else {
			iban = fmt.Sprintf("%s%02d%016d", n.country, 10+rng.Intn(89), rng.Int63n(9999999999999999))
		}
		var account any
		if id, ok := e.ids[n.account]; ok {
			account = id
		}
		days := []int{14, 20, 30, 30, 45}[rng.Intn(5)]
		if _, err := e.db.Exec(`INSERT INTO suppliers(number,name,org_no,email,address,postal_code,city,country,currency,bank_account_no,iban,payment_days,default_account_id,default_vat_code,active,created_at)
 VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`, number, n.name, org, fmt.Sprintf("invoices%d@supplier.example", i+1), "", "", "", n.country, n.currency, bank, iban, days, account, n.vat,
			boolInt(i%37 != 36), e.at); err != nil {
			return err
		}
	}
	return nil
}
