package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"net/mail"
	"regexp"
	"strings"
)

// guardianIn is the body of POST and PUT /api/guardians.
type guardianIn struct {
	Version    int64  `json:"version"`
	FirstName  string `json:"firstName"`
	LastName   string `json:"lastName"`
	Email      string `json:"email"`
	Phone      string `json:"phone"`
	Address    string `json:"address"`
	PostalCode string `json:"postalCode"`
	City       string `json:"city"`
	Language   string `json:"language"`
}

func (c *Ctx) validateGuardian(in *guardianIn, id int64) error {
	v := c.validator()
	in.FirstName, in.LastName, in.Email = strings.TrimSpace(in.FirstName), strings.TrimSpace(in.LastName), strings.TrimSpace(in.Email)
	for field, val := range map[string]string{"firstName": in.FirstName, "lastName": in.LastName} {
		if val == "" {
			v.add(field, c.say("Required.", "Må fylles ut."))
		} else if len([]rune(val)) > 120 {
			v.add(field, c.say("At most 120 characters.", "Høyst 120 tegn."))
		}
	}
	if in.Email != "" {
		if _, err := mail.ParseAddress(in.Email); err != nil {
			v.add("email", c.say("Not an email address.", "Ikke en e-postadresse."))
		} else {
			var n int
			_ = c.db.QueryRow(`SELECT count(*) FROM guardians WHERE lower(email)=lower(?) AND id<>?`, in.Email, id).Scan(&n)
			if n > 0 {
				v.add("email", c.say("Another guardian has this email.", "En annen foresatt har denne e-posten."))
			}
		}
	}
	if in.PostalCode != "" && !regexp.MustCompile(`^\d{4}$`).MatchString(in.PostalCode) {
		v.add("postalCode", c.say("Four digits.", "Fire sifre."))
	}
	if in.Language == "" {
		in.Language = "en"
	}
	if in.Language != "en" && in.Language != "nb" {
		v.add("language", c.say("Choose English or Norwegian.", "Velg engelsk eller norsk."))
	}
	return v.err()
}

func guardianState(db DB, id int64) (map[string]any, error) {
	var first, last, email, phone, address, postal, city, lang string
	err := db.QueryRow(`SELECT first_name,last_name,email,phone,address,postal_code,city,language FROM guardians WHERE id=?`, id).
		Scan(&first, &last, &email, &phone, &address, &postal, &city, &lang)
	return map[string]any{"firstName": first, "lastName": last, "email": email, "phone": phone, "address": address,
		"postalCode": postal, "city": city, "language": lang}, err
}

func (s *Server) guardianCreate(c *Ctx) (any, error) {
	var in guardianIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateGuardian(&in, 0); err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO guardians(first_name,last_name,sort_name,email,phone,address,postal_code,city,language) VALUES(?,?,?,?,?,?,?,?,?)`,
		in.FirstName, in.LastName, strings.ToLower(in.LastName+" "+in.FirstName), in.Email, in.Phone, in.Address, in.PostalCode, in.City, in.Language)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.audit("guardian.create", "guardian", id, "Guardian added: "+in.FirstName+" "+in.LastName, nil); err != nil {
		return nil, err
	}
	c.status = 201
	return s.guardianGet(c.withID(id))
}

func (s *Server) guardianUpdate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in guardianIn
	if err = c.decode(&in); err != nil {
		return nil, err
	}
	before, err := guardianState(c.db, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.notFound()
	}
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.invalidParam("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if err = c.validateGuardian(&in, id); err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`UPDATE guardians SET first_name=?,last_name=?,sort_name=?,email=?,phone=?,address=?,postal_code=?,city=?,language=?,version=version+1 WHERE id=? AND version=?`,
		in.FirstName, in.LastName, strings.ToLower(in.LastName+" "+in.FirstName), in.Email, in.Phone, in.Address, in.PostalCode, in.City, in.Language, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, err := s.guardianGet(c.withID(id))
		if err != nil {
			return nil, err
		}
		p := problem(409, "conflict", c.say("Someone else changed this guardian. Compare and choose.", "Noen andre har endret den foresatte. Sammenlign og velg."))
		p.Current = current
		return nil, p
	}
	after, _ := guardianState(c.db, id)
	var changes []change
	for _, k := range []string{"firstName", "lastName", "email", "phone", "address", "postalCode", "city", "language"} {
		if before[k] != after[k] {
			changes = append(changes, change{Field: k, From: before[k], To: after[k]})
		}
	}
	if err = c.audit("guardian.update", "guardian", id, "Guardian changed: "+in.FirstName+" "+in.LastName, changes); err != nil {
		return nil, err
	}
	return s.guardianGet(c.withID(id))
}

var viewListPattern = regexp.MustCompile(`^[a-z][a-z-]{0,30}$`)

// viewsGet answers the user's saved views of one list: {"views": [...]}, or null when they
// never saved any (the client then offers its two seeded views).
func (s *Server) viewsGet(c *Ctx) (any, error) {
	list := c.r.PathValue("list")
	if !viewListPattern.MatchString(list) {
		return nil, c.notFound()
	}
	var raw string
	err := c.db.QueryRow(`SELECT json FROM saved_views WHERE user_id=? AND list=?`, c.user.ID, list).Scan(&raw)
	if errors.Is(err, sql.ErrNoRows) {
		return map[string]any{"views": nil}, nil
	}
	if err != nil {
		return nil, err
	}
	return json.RawMessage(raw), nil
}

type viewsIn struct {
	Views []json.RawMessage `json:"views"`
}

// viewsPut replaces the user's saved views of one list (at most 64 KiB, 50 views).
func (s *Server) viewsPut(c *Ctx) (any, error) {
	list := c.r.PathValue("list")
	if !viewListPattern.MatchString(list) {
		return nil, c.notFound()
	}
	var in viewsIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if in.Views == nil || len(in.Views) > 50 || len(c.body) > 64*1024 {
		return nil, c.invalidParam("views", "Send at most 50 views, 64 KiB in all.", "Send høyst 50 visninger, 64 KiB til sammen.")
	}
	raw, _ := json.Marshal(in)
	if _, err := c.db.Exec(`INSERT INTO saved_views(user_id,list,json) VALUES(?,?,?) ON CONFLICT(user_id,list) DO UPDATE SET json=excluded.json`, c.user.ID, list, string(raw)); err != nil {
		return nil, err
	}
	if err := c.audit("views.save", "saved_views", 0, "Saved views changed: "+list, nil); err != nil {
		return nil, err
	}
	return json.RawMessage(raw), nil
}
