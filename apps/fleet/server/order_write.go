package main

import (
	"crypto/rand"
	"database/sql"
	"fmt"
	"math/big"
	"regexp"
	"strings"
)

// Creating and editing an order (plan screen 4 and section 3). One function, validateOrder,
// holds every rule; the import (imports.go) calls its checks for each row.

type newAddressIn struct {
	Street     string `json:"street"`
	PostalCode string `json:"postalCode"`
	Label      string `json:"label"`
}

type orderIn struct {
	Version        int           `json:"version"`
	CustomerID     int64         `json:"customerId"`
	AddressID      *int64        `json:"addressId"`
	NewAddress     *newAddressIn `json:"newAddress"`
	DepotID        *int64        `json:"depotId"`
	RecipientName  string        `json:"recipientName"`
	RecipientPhone string        `json:"recipientPhone"`
	Language       string        `json:"language"`
	Service        string        `json:"service"`
	DueOn          string        `json:"dueOn"`
	WindowFromMin  int           `json:"windowFromMin"`
	WindowToMin    int           `json:"windowToMin"`
	Priority       string        `json:"priority"`
	WeightG        int           `json:"weightG"`
	VolumeL        int           `json:"volumeL"`
	Parcels        int           `json:"parcels"`
	Cooled         bool          `json:"cooled"`
	NeedsTailLift  bool          `json:"needsTailLift"`
	PodRequired    bool          `json:"podRequired"`
	CodeRequired   bool          `json:"codeRequired"`
	CodMinor       int           `json:"codMinor"`
	PriceMinor     int           `json:"priceMinor"`
	Reference      string        `json:"reference"`
	Instructions   string        `json:"instructions"`
}

// resolvedOrder is what the checks found out: the customer's name and the address the order
// goes to, with the depot that serves it.
type resolvedOrder struct {
	customerName string
	addressID    int64
	newAddress   bool
	depotID      int64
	city         string
	postalCode   string
}

var postalCodePattern = regexp.MustCompile(`^\d{4}$`)

type problems []fieldError

func (p *problems) add(field, en, nb string) { *p = append(*p, fieldError{field, en, nb}) }

// merge takes the field problems of a nested check.
func (p *problems) merge(err error) error {
	if e, ok := err.(*apiErr); ok && e.Status == 422 {
		for f, m := range e.Fields {
			p.add(f, m, e.FieldsNB[f])
		}
		return nil
	}
	return err
}

// validateOrder checks the input against the rules of screen 4 and, for an edit, the editing
// rules of the order's state. cur is nil for a new order. It writes nothing except a new
// recipient address, and only when every other check passed.
func (c *Ctx) validateOrder(in orderIn, cur *order, curAddress int64) (resolvedOrder, error) {
	res, p, err := c.checkOrder(in, cur, curAddress)
	if err != nil {
		return res, err
	}
	if len(p) > 0 {
		return res, validation(p...)
	}
	if res.newAddress {
		if err := c.storeNewAddress(in, &res); err != nil {
			return res, err
		}
	}
	return res, nil
}

// checkOrder is validateOrder without a write: the resolved order and every field problem.
func (c *Ctx) checkOrder(in orderIn, cur *order, curAddress int64) (resolvedOrder, problems, error) {
	var res resolvedOrder
	var p problems
	var active bool
	err := c.db.QueryRow("SELECT name,active FROM customers WHERE id=?", in.CustomerID).Scan(&res.customerName, &active)
	customerOK := err == nil && active
	if err != nil && err != sql.ErrNoRows {
		return res, nil, err
	}
	if !customerOK {
		p.add("customerId", "Choose a customer.", "Velg en kunde.")
	}
	if !contains(orderServices, in.Service) {
		p.add("service", "Choose delivery or pickup.", "Velg levering eller henting.")
	}
	if !contains(orderPriorities, in.Priority) {
		p.add("priority", "Choose a priority.", "Velg en prioritet.")
	}
	if in.Language != "nb" && in.Language != "en" {
		p.add("language", "Choose nb or en.", "Velg nb eller en.")
	}
	for _, f := range []struct {
		field, value string
		max          int
	}{{"recipientName", in.RecipientName, 80}, {"recipientPhone", in.RecipientPhone, 30}, {"reference", in.Reference, 60}, {"instructions", in.Instructions, 500}} {
		if len([]rune(f.value)) > f.max {
			p.add(f.field, fmt.Sprintf("Use at most %d characters.", f.max), fmt.Sprintf("Bruk høyst %d tegn.", f.max))
		}
	}
	if in.WeightG < 1 {
		p.add("weightG", "The weight must be above zero.", "Vekten må være over null.")
	}
	if in.VolumeL < 0 {
		p.add("volumeL", "The volume cannot be negative.", "Volumet kan ikke være negativt.")
	}
	if in.Parcels < 1 || in.Parcels > 999 {
		p.add("parcels", "Use 1 to 999 parcels.", "Bruk 1 til 999 kolli.")
	}
	if in.PriceMinor < 0 {
		p.add("priceMinor", "The price cannot be negative.", "Prisen kan ikke være negativ.")
	}
	if in.CodMinor < 0 {
		p.add("codMinor", "Cash on delivery cannot be negative.", "Oppkrav kan ikke være negativt.")
	}
	if !isDate(in.DueOn) {
		p.add("dueOn", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	} else if (cur == nil || in.DueOn != cur.DueOn) && in.DueOn < c.s.today() {
		p.add("dueOn", "The due date is in the past. Choose today or a later date.", "Leveringsdatoen er passert. Velg i dag eller en senere dato.")
	}
	if customerOK {
		if err := c.resolveAddress(in, &res, &p); err != nil {
			return res, nil, err
		}
	}
	if res.depotID != 0 {
		if err := c.requireDepot(res.depotID); err != nil {
			return res, nil, err
		}
		if err := c.depotRules(in, res.depotID, &p); err != nil {
			return res, nil, err
		}
	}
	if cur != nil && cur.Status == "planned" && cur.RouteCode != nil {
		first := "Take the order off route " + *cur.RouteCode + " first."
		firstNB := "Ta ordren av rute " + *cur.RouteCode + " først."
		if in.DueOn != cur.DueOn {
			p.add("dueOn", first, firstNB)
		}
		if customerOK && in.CustomerID != cur.CustomerID {
			p.add("customerId", first, firstNB)
		}
		if res.depotID != 0 && (in.NewAddress != nil || res.addressID != curAddress || res.depotID != cur.DepotID) {
			p.add("addressId", first, firstNB)
		}
	}
	return res, p, nil
}

// storeNewAddress places the recipient address that checkOrder accepted and stores it.
func (c *Ctx) storeNewAddress(in orderIn, res *resolvedOrder) error {
	now := stamp(c.now())
	area, x, y, err := placeAddress(c.db, res.depotID, in.NewAddress.PostalCode, in.NewAddress.Street)
	if err != nil {
		return err
	}
	r, err := c.db.Exec(`INSERT INTO addresses(customer_id,kind,label,street,postal_code,city,depot_id,area_id,x_m,y_m,created_at,updated_at)
			VALUES(?,'recipient',?,?,?,?,?,?,?,?,?,?)`, in.CustomerID, strings.TrimSpace(in.NewAddress.Label), strings.TrimSpace(in.NewAddress.Street),
		in.NewAddress.PostalCode, res.city, res.depotID, area, x, y, now, now)
	if err != nil {
		return err
	}
	res.addressID, _ = r.LastInsertId()
	res.postalCode = in.NewAddress.PostalCode
	return nil
}

// resolveAddress finds the address the order goes to: a site or earlier address of the customer,
// or a new recipient address that placeAddress puts in one of the depot's areas.
func (c *Ctx) resolveAddress(in orderIn, res *resolvedOrder, p *problems) error {
	if in.NewAddress != nil {
		na := in.NewAddress
		res.newAddress = true
		if strings.TrimSpace(na.Street) == "" || len(na.Street) > 120 {
			p.add("street", "Enter the street and number.", "Skriv gate og nummer.")
		}
		if !postalCodePattern.MatchString(na.PostalCode) {
			p.add("postalCode", "A postal code has four digits.", "Et postnummer har fire sifre.")
		}
		depot := int64(0)
		if in.DepotID != nil {
			depot = *in.DepotID
		} else {
			err := c.db.QueryRow("SELECT depot_id FROM addresses WHERE customer_id=? ORDER BY (kind='site') DESC, id LIMIT 1", in.CustomerID).Scan(&depot)
			if err != nil && err != sql.ErrNoRows {
				return err
			}
		}
		if err := c.db.QueryRow("SELECT id,city FROM depots WHERE id=?", depot).Scan(&res.depotID, &res.city); err != nil {
			if err != sql.ErrNoRows {
				return err
			}
			p.add("depotId", "Choose a depot.", "Velg et depot.")
			return nil
		}
		if err := c.requireDepot(res.depotID); err != nil {
			return err
		}
		if postalCodePattern.MatchString(na.PostalCode) {
			if _, _, _, err := placeAddress(c.db, res.depotID, na.PostalCode, na.Street); err != nil {
				return p.merge(err)
			}
		}
		return nil
	}
	if in.AddressID == nil {
		p.add("addressId", "Choose an address.", "Velg en adresse.")
		return nil
	}
	var owner int64
	err := c.db.QueryRow("SELECT customer_id,depot_id,city,postal_code FROM addresses WHERE id=? AND active=1", *in.AddressID).Scan(&owner, &res.depotID, &res.city, &res.postalCode)
	if err == sql.ErrNoRows || (err == nil && owner != in.CustomerID) {
		res.depotID = 0
		p.add("addressId", "Choose an address of this customer.", "Velg en adresse som hører til kunden.")
		return nil
	}
	res.addressID = *in.AddressID
	return err
}

// depotRules are the checks that need the depot: the window inside its hours and a weight
// that some vehicle of the depot can carry.
func (c *Ctx) depotRules(in orderIn, depot int64, p *problems) error {
	var opens, closes, largest int
	if err := c.db.QueryRow("SELECT opens_min,closes_min FROM depots WHERE id=?", depot).Scan(&opens, &closes); err != nil {
		return err
	}
	if err := c.db.QueryRow("SELECT COALESCE(MAX(capacity_g),0) FROM vehicles WHERE depot_id=? AND status='in_service'", depot).Scan(&largest); err != nil {
		return err
	}
	switch {
	case in.WindowToMin-in.WindowFromMin < 30:
		p.add("windowToMin", "The window must be at least 30 minutes.", "Vinduet må være minst 30 minutter.")
	case in.WindowFromMin < opens || in.WindowToMin > closes:
		p.add("windowFromMin", fmt.Sprintf("The window must be inside the depot's hours, %s-%s.", clock(opens), clock(closes)),
			fmt.Sprintf("Vinduet må ligge innenfor depotets åpningstid, %s-%s.", clock(opens), clock(closes)))
	}
	if largest > 0 && in.WeightG > largest {
		p.add("weightG", fmt.Sprintf("No vehicle of this depot carries more than %d kg.", largest/1000),
			fmt.Sprintf("Ingen bil i dette depotet tar mer enn %d kg.", largest/1000))
	}
	return nil
}

// nextOrderNumber is NF- followed by the highest number in use plus one.
func nextOrderNumber(db querier) (string, error) {
	var n int
	if err := db.QueryRow("SELECT COALESCE(MAX(CAST(SUBSTR(number,4) AS INTEGER)),100000)+1 FROM orders").Scan(&n); err != nil {
		return "", err
	}
	return fmt.Sprintf("NF-%d", n), nil
}

// drawCode is a four-digit delivery code (plan section 5.5).
func drawCode() (string, error) {
	n, err := rand.Int(rand.Reader, big.NewInt(10000))
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%04d", n.Int64()), nil
}

func b2n(b bool) int {
	if b {
		return 1
	}
	return 0
}

// insertOrder stores a checked order with its first event; importID is 0 when a person typed it.
func (c *Ctx) insertOrder(number string, in orderIn, res resolvedOrder, importID int64) (int64, error) {
	var code any
	if in.CodeRequired {
		d, err := drawCode()
		if err != nil {
			return 0, err
		}
		code = d
	}
	now := stamp(c.now())
	r, err := c.db.Exec(`INSERT INTO orders(number,customer_id,customer_name,address_id,city,postal_code,recipient_name,recipient_phone,language,depot_id,service,status,
		due_on,window_from_min,window_to_min,priority,weight_g,volume_l,parcels,cooled,needs_tail_lift,pod_required,delivery_code,cod_minor,price_minor,reference,
		instructions,attempts,import_id,created_by,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,'new',?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,1,?,?,?,?)`,
		number, in.CustomerID, res.customerName, res.addressID, res.city, res.postalCode, strings.TrimSpace(in.RecipientName), strings.TrimSpace(in.RecipientPhone),
		in.Language, res.depotID, in.Service, in.DueOn, in.WindowFromMin, in.WindowToMin, in.Priority, in.WeightG, in.VolumeL, in.Parcels,
		b2n(in.Cooled), b2n(in.NeedsTailLift), b2n(in.PodRequired), code, in.CodMinor, in.PriceMinor, strings.TrimSpace(in.Reference),
		strings.TrimSpace(in.Instructions), nullable(importID), c.u.ID, now, now)
	if err != nil {
		return 0, err
	}
	id, _ := r.LastInsertId()
	if err := c.orderEvent(id, 0, "created", "Created by "+c.u.Name); err != nil {
		return 0, err
	}
	return id, nil
}

// orderCreate is POST /api/orders.
func (s *Server) orderCreate(c *Ctx) (any, error) {
	var in orderIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	res, err := c.validateOrder(in, nil, 0)
	if err != nil {
		return nil, err
	}
	number, err := nextOrderNumber(c.db)
	if err != nil {
		return nil, err
	}
	id, err := c.insertOrder(number, in, res, 0)
	if err != nil {
		return nil, err
	}
	c.audit("order.create", "order", id, "Created order "+number, nil)
	c.Status = 201
	return c.orderDetailOf(id)
}

// auditedColumns are the columns an edit reports in the audit row, with the field names of the API.
var auditedColumns = [][2]string{
	{"customer_id", "customerId"}, {"address_id", "addressId"}, {"recipient_name", "recipientName"}, {"recipient_phone", "recipientPhone"},
	{"language", "language"}, {"service", "service"}, {"due_on", "dueOn"}, {"window_from_min", "windowFromMin"}, {"window_to_min", "windowToMin"},
	{"priority", "priority"}, {"weight_g", "weightG"}, {"volume_l", "volumeL"}, {"parcels", "parcels"}, {"cooled", "cooled"},
	{"needs_tail_lift", "needsTailLift"}, {"pod_required", "podRequired"}, {"cod_minor", "codMinor"}, {"price_minor", "priceMinor"},
	{"reference", "reference"}, {"instructions", "instructions"},
}

func (c *Ctx) snapshot(id int64) ([]string, error) {
	cols := make([]string, len(auditedColumns))
	for i, f := range auditedColumns {
		cols[i] = "COALESCE(CAST(" + f[0] + " AS TEXT),'')"
	}
	vals := make([]string, len(cols))
	ptrs := make([]any, len(cols))
	for i := range vals {
		ptrs[i] = &vals[i]
	}
	err := c.db.QueryRow("SELECT "+strings.Join(cols, ",")+" FROM orders WHERE id=?", id).Scan(ptrs...)
	return vals, err
}

// orderUpdate is PUT /api/orders/{id}: every field in new and on_hold, a few in planned (the
// route is recomputed), nothing after that.
func (s *Server) orderUpdate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in orderIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.loadOrder(id)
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
		detail, _ := c.orderDetailOf(id)
		return nil, conflictWith("Someone else changed order "+cur.Number+". Load the latest and try again.",
			"Noen andre har endret ordre "+cur.Number+". Last inn siste versjon og prøv igjen.", detail)
	}
	if !contains([]string{"new", "on_hold", "planned"}, cur.Status) {
		return nil, apiError(409, "orderLocked", fmt.Sprintf("Order %s is %s and can no longer be edited.", cur.Number, cur.Status),
			fmt.Sprintf("Ordre %s er %s og kan ikke lenger endres.", cur.Number, cur.Status))
	}
	var curAddress int64
	if err := c.db.QueryRow("SELECT address_id FROM orders WHERE id=?", id).Scan(&curAddress); err != nil {
		return nil, err
	}
	res, err := c.validateOrder(in, &cur, curAddress)
	if err != nil {
		return nil, err
	}
	before, err := c.snapshot(id)
	if err != nil {
		return nil, err
	}
	// the code: switched on draws one, switched off clears it, unchanged keeps it
	codeSQL, codeArgs := "", []any{}
	switch {
	case in.CodeRequired && !cur.CodeRequired:
		d, err := drawCode()
		if err != nil {
			return nil, err
		}
		codeSQL, codeArgs = ",delivery_code=?", []any{d}
	case !in.CodeRequired && cur.CodeRequired:
		codeSQL = ",delivery_code=NULL"
	}
	args := []any{in.CustomerID, res.customerName, res.addressID, res.city, res.postalCode, strings.TrimSpace(in.RecipientName), strings.TrimSpace(in.RecipientPhone),
		in.Language, res.depotID, in.Service, in.DueOn, in.WindowFromMin, in.WindowToMin, in.Priority, in.WeightG, in.VolumeL, in.Parcels,
		b2n(in.Cooled), b2n(in.NeedsTailLift), b2n(in.PodRequired), in.CodMinor, in.PriceMinor, strings.TrimSpace(in.Reference), strings.TrimSpace(in.Instructions)}
	args = append(append(args, codeArgs...), stamp(c.now()), id)
	if _, err := c.db.Exec(`UPDATE orders SET customer_id=?,customer_name=?,address_id=?,city=?,postal_code=?,recipient_name=?,recipient_phone=?,language=?,depot_id=?,
		service=?,due_on=?,window_from_min=?,window_to_min=?,priority=?,weight_g=?,volume_l=?,parcels=?,cooled=?,needs_tail_lift=?,pod_required=?,cod_minor=?,
		price_minor=?,reference=?,instructions=?`+codeSQL+`,version=version+1,updated_at=? WHERE id=?`, args...); err != nil {
		return nil, err
	}
	if cur.Status == "planned" && cur.RouteID != nil {
		if err := c.recomputeOrderRoute(*cur.RouteID, in); err != nil {
			return nil, err
		}
	}
	after, err := c.snapshot(id)
	if err != nil {
		return nil, err
	}
	var changes []map[string]any
	for i, f := range auditedColumns {
		if before[i] != after[i] {
			changes = append(changes, map[string]any{"field": f[1], "from": before[i], "to": after[i]})
		}
	}
	if in.CodeRequired != cur.CodeRequired {
		changes = append(changes, map[string]any{"field": "codeRequired", "from": cur.CodeRequired, "to": in.CodeRequired})
	}
	if err := c.orderEvent(id, 0, "edited", fmt.Sprintf("Edited by %s (%d fields)", c.u.Name, len(changes))); err != nil {
		return nil, err
	}
	c.audit("order.update", "order", id, "Edited order "+cur.Number, map[string]any{"changes": changes})
	return c.orderDetailOf(id)
}

// recomputeOrderRoute stores the route's schedule again after a planned order changed. On a
// published route a new hard violation refuses the edit on the field that most likely caused it.
func (c *Ctx) recomputeOrderRoute(routeID int64, in orderIn) error {
	r, err := c.loadRoute(routeID)
	if err != nil {
		return err
	}
	if _, err := c.db.Exec("UPDATE routes SET version=version+1 WHERE id=?", routeID); err != nil {
		return err
	}
	p, err := recomputeRoute(c.db, routeID, c.now())
	if err != nil {
		return err
	}
	if r.Status != "draft" && p.Hard > r.HardViol {
		var names []string
		for _, v := range p.Violations {
			if v.Hard && !contains(names, v.Code) {
				names = append(names, v.Code)
			}
		}
		field := "weightG"
		if in.WindowToMin > 0 && contains(names, "window") {
			field = "windowToMin"
		}
		list := strings.Join(names, ", ")
		return fieldProblem(field, "This change breaks the rules of route "+r.Code+": "+list+".", "Denne endringen bryter reglene for rute "+r.Code+": "+list+".")
	}
	return recomputeStats(c.db, r.PlannedOn, r.DepotID)
}
