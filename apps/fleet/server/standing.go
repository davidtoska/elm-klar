package main

import (
	"database/sql"
	"fmt"
	"strings"
)

// Standing orders (D3, plan 5.7): a delivery to one of the customer's sites that repeats. The
// client sends the rule text and the dates of the next 26 weeks (Klar.Recurrence has no Go twin);
// the server makes the order of each date once, two weeks ahead: when the standing order is saved,
// from the button, and every day by the day roll.

const (
	standingAhead    = 14  // orders are made this many days ahead
	standingMaxDates = 200 // 26 weeks of dates, every day of the week
	standingHorizon  = 190
)

type standingRow struct {
	ID            int64    `json:"id"`
	CustomerID    int64    `json:"customerId"`
	AddressID     int64    `json:"addressId"`
	Street        string   `json:"street"`
	City          string   `json:"city"`
	DepotID       int64    `json:"depotId"`
	Rrule         string   `json:"rrule"`
	StartOn       string   `json:"startOn"`
	WindowFromMin int      `json:"windowFromMin"`
	WindowToMin   int      `json:"windowToMin"`
	WeightG       int      `json:"weightG"`
	VolumeL       int      `json:"volumeL"`
	Parcels       int      `json:"parcels"`
	Cooled        bool     `json:"cooled"`
	PriceMinor    int      `json:"priceMinor"`
	Active        bool     `json:"active"`
	Version       int      `json:"version"`
	Dates         []string `json:"dates"`  // from today on
	Orders        int      `json:"orders"` // made so far
	Due           int      `json:"due"`    // dates of the next 14 days that have no order
}

type standingIn struct {
	Version       int      `json:"version"`
	CustomerID    int64    `json:"customerId"`
	AddressID     *int64   `json:"addressId"`
	Rrule         string   `json:"rrule"`
	StartOn       string   `json:"startOn"`
	Dates         []string `json:"dates"`
	WindowFromMin int      `json:"windowFromMin"`
	WindowToMin   int      `json:"windowToMin"`
	WeightG       int      `json:"weightG"`
	VolumeL       int      `json:"volumeL"`
	Parcels       int      `json:"parcels"`
	Cooled        bool     `json:"cooled"`
	PriceMinor    int      `json:"priceMinor"`
	Active        *bool    `json:"active"`
}

func (c *Ctx) standingRows(where string, args ...any) ([]standingRow, error) {
	rows, err := c.db.Query(`SELECT s.id,s.customer_id,s.address_id,a.street,a.city,a.depot_id,s.rrule,s.start_on,s.window_from_min,s.window_to_min,
		s.weight_g,s.volume_l,s.parcels,s.cooled,s.price_minor,s.active,s.version,(SELECT COUNT(*) FROM standing_order_dates d WHERE d.standing_id=s.id AND d.order_id IS NOT NULL)
		FROM standing_orders s JOIN addresses a ON a.id=s.address_id WHERE `+where+` ORDER BY s.active DESC,s.id`, args...)
	if err != nil {
		return nil, err
	}
	out := []standingRow{}
	for rows.Next() {
		var r standingRow
		if err := rows.Scan(&r.ID, &r.CustomerID, &r.AddressID, &r.Street, &r.City, &r.DepotID, &r.Rrule, &r.StartOn, &r.WindowFromMin, &r.WindowToMin,
			&r.WeightG, &r.VolumeL, &r.Parcels, &r.Cooled, &r.PriceMinor, &r.Active, &r.Version, &r.Orders); err != nil {
			rows.Close()
			return nil, err
		}
		out = append(out, r)
	}
	rows.Close()
	today := c.s.today()
	for i := range out {
		r := &out[i]
		r.Dates = []string{}
		dates, err := c.db.Query("SELECT due_on,order_id IS NOT NULL FROM standing_order_dates WHERE standing_id=? AND due_on>=? ORDER BY due_on", r.ID, today)
		if err != nil {
			return nil, err
		}
		for dates.Next() {
			var day string
			var made bool
			if err := dates.Scan(&day, &made); err != nil {
				dates.Close()
				return nil, err
			}
			r.Dates = append(r.Dates, day)
			if !made && r.Active && day <= addDays(today, standingAhead) {
				r.Due++
			}
		}
		dates.Close()
	}
	return out, nil
}

func (c *Ctx) standingOf(id int64) (standingRow, error) {
	rows, err := c.standingRows("s.id=?", id)
	if err != nil {
		return standingRow{}, err
	}
	if len(rows) == 0 {
		return standingRow{}, notFound()
	}
	return rows[0], nil
}

// standingList is GET /api/standing-orders?customer=. A driver has no use for them and gets none.
func (s *Server) standingList(c *Ctx) (any, error) {
	customer, ok := positive(c.r.URL.Query().Get("customer"))
	if !ok {
		return nil, fieldProblem("customer", "Use a customer id.", "Bruk en kunde-id.")
	}
	if c.u.Role == "driver" {
		return []standingRow{}, nil
	}
	return c.standingRows("s.customer_id=?", customer)
}

func positive(text string) (int64, bool) {
	var n int64
	_, err := fmt.Sscanf(text, "%d", &n)
	return n, err == nil && n > 0
}

// orderOf is the order a standing order makes on a day, for the checks of the order form.
func (c *Ctx) orderOf(in standingIn, day string) (orderIn, error) {
	o := orderIn{CustomerID: in.CustomerID, AddressID: in.AddressID, Language: "nb", Service: "delivery", DueOn: day, WindowFromMin: in.WindowFromMin, WindowToMin: in.WindowToMin,
		Priority: "normal", WeightG: in.WeightG, VolumeL: in.VolumeL, Parcels: in.Parcels, Cooled: in.Cooled, PriceMinor: in.PriceMinor}
	err := c.db.QueryRow("SELECT CASE contact WHEN '' THEN name ELSE contact END,phone FROM customers WHERE id=?", in.CustomerID).Scan(&o.RecipientName, &o.RecipientPhone)
	if err == sql.ErrNoRows {
		err = nil
	}
	return o, err
}

// checkStanding holds the rules of the form: those of the order form, and the rule with its dates.
func (c *Ctx) checkStanding(in *standingIn) error {
	in.Rrule = strings.TrimSpace(in.Rrule)
	today := c.s.today()
	o, err := c.orderOf(*in, today)
	if err != nil {
		return err
	}
	_, p, err := c.checkOrder(o, nil, 0)
	if err != nil {
		return err
	}
	if in.AddressID != nil {
		var kind string
		if err := c.db.QueryRow("SELECT kind FROM addresses WHERE id=?", *in.AddressID).Scan(&kind); err == nil && kind != "site" {
			p.add("addressId", "Choose one of the customer's sites.", "Velg et av kundens steder.")
		}
	}
	if in.Rrule == "" {
		p.add("rrule", "Choose how the order repeats.", "Velg hvordan ordren gjentas.")
	}
	tooLong(&p, "rrule", in.Rrule, 200)
	if !isDate(in.StartOn) {
		p.add("startOn", "Enter the first day.", "Skriv inn første dag.")
	}
	if n := len(in.Dates); n < 1 || n > standingMaxDates {
		p.add("dates", "The rule gives no dates in the next 26 weeks.", "Regelen gir ingen datoer de neste 26 ukene.")
	}
	for i, d := range in.Dates {
		if !isDate(d) || d < today || d < in.StartOn || d > addDays(today, standingHorizon) || (i > 0 && d <= in.Dates[i-1]) {
			p.add("dates", "The dates must be in order, from today and within 26 weeks.", "Datoene må stå i rekkefølge, fra i dag og innenfor 26 uker.")
			break
		}
	}
	if len(p) > 0 {
		return validation(p...)
	}
	return nil
}

// standingCreate is POST /api/standing-orders.
func (s *Server) standingCreate(c *Ctx) (any, error) {
	var in standingIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if err := c.checkStanding(&in); err != nil {
		return nil, err
	}
	now := stamp(c.now())
	res, err := c.db.Exec(`INSERT INTO standing_orders(customer_id,address_id,rrule,start_on,window_from_min,window_to_min,weight_g,volume_l,parcels,cooled,price_minor,active,created_at,updated_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,1,?,?)`, in.CustomerID, *in.AddressID, in.Rrule, in.StartOn, in.WindowFromMin, in.WindowToMin, in.WeightG, in.VolumeL, in.Parcels, b2n(in.Cooled), in.PriceMinor, now, now)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	c.audit("standing.create", "standingOrder", id, "Created standing order for "+c.customerName(in.CustomerID), nil)
	c.Status = 201
	return c.standingAnswer(id, in.Dates)
}

func (c *Ctx) customerName(id int64) string {
	var name string
	_ = c.db.QueryRow("SELECT name FROM customers WHERE id=?", id).Scan(&name)
	return name
}

// standingUpdate is PUT /api/standing-orders/{id}. Orders that are made keep what they have; the
// dates without an order are replaced by the new ones.
func (s *Server) standingUpdate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in standingIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.standingOf(id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(cur.DepotID); err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if in.Version != cur.Version {
		return nil, conflictWith("Someone else changed this standing order. Load the latest and try again.", "Noen andre har endret den faste ordren. Last inn siste versjon og prøv igjen.", cur)
	}
	in.CustomerID = cur.CustomerID
	if in.AddressID == nil {
		in.AddressID = &cur.AddressID
	}
	active := in.Active == nil || *in.Active
	if !active && !cur.Active {
		return c.asItIs(map[string]any{"standing": cur, "made": []string{}}, nil)
	}
	if active { // stopping one never fails on a rule that has changed since
		if err := c.checkStanding(&in); err != nil {
			return nil, err
		}
		if _, err := c.db.Exec(`UPDATE standing_orders SET address_id=?,rrule=?,start_on=?,window_from_min=?,window_to_min=?,weight_g=?,volume_l=?,parcels=?,cooled=?,price_minor=? WHERE id=?`,
			*in.AddressID, in.Rrule, in.StartOn, in.WindowFromMin, in.WindowToMin, in.WeightG, in.VolumeL, in.Parcels, b2n(in.Cooled), in.PriceMinor, id); err != nil {
			return nil, err
		}
	} else {
		in.Dates = nil
	}
	if _, err := c.db.Exec("UPDATE standing_orders SET active=?,version=version+1,updated_at=? WHERE id=?", b2n(active), stamp(c.now()), id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec("DELETE FROM standing_order_dates WHERE standing_id=? AND order_id IS NULL", id); err != nil {
		return nil, err
	}
	verb := "Changed standing order for "
	if !active {
		verb = "Stopped standing order for "
	}
	c.audit("standing.update", "standingOrder", id, verb+c.customerName(cur.CustomerID), nil)
	return c.standingAnswer(id, in.Dates)
}

// standingAnswer stores the dates, makes the orders that are due and answers the row.
func (c *Ctx) standingAnswer(id int64, dates []string) (any, error) {
	for _, d := range dates {
		if _, err := c.db.Exec("INSERT OR IGNORE INTO standing_order_dates(standing_id,due_on) VALUES(?,?)", id, d); err != nil {
			return nil, err
		}
	}
	made, err := c.makeStanding(id)
	if err != nil {
		return nil, err
	}
	row, err := c.standingOf(id)
	return map[string]any{"standing": row, "made": made}, err
}

// standingGenerate is POST /api/standing-orders/{id}/generate: the orders of the next 14 days
// that are not made yet. It can be pressed any number of times.
func (s *Server) standingGenerate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	cur, err := c.standingOf(id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(cur.DepotID); err != nil {
		return nil, err
	}
	if !cur.Active {
		return nil, wrongState("The standing order is stopped.", "Den faste ordren er stoppet.")
	}
	c.NoAudit() // each order made writes its own row; when every date has one, nothing changed
	return c.standingAnswer(id, nil)
}

// makeStanding creates one order for each stored date of the next 14 days that has none. The date
// row carries the order's id, so a date never gets two. A date whose order the rules refuse (the
// customer or the address is no longer active) stays without one.
func (c *Ctx) makeStanding(id int64) ([]string, error) {
	made := []string{}
	s, err := c.standingOf(id)
	if err != nil || !s.Active {
		return made, err
	}
	in := standingIn{CustomerID: s.CustomerID, AddressID: &s.AddressID, WindowFromMin: s.WindowFromMin, WindowToMin: s.WindowToMin, WeightG: s.WeightG, VolumeL: s.VolumeL,
		Parcels: s.Parcels, Cooled: s.Cooled, PriceMinor: s.PriceMinor}
	until := addDays(c.s.today(), standingAhead)
	for _, day := range s.Dates {
		if day > until {
			break
		}
		var order sql.NullInt64
		if err := c.db.QueryRow("SELECT order_id FROM standing_order_dates WHERE standing_id=? AND due_on=?", id, day).Scan(&order); err != nil {
			return made, err
		}
		if order.Valid {
			continue
		}
		o, err := c.orderOf(in, day)
		if err != nil {
			return made, err
		}
		res, p, err := c.checkOrder(o, nil, 0)
		if err != nil {
			return made, err
		}
		if len(p) > 0 {
			continue
		}
		number, err := nextOrderNumber(c.db)
		if err != nil {
			return made, err
		}
		orderID, err := c.insertOrder(number, o, res, 0)
		if err != nil {
			return made, err
		}
		if _, err := c.db.Exec("UPDATE orders SET standing_id=? WHERE id=?", id, orderID); err != nil {
			return made, err
		}
		if _, err := c.db.Exec("UPDATE standing_order_dates SET order_id=? WHERE standing_id=? AND due_on=?", orderID, id, day); err != nil {
			return made, err
		}
		c.audit("order.create", "order", orderID, "Created order "+number+" from a standing order", nil)
		made = append(made, number)
	}
	_, err = c.db.Exec("UPDATE standing_orders SET generated_to_on=? WHERE id=?", until, id)
	return made, err
}

// rollStanding makes the orders of every active standing order for the day roll.
func (m *simulator) rollStanding(day string) error {
	ids, err := idsOf(m.s.store.db, `SELECT s.id FROM standing_orders s WHERE s.active=1 AND EXISTS(SELECT 1 FROM standing_order_dates d
		WHERE d.standing_id=s.id AND d.order_id IS NULL AND d.due_on>=? AND d.due_on<=?) ORDER BY s.id`, day, addDays(day, standingAhead))
	if err != nil {
		return err
	}
	for _, id := range ids {
		if _, _, err := m.call("POST", fmt.Sprintf("/api/standing-orders/%d/generate", id), map[string]any{}); err != nil {
			return err
		}
	}
	return nil
}

// seedStanding gives six customers a standing order, half of them on working days, one with dates
// for only three more weeks. It writes the two standing tables and no order: the day roll or the
// button makes those.
func (sd *seeder) seedStanding() {
	sites, err := idsOf(sd.tx, `SELECT MIN(a.id) FROM addresses a JOIN customers c ON c.id=a.customer_id WHERE a.kind='site' AND a.active=1 AND c.active=1 GROUP BY a.customer_id ORDER BY a.customer_id LIMIT 6`)
	if err != nil {
		panic(err)
	}
	for i, site := range sites {
		rule, days, weeks := "FREQ=WEEKLY;BYDAY=MO,TH", "14", 26
		if i%2 == 1 {
			rule, days = "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR", "12345"
		}
		if i == 2 {
			weeks = 3
		}
		sd.exec(`INSERT INTO standing_orders(id,customer_id,address_id,rrule,start_on,window_from_min,window_to_min,weight_g,volume_l,parcels,cooled,price_minor,active,created_at,updated_at)
			SELECT ?,customer_id,id,?,?,?,?,?,?,?,0,?,1,?,? FROM addresses WHERE id=?`, i+1, rule, addDays(sd.today, 1), 480, 720, 8000+i*3000, 40+i*20, 2+i, 14900+i*2500, sd.created, sd.created, site)
		for n := 1; n <= weeks*7; n++ {
			day := addDays(sd.today, n)
			if strings.Contains(days, fmt.Sprint(int(mustDate(day).Weekday()))) {
				sd.exec("INSERT INTO standing_order_dates(standing_id,due_on) VALUES(?,?)", i+1, day)
			}
		}
	}
}
