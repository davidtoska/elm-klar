package main

import "fmt"

// parties writes the suppliers and the customers (with their sites).
func (g *gen) parties() {
	for i := 0; i < g.size.Suppliers; i++ {
		local := fmt.Sprintf("supplier-%03d", i)
		switch i {
		case 0:
			local = "supplier-north"
		case 1:
			local = "supplier-east"
		case 2:
			local = "supplier-west"
		}
		name := supplierNames[i%len(supplierNames)]
		if i >= len(supplierNames) {
			name = fmt.Sprintf("%s %d", name, i/len(supplierNames)+1)
		}
		s := gSupplier{id: g.id(local), name: name, eur: i > 2 && i%4 == 3, lead: 3 + (i*5)%33}
		if i < 3 {
			s.lead = 5
		}
		g.suppliers = append(g.suppliers, s)
		currency := "NOK"
		if s.eur {
			currency = "EUR"
		}
		g.put(local, "suppliers", name, "active", "", "", s.id, Object{"number": fmt.Sprintf("S-%d", 2041+i), "currency": currency, "leadDays": s.lead, "onTimeRate": 70 + (i*7)%30, "minOrder": 10 + (i*5)%40, "buyer": "lin",
			"notes": "Local simulated supplier. Outbound messages never leave this application."})
	}
	for i := 0; i < g.size.Customers; i++ {
		local := fmt.Sprintf("customer-%03d", i)
		public := i%6 == 2
		name := namePrefix[i%len(namePrefix)] + " " + nameSuffix[(i/len(namePrefix)+i%len(namePrefix))%len(nameSuffix)]
		if public {
			name = namePrefix[i%len(namePrefix)] + " " + publicSuffix[(i/len(namePrefix)+i)%len(publicSuffix)]
		}
		if i >= len(namePrefix)*len(nameSuffix) {
			name = fmt.Sprintf("%s %d", name, i/(len(namePrefix)*len(nameSuffix))+1)
		}
		c := gCustomer{id: g.id(local), name: name, sites: 1 + i%4, terms: []int{14, 30, 45}[i%3], eur: i%20 == 13, manager: []string{"morgan", "noor"}[i%2], list: "pricelist-standard"}
		c.exempt = c.eur
		segment := "private"
		switch {
		case c.eur:
			c.list, segment = "pricelist-partner", "partner"
		case public:
			c.list, segment = "pricelist-public", "public"
		}
		if i == 0 {
			local, c.id, c.name, c.sites, c.terms, c.eur, c.exempt, c.manager, c.list, segment = "customer-beacon", g.id("customer-beacon"), "Beacon Offices", 12, 30, false, false, "morgan", "pricelist-standard", "private"
		}
		g.customers = append(g.customers, c)
		sites := []Object{}
		for s := 1; s <= c.sites; s++ {
			contact, label, quantity := contactNames[(i+s)%len(contactNames)], fmt.Sprintf("%s %02d", siteNames[(i+s)%len(siteNames)], s), 5+(i+s)%16
			if i == 0 {
				contact, label, quantity = "Site coordinator", fmt.Sprintf("Location %02d", s), 10
				if s == 12 {
					contact = ""
				}
			}
			sites = append(sites, Object{"id": fmt.Sprintf("site-%02d", s), "name": label, "contact": contact, "access": "Weekdays 09:00–16:00", "accessDays": []int{1, 2, 3, 4, 5}, "accessFrom": 540, "accessTo": 960, "quantity": quantity})
		}
		limit := int64(200_000+(i*131_071)%1_800_000) / 10_000 * 10_000 * 100
		if i == 0 {
			limit = 200_000_000
		}
		if i%33 == 7 { // 3 % of the customers carry a limit below what they already buy
			limit = 2_000_000
		}
		data := Object{"number": fmt.Sprintf("C-%d", 10401+i), "email": fmt.Sprintf("customer%d@example.invalid", i), "sites": sites, "creditLimit": limit, "segment": segment, "currency": "NOK", "accountManager": c.manager,
			"paymentTerms": c.terms, "priceList": g.id(c.list), "orgNumber": orgNumberFor(i + g.oi*5000), "warehouse": g.whs[i%len(g.whs)],
			"address": Object{"street": fmt.Sprintf("%s %d", streetNames[i%len(streetNames)], 1+(i*7)%90), "postcode": fmt.Sprintf("%04d", 150+(i*37)%9000), "city": cityNames[i%len(cityNames)]},
			"notes":   "Synthetic customer. Confirm the contact and access window at every site."}
		if c.eur {
			data["currency"], data["vat"], data["vatReason"] = "EUR", "exempt", "Export outside Norway"
		}
		if i == 0 {
			data["warehouse"] = g.whs[0]
		}
		g.put(local, "customers", c.name, "active", "", c.id, "", data)
	}
}
