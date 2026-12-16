package main

import (
	"fmt"
	"math/rand"
)

var productKinds = []struct{ en, nb string }{
	{"Consulting", "Rådgivning"}, {"Support plan", "Supportavtale"}, {"Licence", "Lisens"}, {"Workshop", "Workshop"},
	{"Hosting", "Hosting"}, {"Training", "Opplæring"}, {"Audit", "Revisjon"}, {"Cable set", "Kabelsett"},
	{"Sensor", "Sensor"}, {"Terminal", "Terminal"},
}

// seedProducts fills the catalogue: 320 products at the full seed, 30 at the small one. Prices
// are NOK minor units; services sell on the services accounts, goods on 3200.
func seedProducts(db DB, ids map[string]int64, scale int, rng *rand.Rand) error {
	n := 30
	if scale == 1 {
		n = 320
	}
	svc := []string{"3100", "3110", "3120", "3130"}
	for i := 0; i < n; i++ {
		k := productKinds[i%len(productKinds)]
		kind, acc, unit := "service", ids[svc[i%len(svc)]], "hour"
		if i%len(productKinds) >= 7 {
			kind, acc, unit = "goods", ids["3200"], "pcs"
		}
		code := "3"
		switch {
		case i%17 == 5:
			code = "31"
		case i%23 == 7:
			code = "5"
		}
		price := int64(20_000 + rng.Intn(180)*5_000)
		if _, err := db.Exec(`INSERT INTO products(sku,name,name_nb,unit,unit_price,account_id,vat_code,kind,active) VALUES(?,?,?,?,?,?,?,?,?)`,
			fmt.Sprintf("P-%04d", i+1), fmt.Sprintf("%s %d", k.en, i/len(productKinds)+1), fmt.Sprintf("%s %d", k.nb, i/len(productKinds)+1),
			unit, price, acc, code, kind, boolInt(i%41 != 40)); err != nil {
			return err
		}
	}
	return nil
}

type catalogueProduct struct {
	id           int64
	name, nameNb string
	unit         string
}

// loadCatalogue reads the active products the seeded invoice lines may name.
func loadCatalogue(db DB) ([]catalogueProduct, error) {
	rows, err := db.Query(`SELECT id,name,name_nb,unit FROM products WHERE active=1 ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []catalogueProduct
	for rows.Next() {
		var p catalogueProduct
		if err := rows.Scan(&p.id, &p.name, &p.nameNb, &p.unit); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// useProducts names a product on most seeded lines (line k of invoice n, so the choice needs no
// random numbers of the main seed): the line keeps its price, VAT and account and takes the
// product's description (the customer's language is not known here: English) and unit. A few
// lines stay free text, as they do in real invoicing.
func useProducts(lines []InvoiceLine, catalogue []catalogueProduct, n int) {
	if len(catalogue) == 0 {
		return
	}
	for k := range lines {
		h := (n*7919 + k*104729) % 1000003
		if h%5 == 0 {
			continue
		}
		p := catalogue[h%len(catalogue)]
		id := p.id
		lines[k].ProductID = &id
		lines[k].Description = p.name
		lines[k].Unit = p.unit
	}
}
