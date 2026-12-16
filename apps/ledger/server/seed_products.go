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
