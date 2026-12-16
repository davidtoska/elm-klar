package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"
)

const maxSiteAddresses = 30

type siteIn struct {
	ID         *int64 `json:"id"`
	Label      string `json:"label"`
	Street     string `json:"street"`
	PostalCode string `json:"postalCode"`
	DepotID    int64  `json:"depotId"`
	AccessNote string `json:"accessNote"`
}

type customerIn struct {
	Version      int      `json:"version"`
	Name         string   `json:"name"`
	OrgNo        string   `json:"orgNo"`
	Segment      string   `json:"segment"`
	Contact      string   `json:"contact"`
	Phone        string   `json:"phone"`
	Email        string   `json:"email"`
	ServiceClass string   `json:"serviceClass"`
	InvoiceRef   string   `json:"invoiceRef"`
	Note         string   `json:"note"`
	Addresses    []siteIn `json:"addresses"`
}

// validOrgNo checks nine digits and the mod-11 check digit.
func validOrgNo(v string) bool {
	if len(v) != 9 {
		return false
	}
	sum := 0
	for i, w := range []int{3, 2, 7, 6, 5, 4, 3, 2} {
		if v[i] < '0' || v[i] > '9' {
			return false
		}
		sum += int(v[i]-'0') * w
	}
	check := 11 - sum%11
	if check == 11 {
		check = 0
	}
	return v[8] >= '0' && v[8] <= '9' && check == int(v[8]-'0')
}

func tooLong(p *problems, field, value string, max int) {
	if len([]rune(value)) > max {
		p.add(field, fmt.Sprintf("Use at most %d characters.", max), fmt.Sprintf("Bruk høyst %d tegn.", max))
	}
}

// siteCity is a placed address of one row, ready to store.
type siteCity struct {
	area  int64
	x, y  int
	city  string
	moved bool // street, postal code or depot differ from the stored row
}

// checkCustomer holds every rule of the customer form; it writes nothing. cur is nil for a new
// customer. It returns the cleaned input and where each address row lands.
func (c *Ctx) checkCustomer(in customerIn, id int64, existing map[int64]siteAddress) (customerIn, []siteCity, error) {
	var p problems
	in.Name, in.Contact, in.Email = strings.TrimSpace(in.Name), strings.TrimSpace(in.Contact), strings.TrimSpace(in.Email)
	in.OrgNo = strings.NewReplacer(" ", "", ".", "").Replace(in.OrgNo)
	if in.Name == "" {
		p.add("name", "Enter the customer's name.", "Skriv inn kundens navn.")
	}
	tooLong(&p, "name", in.Name, 120)
	if in.Name != "" {
		var n int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM customers WHERE active=1 AND LOWER(name)=LOWER(?) AND id<>?", in.Name, id).Scan(&n); err != nil {
			return in, nil, err
		}
		if n > 0 {
			p.add("name", "Another active customer already has this name.", "En annen aktiv kunde har allerede dette navnet.")
		}
	}
	if in.OrgNo != "" && !validOrgNo(in.OrgNo) {
		p.add("orgNo", "This is not a valid organisation number.", "Dette er ikke et gyldig organisasjonsnummer.")
	}
	if !contains(customerSegments, in.Segment) {
		p.add("segment", "Choose a segment.", "Velg et segment.")
	}
	if !contains(customerClasses, in.ServiceClass) {
		p.add("serviceClass", "Choose a service class.", "Velg en tjenesteklasse.")
	}
	if in.Email != "" && (!strings.Contains(in.Email, "@") || strings.ContainsAny(in.Email, " ,;")) {
		p.add("email", "Enter an email address.", "Skriv inn en e-postadresse.")
	}
	tooLong(&p, "contact", in.Contact, 80)
	tooLong(&p, "phone", in.Phone, 30)
	tooLong(&p, "email", in.Email, 120)
	tooLong(&p, "invoiceRef", in.InvoiceRef, 40)
	tooLong(&p, "note", in.Note, 500)
	if len(in.Addresses) > maxSiteAddresses {
		p.add("addresses", fmt.Sprintf("A customer has at most %d site addresses.", maxSiteAddresses), fmt.Sprintf("En kunde har høyst %d stedsadresser.", maxSiteAddresses))
	}
	placed := make([]siteCity, len(in.Addresses))
	seen := map[string]bool{}
	for i, a := range in.Addresses {
		key := func(f string) string { return "addresses." + strconv.Itoa(i) + "." + f }
		a.Street = strings.TrimSpace(a.Street)
		in.Addresses[i] = a
		if a.Street == "" {
			p.add(key("street"), "Enter the street and number.", "Skriv gate og nummer.")
		}
		tooLong(&p, key("street"), a.Street, 120)
		tooLong(&p, key("label"), a.Label, 60)
		tooLong(&p, key("accessNote"), a.AccessNote, 200)
		if !postalCodePattern.MatchString(a.PostalCode) {
			p.add(key("postalCode"), "A postal code has four digits.", "Et postnummer har fire sifre.")
		}
		var cur siteAddress
		if a.ID != nil {
			var ok bool
			if cur, ok = existing[*a.ID]; !ok {
				p.add(key("street"), "This address no longer belongs to the customer.", "Adressen hører ikke lenger til kunden.")
				continue
			}
		}
		dup := strings.ToLower(a.Street) + "|" + a.PostalCode
		if a.Street != "" && seen[dup] {
			p.add(key("street"), "This address is already in the list.", "Adressen står allerede i listen.")
		}
		seen[dup] = true
		var city string
		err := c.db.QueryRow("SELECT city FROM depots WHERE id=?", a.DepotID).Scan(&city)
		if err == sql.ErrNoRows {
			p.add(key("depotId"), "Choose a depot.", "Velg et depot.")
			continue
		}
		if err != nil {
			return in, nil, err
		}
		placed[i].city = city
		placed[i].moved = a.ID == nil || cur.Street != a.Street || cur.PostalCode != a.PostalCode || cur.DepotID != a.DepotID
		if !placed[i].moved || !postalCodePattern.MatchString(a.PostalCode) || a.Street == "" {
			continue
		}
		if err := c.requireDepot(a.DepotID); err != nil {
			return in, nil, err
		}
		area, x, y, err := placeAddress(c.db, a.DepotID, a.PostalCode, a.Street)
		if err != nil {
			e, ok := err.(*apiErr)
			if !ok {
				return in, nil, err
			}
			p.add(key("postalCode"), e.Fields["postalCode"], e.FieldsNB["postalCode"])
			continue
		}
		placed[i].area, placed[i].x, placed[i].y = area, x, y
	}
	if len(p) > 0 {
		return in, nil, validation(p...)
	}
	return in, placed, nil
}

func (c *Ctx) existingSites(id int64) (map[int64]siteAddress, error) {
	d, err := c.customerDetailOf(id)
	if err != nil {
		return nil, err
	}
	out := map[int64]siteAddress{}
	for _, a := range d.Sites {
		out[a.ID] = a
	}
	return out, nil
}

// saveSites writes the address rows of a checked customer: rows with an id are updated, rows
// without are inserted, and a stored site that is no longer sent is deleted when no order or
// standing order uses it and deactivated otherwise.
func (c *Ctx) saveSites(customer int64, in customerIn, placed []siteCity, existing map[int64]siteAddress) error {
	now := stamp(c.now())
	keep := map[int64]bool{}
	for i, a := range in.Addresses {
		p := placed[i]
		if a.ID == nil {
			if _, err := c.db.Exec(`INSERT INTO addresses(customer_id,kind,label,street,postal_code,city,depot_id,area_id,x_m,y_m,access_note,created_at,updated_at)
				VALUES(?,'site',?,?,?,?,?,?,?,?,?,?,?)`, customer, strings.TrimSpace(a.Label), a.Street, a.PostalCode, p.city, a.DepotID, p.area, p.x, p.y,
				strings.TrimSpace(a.AccessNote), now, now); err != nil {
				return err
			}
			continue
		}
		keep[*a.ID] = true
		if p.moved {
			if _, err := c.db.Exec("UPDATE addresses SET street=?,postal_code=?,city=?,depot_id=?,area_id=?,x_m=?,y_m=? WHERE id=?",
				a.Street, a.PostalCode, p.city, a.DepotID, p.area, p.x, p.y, *a.ID); err != nil {
				return err
			}
		}
		if _, err := c.db.Exec("UPDATE addresses SET label=?,access_note=?,version=version+1,updated_at=? WHERE id=?",
			strings.TrimSpace(a.Label), strings.TrimSpace(a.AccessNote), now, *a.ID); err != nil {
			return err
		}
	}
	for id, a := range existing {
		if keep[id] {
			continue
		}
		var standing int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM standing_orders WHERE address_id=?", id).Scan(&standing); err != nil {
			return err
		}
		var err error
		if a.Uses == 0 && standing == 0 {
			_, err = c.db.Exec("DELETE FROM addresses WHERE id=?", id)
		} else {
			_, err = c.db.Exec("UPDATE addresses SET active=0,updated_at=? WHERE id=?", now, id)
		}
		if err != nil {
			return err
		}
	}
	return nil
}

// customerCreate is POST /api/customers.
func (s *Server) customerCreate(c *Ctx) (any, error) {
	var in customerIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in, placed, err := c.checkCustomer(in, 0, map[int64]siteAddress{})
	if err != nil {
		return nil, err
	}
	var n int
	if err := c.db.QueryRow("SELECT COALESCE(MAX(CAST(SUBSTR(number,3) AS INTEGER)),0)+1 FROM customers").Scan(&n); err != nil {
		return nil, err
	}
	number := fmt.Sprintf("C-%05d", n)
	now := stamp(c.now())
	r, err := c.db.Exec(`INSERT INTO customers(number,name,org_no,segment,contact,phone,email,service_class,invoice_ref,note,active,created_at,updated_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,1,?,?)`, number, in.Name, in.OrgNo, in.Segment, in.Contact, strings.TrimSpace(in.Phone), in.Email, in.ServiceClass,
		strings.TrimSpace(in.InvoiceRef), in.Note, now, now)
	if err != nil {
		return nil, err
	}
	id, _ := r.LastInsertId()
	if err := c.saveSites(id, in, placed, map[int64]siteAddress{}); err != nil {
		return nil, err
	}
	c.audit("customer.create", "customer", id, "Created customer "+number+" "+in.Name, nil)
	c.Status = 201
	return c.customerDetailOf(id)
}

// customerUpdate is PUT /api/customers/{id}. A new name is copied to the customer's orders, whose
// customer_name is kept on the order for the lists.
func (s *Server) customerUpdate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in customerIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.customerDetailOf(id)
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if in.Version != cur.Version {
		return nil, conflictWith("Someone else changed customer "+cur.Number+". Load the latest and try again.",
			"Noen andre har endret kunde "+cur.Number+". Last inn siste versjon og prøv igjen.", cur)
	}
	existing := map[int64]siteAddress{}
	for _, a := range cur.Sites {
		existing[a.ID] = a
	}
	in, placed, err := c.checkCustomer(in, id, existing)
	if err != nil {
		return nil, err
	}
	now := stamp(c.now())
	if _, err := c.db.Exec(`UPDATE customers SET name=?,org_no=?,segment=?,contact=?,phone=?,email=?,service_class=?,invoice_ref=?,note=?,
		version=version+1,updated_at=? WHERE id=?`, in.Name, in.OrgNo, in.Segment, in.Contact, strings.TrimSpace(in.Phone), in.Email, in.ServiceClass,
		strings.TrimSpace(in.InvoiceRef), in.Note, now, id); err != nil {
		return nil, err
	}
	if in.Name != cur.Name {
		if _, err := c.db.Exec("UPDATE orders SET customer_name=? WHERE customer_id=?", in.Name, id); err != nil {
			return nil, err
		}
	}
	if err := c.saveSites(id, in, placed, existing); err != nil {
		return nil, err
	}
	var changes []map[string]any
	for _, f := range [][3]string{{"name", cur.Name, in.Name}, {"orgNo", cur.OrgNo, in.OrgNo}, {"segment", cur.Segment, in.Segment},
		{"contact", cur.Contact, in.Contact}, {"phone", cur.Phone, strings.TrimSpace(in.Phone)}, {"email", cur.Email, in.Email},
		{"serviceClass", cur.ServiceClass, in.ServiceClass}, {"invoiceRef", cur.InvoiceRef, strings.TrimSpace(in.InvoiceRef)}, {"note", cur.Note, in.Note}} {
		if f[1] != f[2] {
			changes = append(changes, map[string]any{"field": f[0], "from": f[1], "to": f[2]})
		}
	}
	if len(existing) != len(in.Addresses) {
		changes = append(changes, map[string]any{"field": "addresses", "from": len(existing), "to": len(in.Addresses)})
	}
	c.audit("customer.update", "customer", id, "Edited customer "+cur.Number, map[string]any{"changes": changes})
	return c.customerDetailOf(id)
}

// customerDeactivate is POST /api/customers/{id}/deactivate: refused while the customer has
// orders that are not finished.
func (s *Server) customerDeactivate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.customerDetailOf(id)
	if err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, conflictWith("Someone else changed customer "+cur.Number+". Load the latest and try again.",
			"Noen andre har endret kunde "+cur.Number+". Last inn siste versjon og prøv igjen.", cur)
	}
	var open int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM orders WHERE customer_id=? AND status IN ('new','planned','dispatched','out','on_hold')", id).Scan(&open); err != nil {
		return nil, err
	}
	if open > 0 {
		return nil, apiError(409, "hasOpenOrders", fmt.Sprintf("%s has %d open orders. Finish or cancel them first.", cur.Name, open),
			fmt.Sprintf("%s har %d åpne ordrer. Fullfør eller avlys dem først.", cur.Name, open))
	}
	if _, err := c.db.Exec("UPDATE customers SET active=0,version=version+1,updated_at=? WHERE id=?", stamp(c.now()), id); err != nil {
		return nil, err
	}
	c.audit("customer.deactivate", "customer", id, "Deactivated customer "+cur.Number, nil)
	return c.customerDetailOf(id)
}
