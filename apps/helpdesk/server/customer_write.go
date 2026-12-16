package main

import (
	"net/http"
	"net/mail"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// customerInput is the body of POST /api/customers and PUT /api/customers/{id}.
type customerInput struct {
	Name     string `json:"name"`
	Email    string `json:"email"`
	Phone    string `json:"phone"`
	OrgID    int64  `json:"orgId"`
	Language string `json:"language"`
	Notes    string `json:"notes"`
	Blocked  bool   `json:"blocked"`
	Version  int    `json:"version"`
}

// validateCustomer is the one rule set of the customer form: the name, a real and unique
// email (compared without case), an existing organisation, a language, the lengths of
// the free text. id is 0 on create.
func (c *Ctx) validateCustomer(in *customerInput, id int64) error {
	f := c.Fields()
	in.Name = strings.TrimSpace(in.Name)
	in.Email = strings.TrimSpace(in.Email)
	in.Phone = strings.TrimSpace(in.Phone)
	if n := length(in.Name); n < 1 || n > 120 {
		f.Add("name", "The name must be 1 to 120 characters.", "Navnet må være 1 til 120 tegn.")
	}
	addr, err := mail.ParseAddress(in.Email)
	switch {
	case in.Email == "" || err != nil || addr.Address != in.Email || !strings.Contains(in.Email[strings.Index(in.Email, "@"):], ".") || length(in.Email) > 200:
		f.Add("email", "Enter an email address such as name@example.com.", "Skriv en e-postadresse som navn@eksempel.no.")
	case exists(c.DB, `SELECT COUNT(*) FROM customers WHERE LOWER(email)=LOWER(?) AND id<>?`, in.Email, id):
		f.Add("email", "Another customer has this email address.", "En annen kunde har denne e-postadressen.")
	}
	if length(in.Phone) > 40 {
		f.Add("phone", "The phone number can be at most 40 characters.", "Telefonnummeret kan være høyst 40 tegn.")
	}
	if !exists(c.DB, `SELECT COUNT(*) FROM organisations WHERE id=?`, in.OrgID) {
		f.Add("orgId", "Choose an organisation.", "Velg en organisasjon.")
	}
	if in.Language != "en" && in.Language != "nb" {
		f.Add("language", "Choose English or Norwegian.", "Velg engelsk eller norsk.")
	}
	if length(in.Notes) > 2000 {
		f.Add("notes", "The notes can be at most 2 000 characters.", "Notatene kan være høyst 2 000 tegn.")
	}
	return f.Err()
}

func (c *Ctx) cannotBlock() error {
	return c.Fail(403, "forbidden", "Only a team lead may block or unblock a customer.", "Bare en teamleder kan blokkere eller åpne en kunde.")
}

func createCustomer(c *Ctx) (any, error) {
	var in customerInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateCustomer(&in, 0); err != nil {
		return nil, err
	}
	if in.Blocked && !c.User.Can("customer.block") {
		return nil, c.cannotBlock()
	}
	res, err := c.DB.Exec(`INSERT INTO customers(org_id,name,email,phone,language,notes,blocked,created_at) VALUES(?,?,?,?,?,?,?,?)`,
		in.OrgID, in.Name, in.Email, in.Phone, in.Language, strings.TrimSpace(in.Notes), boolInt(in.Blocked), stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("customer.create", "customer", id, in.Name, nil); err != nil {
		return nil, err
	}
	cu, err := c.customer(id, c.visibleTickets())
	if err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	return cu, nil
}

func updateCustomer(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in customerInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.customer(id, c.visibleTickets())
	if err != nil {
		return nil, err
	}
	if cur.Version != in.Version {
		return nil, &klar.Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this customer. Review the current version.", "Noen andre har endret kunden. Se gjennom den nåværende versjonen."), Fields: map[string]string{}, Current: cur}
	}
	if err = c.validateCustomer(&in, id); err != nil {
		return nil, err
	}
	if in.Blocked != cur.Blocked && !c.User.Can("customer.block") {
		return nil, c.cannotBlock()
	}
	res, err := c.DB.Exec(`UPDATE customers SET org_id=?,name=?,email=?,phone=?,language=?,notes=?,blocked=?,version=version+1 WHERE id=? AND version=?`,
		in.OrgID, in.Name, in.Email, in.Phone, in.Language, strings.TrimSpace(in.Notes), boolInt(in.Blocked), id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n != 1 {
		return nil, c.Fail(409, "conflict", "Someone else changed this customer.", "Noen andre har endret kunden.")
	}
	var changes []klar.Change
	if in.Blocked != cur.Blocked {
		changes = append(changes, klar.Change{Field: "blocked", From: boolText(cur.Blocked), To: boolText(in.Blocked)})
	}
	if in.Email != cur.Email {
		changes = append(changes, klar.Change{Field: "email", From: cur.Email, To: in.Email})
	}
	if err = c.Audit("customer.update", "customer", id, in.Name, changes); err != nil {
		return nil, err
	}
	return c.customer(id, c.visibleTickets())
}

func boolText(b bool) string {
	if b {
		return "yes"
	}
	return "no"
}
