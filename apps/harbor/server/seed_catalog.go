package main

import (
	"fmt"
	"strings"
	"time"
)

func (g *gen) warehouses() {
	for i, w := range warehouseNames {
		local := fmt.Sprintf("warehouse-%d", i)
		g.whs = append(g.whs, g.id(local))
		g.put(local, "warehouses", w.Name, "active", "", "", "", Object{"region": w.Region, "city": w.City})
	}
}

// eurRate is the NOK value of one EUR in parts per million for a month (illustrative, frozen).
func eurRate(monthsBack int) int64 { return 11_200_000 + int64((monthsBack*37)%17)*30_000 }

func (g *gen) catalog() {
	g.categories()
	g.productList()
	g.priceLists()
	for m := -26; m <= 1; m++ {
		// From the first of the month: the 31st less one month would name the same month twice.
		month := time.Date(g.today.Year(), g.today.Month()+time.Month(m), 1, 0, 0, 0, 0, time.UTC).Format("2006-01")
		g.exec(`INSERT INTO rates(org,currency,month,rate_ppm) VALUES(?,?,?,?)`, g.org, "EUR", month, eurRate(-m+30))
	}
	g.ratesWritten = true
	for a := range g.whs {
		for b := range g.whs {
			if a != b {
				g.exec(`INSERT INTO lanes(org,from_warehouse,to_warehouse,transit_days) VALUES(?,?,?,?)`, g.org, g.whs[a], g.whs[b], 1+(a+b)%3)
			}
		}
	}
	g.resources()
}

func (g *gen) categories() {
	pos := 0
	row := func(id, parent, en, nb, path string) {
		pos++
		g.exec(`INSERT INTO categories(id,org,parent,name_en,name_nb,path,position) VALUES(?,?,?,?,?,?,?)`, g.id(id), g.org, parent, en, nb, path, pos)
	}
	for ti, top := range categoryTree {
		topID := fmt.Sprintf("cat-%d", ti+1)
		row(topID, "", top.EN, top.NB, top.EN)
		for mi, mid := range top.Mids {
			midID := fmt.Sprintf("cat-%d-%d", ti+1, mi+1)
			row(midID, g.id(topID), mid.EN, mid.NB, top.EN+" / "+mid.EN)
			for li, spec := range mid.Leaves {
				p := strings.Split(spec, "|")
				row(fmt.Sprintf("cat-%d-%d-%d", ti+1, mi+1, li+1), g.id(midID), p[0], p[1], top.EN+" / "+mid.EN+" / "+p[0])
			}
		}
	}
}

func (g *gen) productList() {
	leaves := categoryLeaves()
	dockLeaf := leaves[6] // Docks and hubs / Docking stations / USB-C docks
	seen := map[string]bool{"KIT-0000": true, "KIT-0001": true, "KIT-0002": true}
	build := func(local string, k int) gProduct {
		leaf := leaves[k%len(leaves)]
		size := sizeNames[(k/3)%len(sizeNames)]
		finish := finishNames[(k/2)%len(finishNames)]
		series := seriesNames[k%len(seriesNames)]
		p := gProduct{id: g.id(local), home: k % len(g.whs), leaf: leaf, sellable: true}
		p.title = fmt.Sprintf("%s %s %s, %s", series, leaf.Noun, size.Name, finish.Name)
		p.sku = fmt.Sprintf("%s-%s-%s", leaf.Code, size.Code, finish.Code)
		for seen[p.sku] {
			p.sku = fmt.Sprintf("%s-%d", p.sku, k)
		}
		seen[p.sku] = true
		nok := leaf.Base * int64(70+(k*53)%110) / 100
		nok = max(90, nok/10*10)
		p.price = nok * 100
		p.cost = p.price * int64(66+k%9) / 100
		p.vat = 2500
		switch {
		case k%23 == 7:
			p.vat = 1500
		case k%31 == 11:
			p.vat = 0
		}
		p.discontinued = k%16 == 5
		p.sellable = !p.discontinued
		return p
	}
	dock := gProduct{id: g.id("product-dock"), title: "Dock Pro kit", sku: "KIT-0000", home: 0, price: 200000, cost: 133000, vat: 2500, leaf: dockLeaf}
	g.products = append(g.products, dock)
	count := g.size.Products - 1
	for k := 0; k < count; k++ {
		p := build(fmt.Sprintf("product-%03d", k), k)
		switch k {
		case 1:
			p.title, p.sku, p.price, p.cost, p.leaf, p.home = "Dock Legacy kit", "KIT-0001", 150000, 99000, dockLeaf, 0
			p.discontinued, p.sellable = true, false
		case 2:
			p.sku = "KIT-0002"
		}
		g.products = append(g.products, p)
	}
	// The preferred supplier and the substitute of a discontinued product.
	for i := range g.products {
		p := &g.products[i]
		p.supplier = g.suppliers[1+i%(len(g.suppliers)-1)].id
		unit := "pcs"
		if strings.HasPrefix(p.sku, "KIT-") {
			unit = "kit"
		}
		data := Object{"sku": p.sku, "unit": unit, "price": p.price, "cost": p.cost, "currency": "NOK", "category": p.leaf.Path, "vatBp": p.vat,
			"ean": eanOf(p.sku), "preferredSupplier": p.supplier, "weightKg": 2 + i%19}
		status := "active"
		if p.discontinued {
			status = "discontinued"
			data["substitute"] = g.products[(i+7)%len(g.products)].id
			if i == 0 || g.products[(i+7)%len(g.products)].discontinued {
				data["substitute"] = g.id("product-dock")
			}
		}
		if i == 0 {
			data["compatible"] = g.id("product-001")
		}
		local := strings.TrimPrefix(p.id, g.org+"-")
		g.put(local, "products", p.title, status, "", "", "", data)
	}
}

func (g *gen) priceLists() {
	lists := []struct{ local, title, number, currency string }{
		{"pricelist-standard", "Standard", "PL-01", "NOK"}, {"pricelist-public", "Public sector", "PL-02", "NOK"}, {"pricelist-partner", "Partner EUR", "PL-03", "EUR"},
	}
	from := g.date(-400)
	for i, l := range lists {
		g.put(l.local, "price-lists", l.number+" · "+l.title, "active", "", "", "", Object{"number": l.number, "currency": l.currency, "default": i == 0, "validFrom": from})
	}
	rate := eurRate(30)
	for i, p := range g.products {
		g.exec(`INSERT INTO prices(org,list,product,price,currency,valid_from) VALUES(?,?,?,?,?,?)`, g.org, g.id("pricelist-standard"), p.id, p.price, "NOK", from)
		g.exec(`INSERT INTO prices(org,list,product,price,currency,valid_from) VALUES(?,?,?,?,?,?)`, g.org, g.id("pricelist-public"), p.id, p.price*92/100/100*100, "NOK", from)
		if i < g.size.Products/2 {
			g.exec(`INSERT INTO prices(org,list,product,price,currency,valid_from) VALUES(?,?,?,?,?,?)`, g.org, g.id("pricelist-partner"), p.id, (p.price*1_000_000/rate+50)/100*100, "EUR", from)
		}
	}
}

func (g *gen) resources() {
	local := []struct{ id, name, kind string }{{"installation-a", "Team A", "team"}, {"installation-b", "Team B", "team"}, {"van-1", "Van 1", "van"}, {"van-2", "Van 2", "van"}}
	hours := `[{"weekday":1,"from":420,"to":960},{"weekday":2,"from":420,"to":960},{"weekday":3,"from":420,"to":960},{"weekday":4,"from":420,"to":960},{"weekday":5,"from":420,"to":900}]`
	for _, r := range local {
		id := r.id
		if g.org != "harbor" {
			id = g.org + "-" + r.id // the table's key is the id alone
		}
		g.exec(`INSERT INTO resources(id,org,name,kind,warehouse,hours) VALUES(?,?,?,?,?,?)`, id, g.org, r.name, r.kind, g.whs[0], hours)
	}
}

// resourceID is the id of a resource in this organisation.
func (g *gen) resourceID(local string) string {
	if g.org == "harbor" {
		return local
	}
	return g.org + "-" + local
}

// reorderRows gives every sellable product a reorder row in its home warehouse and some a second.
func (g *gen) reorderRows() {
	for i, p := range g.products {
		if i == 0 || !p.sellable {
			continue
		}
		point := int64(20 + i%30)
		g.exec(`INSERT INTO reorder(org,product,warehouse,point,quantity,supplier) VALUES(?,?,?,?,?,?)`, g.org, p.id, g.whs[p.home], point, point*3, p.supplier)
		if i%3 == 0 {
			g.exec(`INSERT INTO reorder(org,product,warehouse,point,quantity,supplier) VALUES(?,?,?,?,?,?)`, g.org, p.id, g.whs[(p.home+1)%len(g.whs)], point/2, point, p.supplier)
		}
	}
}
