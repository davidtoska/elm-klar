package main

import (
	"fmt"
	"strings"
)

// seedEdgeCases lists the edge cases the seed writes, by name (the README lists the same).
var seedEdgeCases = []string{
	"customer Ålesund Sjømat & Utstyr AS", "customer O'Neill & Sønner AS", "a product name of 120 characters",
	"a customer with every optional field empty", "a zero-amount sample order", "an invoice overdue today",
	"a request titled =SUM(A1) please quote", "the deactivated user Kai", "the 250-line order (60 lines in the small seed)",
}

// edgeCases writes the records that stretch the screens: awkward characters, empty fields, a
// zero amount, a spreadsheet formula in text, a very long name and a very long order.
func (g *gen) edgeCases() {
	address := func(i int) Object {
		return Object{"street": streetNames[i%len(streetNames)] + " 3", "postcode": "6003", "city": "Ålesund"}
	}
	for i, name := range []string{"Ålesund Sjømat & Utstyr AS", "O'Neill & Sønner AS"} {
		local := []string{"customer-alesund", "customer-oneill"}[i]
		c := gCustomer{id: g.id(local), name: name, list: "pricelist-standard", sites: 1, terms: 30, manager: "morgan"}
		g.customers = append(g.customers, c)
		g.put(local, "customers", name, "active", "", c.id, "", Object{"number": fmt.Sprintf("C-%d", 10901+i), "email": local + "@example.invalid", "sites": []Object{{"id": "site-01", "name": "Kaia & lager", "contact": "Åse Ødegård", "access": "Weekdays 09:00–16:00", "accessDays": []int{1, 2, 3, 4, 5}, "accessFrom": 540, "accessTo": 960, "quantity": 5}},
			"creditLimit": int64(50_000_000), "segment": "private", "currency": "NOK", "accountManager": "morgan", "paymentTerms": 30, "priceList": g.id("pricelist-standard"), "orgNumber": orgNumberFor(8000 + i + g.oi*5000), "address": address(i)})
	}
	empty := gCustomer{id: g.id("customer-empty"), name: "Customer with no details", list: "pricelist-standard", sites: 1, terms: 30, manager: "morgan"}
	g.put("customer-empty", "customers", empty.name, "active", "", empty.id, "", Object{})
	long := strings.Repeat("Fjord sit-stand desk 160x80 oak with cable tray and ", 3)[:120]
	g.put("product-long-name", "products", long, "active", "", "", "", Object{"sku": "LNG-0001", "unit": "pcs", "price": int64(990000), "cost": int64(600000), "currency": "NOK", "vatBp": 2500, "category": g.products[1].leaf.Path})
	g.put("request-formula", "requests", "=SUM(A1) please quote", "received", "", g.customers[1].id, "", Object{"customer": g.customers[1].id, "number": g.number("REQ-", 5000), "product": g.products[1].id, "quantity": 1, "price": g.products[1].price, "currency": "NOK", "due": g.wd(9), "owner": "morgan", "notes": "=HYPERLINK(\"http://example.invalid\") should stay text."})
	// A zero-amount sample order, delivered and closed.
	sample, number := g.products[2], g.number("ORD-", 10001)
	g.put("order-sample", "orders", number+" · Sample", "closed", "", g.customers[2].id, "", Object{"number": number, "currency": "NOK", "total": int64(0), "due": g.wd(-3), "warehouse": g.whs[sample.home], "financial": "settled", "exception": "none", "owner": "morgan",
		"lines": []Object{{"id": "line-1", "product": sample.id, "site": "site-01", "quantity": 1, "price": int64(0), "discount": int64(0), "vat": sample.vat, "cost": sample.cost, "delivered": 1, "due": g.wd(-3)}}})
	// An invoice that is overdue today: it fell due on the working day before.
	due := workday(g.today, -1).Format("2006-01-02")
	g.put("invoice-overdue", "invoices", "Invoice · INV-39999", "issued", "", g.customers[3].id, "", Object{"reference": "INV-39999", "direction": "customer", "total": int64(1_000_000), "vat": int64(250_000), "gross": int64(1_250_000), "currency": "NOK", "issued": g.date(-35), "due": due, "paid": int64(0)})
	// The long order.
	n := 250
	if g.size.Name != "full" {
		n = 60
	}
	var lines []Object
	var sum int64
	for i := 0; i < n; i++ {
		p := g.products[1+i%(len(g.products)-1)]
		net := lineNet(2, p.price, 0)
		sum += net
		lines = append(lines, Object{"id": fmt.Sprintf("line-%d", i+1), "product": p.id, "site": "site-01", "quantity": 2, "price": p.price, "discount": int64(0), "vat": p.vat, "cost": p.cost, "delivered": 2, "due": g.wd(-20)})
	}
	number = g.number("ORD-", 10001)
	g.put("order-long", "orders", number+" · Bulk order", "closed", "", g.customers[4].id, "", Object{"number": number, "currency": "NOK", "total": sum, "due": g.wd(-20), "warehouse": g.whs[0], "financial": "settled", "exception": "none", "owner": "noor", "lines": lines})
}
