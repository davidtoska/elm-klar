package main

import (
	"fmt"
	"math"
	"sort"
	"strings"
)

type sCustomer struct {
	id      int64
	idx     int
	name    string
	segment string
	depot   int
	weight  float64
	contact string
	phone   string
	addrs   []*sAddr // site addresses
	recips  []*sAddr // recipient addresses
}

type sAddr struct {
	id     int64
	cust   *sCustomer
	depot  int
	area   int // index in the depot's areas
	x, y   int
	postal string
	city   string
	street string
	kind   string
}

// deck is a weighted list of addresses: a draw picks an address in proportion to the weight of
// its customer (a few customers have most of the orders, plan section 3).
type deck struct {
	cum   []float64
	items []*sAddr
}

func (d *deck) add(a *sAddr, w float64) {
	total := w
	if n := len(d.cum); n > 0 {
		total += d.cum[n-1]
	}
	d.cum = append(d.cum, total)
	d.items = append(d.items, a)
}

func (d *deck) draw(r seedRand) *sAddr {
	if len(d.items) == 0 {
		return nil
	}
	x := r.Float64() * d.cum[len(d.cum)-1]
	i := sort.SearchFloat64s(d.cum, x)
	if i >= len(d.items) {
		i = len(d.items) - 1
	}
	return d.items[i]
}

var segmentWeights = []struct {
	name string
	pct  int
}{{"pharmacy", 20}, {"building", 12}, {"grocery", 18}, {"retail", 20}, {"webshop", 22}, {"public", 8}}

var companyHeads = []string{"Nordic", "Fjord", "Polar", "Viking", "Aurora", "Granit", "Skog", "Kyst", "Fjell", "Blå", "Norsk", "Alfa", "Delta", "Sol", "Havn", "Bjørk", "Ørn", "Vestland"}
var companyTails = []string{"Parts", "Foods", "Medical", "Office", "Build", "Garden", "Tech", "Pharma", "Books", "Wear", "Tools", "Energy", "Print", "Fresh", "Home", "Sport"}
var streetNames = []string{"Storgata", "Kirkeveien", "Havnegata", "Skolegata", "Industriveien", "Parkveien", "Strandveien", "Fabrikkveien", "Torggata", "Bakkegata", "Elvegata", "Møllegata", "Sjøgata", "Åsveien", "Lyngveien", "Nordre gate", "Fjordveien", "Bryggeveien"}

// orgNumber gives the next valid Norwegian organisation number (mod 11, weights 3 2 7 6 5 4 3 2).
func orgNumber(n *int) string {
	for {
		*n++
		digits := fmt.Sprintf("%08d", *n)
		sum := 0
		for i, w := range []int{3, 2, 7, 6, 5, 4, 3, 2} {
			sum += int(digits[i]-'0') * w
		}
		check := 11 - sum%11
		if check == 11 {
			check = 0
		}
		if check != 10 {
			return fmt.Sprintf("%s%d", digits, check)
		}
	}
}

func (sd *seeder) segmentFor(i int) string {
	roll := sd.rng.IntN(100)
	for _, s := range segmentWeights {
		if roll < s.pct {
			return s.name
		}
		roll -= s.pct
	}
	return "retail"
}

func (sd *seeder) customerName(i int, segment string, used map[string]bool) string {
	city := depotSeeds[sd.rng.IntN(sd.spec.depots)].city
	var name string
	switch segment {
	case "pharmacy":
		name = "Apotek " + sd.rng.pick(companyHeads) + "torget"
	case "building":
		name = sd.rng.pick(companyHeads) + "bygg AS"
	case "grocery":
		name = sd.rng.pick(companyHeads) + " Dagligvare"
	case "webshop":
		name = sd.rng.pick(companyHeads) + sd.rng.pick(companyTails) + " Nettbutikk"
	case "public":
		name = city + " kommune, " + sd.rng.pick([]string{"helse", "skole", "teknisk drift", "bibliotek"})
	default:
		name = sd.rng.pick(companyHeads) + " " + sd.rng.pick(companyTails) + " AS"
	}
	if used[name] {
		name = fmt.Sprintf("%s %d", name, i+1)
	}
	used[name] = true
	return name
}

// newAddress writes one address of a customer inside an area of its depot.
func (sd *seeder) newAddress(c *sCustomer, kind string, area int, label string) *sAddr {
	d := sd.depots[c.depot]
	a := d.areas[area]
	street := fmt.Sprintf("%s %d", sd.rng.pick(streetNames), 1+sd.rng.IntN(120))
	postal := fmt.Sprintf("%04d", a.from+sd.rng.IntN(a.to-a.from+1))
	city := d.city
	if a.kind == "regional" {
		city = a.name
	}
	x, y := offsetIn(a.cx, a.cy, a.radius, street)
	var service any
	if sd.rng.chance(10) {
		service = 10
	}
	note := ""
	if sd.rng.chance(15) {
		note = sd.rng.pick([]string{"Ring på døra to ganger", "Use the side entrance", "Port code at the gate: ask the driver to call", "Levering bak bygget"})
	}
	id := sd.exec(`INSERT INTO addresses(customer_id,kind,label,street,postal_code,city,depot_id,area_id,x_m,y_m,service_min,access_note,created_at,updated_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)`, c.id, kind, label, street, postal, city, d.id, a.id, x, y, service, note, sd.created, sd.created)
	ad := &sAddr{id: id, cust: c, depot: c.depot, area: area, x: x, y: y, postal: postal, city: city, street: street, kind: kind}
	sd.addrs = append(sd.addrs, ad)
	return ad
}

func (sd *seeder) seedCustomers() {
	total := 0
	for _, b := range sd.spec.routesBase[:sd.spec.depots] {
		total += b
	}
	used := map[string]bool{}
	org := 91234567
	for i := 0; i < sd.spec.customers; i++ {
		c := &sCustomer{idx: i, segment: sd.segmentFor(i), weight: 1 / math.Pow(float64(i+1), 0.75)}
		roll := sd.rng.IntN(total)
		for d, b := range sd.spec.routesBase[:sd.spec.depots] {
			if roll < b {
				c.depot = d
				break
			}
			roll -= b
		}
		c.name = sd.customerName(i, c.segment, used)
		c.contact = sd.rng.pick(firstNames) + " " + sd.rng.pick(lastNames)
		c.phone = fmt.Sprintf("+47 4%07d", sd.rng.IntN(10000000))
		email := fmt.Sprintf("post%d@example.test", i+1)
		class := "standard"
		if sd.rng.chance(12) {
			class = "priority"
		}
		orgNo, invoice, note, contactCol, phoneCol := orgNumber(&org), fmt.Sprintf("INV-%05d", i+1), "", c.contact, c.phone
		switch i {
		case 0:
			c.name = strings.Repeat("Nordisk Lang Navn Handel ", 5)[:119] + "A"
			used[c.name] = true
		case 1:
			c.name, c.segment = "Åse's Blomster & Hagesenter", "retail"
			used[c.name] = true
		case 2:
			orgNo, invoice, contactCol, phoneCol, email, class = "", "", "", "", "", "standard"
		}
		c.id = sd.exec(`INSERT INTO customers(number,name,org_no,segment,contact,phone,email,service_class,invoice_ref,note,active,created_at,updated_at)
			VALUES(?,?,?,?,?,?,?,?,?,?,1,?,?)`, fmt.Sprintf("C-%05d", i+1), c.name, orgNo, c.segment, contactCol, phoneCol, email, class, invoice, note, sd.created, sd.created)
		sd.customers = append(sd.customers, c)
		d := sd.depots[c.depot]
		urban := d.urbanAreas()
		sites := 1 + sd.rng.IntN(sd.spec.sitesMax)
		for j := 0; j < sites; j++ {
			area := d.areas[0]
			if reg := d.regional(); reg != nil && ((i < 12 && j == 1) || sd.rng.chance(7)) {
				area = reg
			} else {
				area = urban[(i+j)%len(urban)]
			}
			label := "Main site"
			if j > 0 {
				label = fmt.Sprintf("Site %d", j+1)
			}
			c.addrs = append(c.addrs, sd.newAddress(c, "site", areaIndex(d, area), label))
		}
		if c.segment == "webshop" {
			for j := 0; j < sd.spec.recipientsPerWebshop; j++ {
				var area *sArea
				for tries := 0; tries < 6; tries++ {
					area = d.areas[sd.rng.IntN(len(d.areas))]
					if area.residential {
						break
					}
				}
				c.recips = append(c.recips, sd.newAddress(c, "recipient", areaIndex(d, area), "Home"))
			}
		}
	}
	sd.buildDecks()
}

func areaIndex(d *sDepot, a *sArea) int {
	for i, x := range d.areas {
		if x == a {
			return i
		}
	}
	return 0
}

// buildDecks makes the weighted address lists: one per depot and one per depot area. Webshops
// deliver to their recipient addresses, every other segment to its own sites.
func (sd *seeder) buildDecks() {
	sd.deck = map[[2]int]*deck{}
	sd.depotDeck = make([]*deck, len(sd.depots))
	for i := range sd.depotDeck {
		sd.depotDeck[i] = &deck{}
	}
	for _, c := range sd.customers {
		list := c.addrs
		if c.segment == "webshop" {
			list = c.recips
		}
		for _, a := range list {
			w := c.weight / float64(len(list))
			sd.depotDeck[a.depot].add(a, w)
			key := [2]int{a.depot, a.area}
			if sd.deck[key] == nil {
				sd.deck[key] = &deck{}
			}
			sd.deck[key].add(a, w)
		}
	}
}
