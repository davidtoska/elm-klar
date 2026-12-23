package main

import "fmt"

// sOrder is an order as the seed builds it, before and after it is written.
type sOrder struct {
	id                int64
	number            string
	cust              *sCustomer
	addr              *sAddr
	service, status   string
	due               string
	wfrom, wto        int
	priority          string
	weight, volume    int
	parcels           int
	cooled, tail, pod bool
	code              string
	cod, price        int
	recipient, phone  string
	lang, ref, instr  string
	attempts          int
	routeID           int64
	deliveredAt       string
	failedOn          string // the day of the last failed attempt
}

// genOrder draws an order for an address by the segment of its customer (plan section 3).
func (sd *seeder) genOrder(a *sAddr, due string) *sOrder {
	r := sd.rng
	c := a.cust
	o := &sOrder{cust: c, addr: a, service: "delivery", due: due, priority: "normal", attempts: 1, lang: "nb", parcels: 1}
	if r.chance(4) {
		o.service = "pickup"
	}
	switch c.segment {
	case "pharmacy":
		o.weight, o.volume, o.parcels = r.between(2000, 25000), r.between(10, 60), r.between(1, 3)
		o.cooled, o.pod = r.chance(25), true
	case "building":
		o.weight, o.volume, o.parcels = r.between(200000, 900000), r.between(800, 3000), r.between(1, 4)
		o.tail, o.pod = o.weight > 300000, true
	case "grocery":
		o.weight, o.volume, o.parcels = r.between(40000, 300000), r.between(300, 1500), r.between(4, 20)
		o.cooled = r.chance(65)
	case "webshop":
		o.weight, o.volume, o.parcels = r.between(500, 15000), r.between(5, 80), r.between(1, 2)
		if r.chance(18) {
			o.cod = r.between(29000, 189000)
		}
	case "public":
		o.weight, o.volume, o.parcels = r.between(5000, 80000), r.between(20, 400), r.between(1, 6)
		o.pod = true
	default:
		o.weight, o.volume, o.parcels = r.between(5000, 120000), r.between(40, 600), r.between(1, 8)
	}
	if o.pod || o.cod > 0 {
		o.code = fmt.Sprintf("%04d", r.IntN(10000))
	}
	switch roll := r.IntN(100); {
	case roll < 3:
		o.priority = "critical"
	case roll < 12:
		o.priority = "express"
	}
	o.price = 4900 + o.weight/1000*35 + o.parcels*300
	if c.segment == "webshop" {
		o.recipient = r.pick(firstNames) + " " + r.pick(lastNames)
		o.phone = fmt.Sprintf("+47 9%07d", r.IntN(10000000))
		if r.chance(15) {
			o.lang = "en"
		}
	} else {
		o.recipient, o.phone = c.contact, c.phone
	}
	o.ref = fmt.Sprintf("REF-%06d", r.IntN(1000000))
	if r.chance(20) {
		o.instr = r.pick([]string{"Ring the bell twice", "Leave with reception", "Ring før levering", "Fragile: keep upright"})
	}
	o.wfrom = 30 * r.between(14, 26)
	o.wto = o.wfrom + 60*r.between(2, 4)
	return o
}

// save writes the order; status, route and the times are final when it is called.
func (sd *seeder) save(o *sOrder) {
	if sd.insOrder == nil {
		sd.insOrder = sd.prepare(`INSERT INTO orders(number,customer_id,customer_name,address_id,city,postal_code,recipient_name,recipient_phone,language,
			depot_id,service,status,due_on,window_from_min,window_to_min,priority,weight_g,volume_l,parcels,cooled,needs_tail_lift,pod_required,
			delivery_code,cod_minor,price_minor,reference,instructions,attempts,route_id,delivered_at,created_by,created_at,updated_at)
			VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,3,?,?)`)
	}
	sd.orderNo++
	o.number = fmt.Sprintf("NF-%d", 100000+sd.orderNo)
	var code, route, delivered any
	if o.code != "" {
		code = o.code
	}
	if o.routeID != 0 {
		route = o.routeID
	}
	if o.deliveredAt != "" {
		delivered = o.deliveredAt
	}
	// Placed one or two days before it is due, but never later than yesterday: the audit log and
	// the history of an order due next week must not lie in the future.
	placed := addDays(o.due, -1-sd.orderNo%2)
	if placed >= sd.today {
		placed = addDays(sd.today, -1-sd.orderNo%5)
	}
	created := stamp(localInstant(placed, 540))
	res, err := sd.insOrder.Exec(o.number, o.cust.id, o.cust.name, o.addr.id, o.addr.city, o.addr.postal, o.recipient, o.phone, o.lang,
		sd.depots[o.addr.depot].id, o.service, o.status, o.due, o.wfrom, o.wto, o.priority, o.weight, o.volume, o.parcels, b2i(o.cooled), b2i(o.tail),
		b2i(o.pod), code, o.cod, o.price, o.ref, o.instr, o.attempts, route, delivered, created, created)
	if err != nil {
		panic(err)
	}
	o.id, _ = res.LastInsertId()
}

// seedLoose writes the orders that wait for a route (tomorrow and the week after) and a few
// cancelled orders in the past. Days after tomorrow have unplanned orders only.
func (sd *seeder) seedLoose() {
	total := 0
	for _, b := range sd.spec.routesBase[:sd.spec.depots] {
		total += b
	}
	tomorrow := addDays(sd.today, 1)
	add := func(depot int, due, status string) {
		a := sd.depotDeck[depot].draw(sd.rng)
		if a == nil {
			return
		}
		o := sd.genOrder(a, due)
		o.status = status
		if status == "new" && sd.rng.chance(2) {
			o.status = "on_hold"
		}
		sd.save(o)
	}
	for i := 0; i < sd.spec.tomorrowNew; i++ {
		add(0, tomorrow, "new")
	}
	for i := 0; i < 6; i++ {
		add(0, sd.today, "new")
	}
	for i := 0; i < sd.spec.looseNew; i++ {
		roll, depot := sd.rng.IntN(total), 0
		for d, b := range sd.spec.routesBase[:sd.spec.depots] {
			if roll < b {
				depot = d
				break
			}
			roll -= b
		}
		add(depot, addDays(sd.today, 1+sd.rng.IntN(sd.spec.aheadDays)), "new")
	}
	for i := 0; i < sd.spec.cancelled; i++ {
		add(sd.rng.IntN(sd.spec.depots), addDays(sd.today, -1-sd.rng.IntN(sd.spec.backDays)), "cancelled")
	}
}
