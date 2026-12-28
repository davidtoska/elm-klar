package main

import (
	"database/sql"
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
	v := c.Fields()
	in.FirstName, in.LastName, in.Email = strings.TrimSpace(in.FirstName), strings.TrimSpace(in.LastName), strings.TrimSpace(in.Email)
	for field, val := range map[string]string{"firstName": in.FirstName, "lastName": in.LastName} {
		if val == "" {
			v.Add(field, "Required.", "Må fylles ut.")
		} else if len([]rune(val)) > 120 {
			v.Add(field, "At most 120 characters.", "Høyst 120 tegn.")
		}
	}
	if in.Email != "" {
		if _, err := mail.ParseAddress(in.Email); err != nil {
			v.Add("email", "Not an email address.", "Ikke en e-postadresse.")
		} else {
			var n int
			_ = c.DB.QueryRow(`SELECT count(*) FROM guardians WHERE lower(email)=lower(?) AND id<>?`, in.Email, id).Scan(&n)
			if n > 0 {
				v.Add("email", "Another guardian has this email.", "En annen foresatt har denne e-posten.")
			}
		}
	}
	if in.PostalCode != "" && !regexp.MustCompile(`^\d{4}$`).MatchString(in.PostalCode) {
		v.Add("postalCode", "Four digits.", "Fire sifre.")
	}
	if in.Language == "" {
		in.Language = "en"
	}
	if in.Language != "en" && in.Language != "nb" {
		v.Add("language", "Choose English or Norwegian.", "Velg engelsk eller norsk.")
	}
	return v.Err()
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
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateGuardian(&in, 0); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO guardians(first_name,last_name,sort_name,email,phone,address,postal_code,city,language) VALUES(?,?,?,?,?,?,?,?,?)`,
		in.FirstName, in.LastName, strings.ToLower(in.LastName+" "+in.FirstName), in.Email, in.Phone, in.Address, in.PostalCode, in.City, in.Language)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("guardian.create", "guardian", id, "Guardian added: "+in.FirstName+" "+in.LastName, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return s.guardianGet(c.withID(id))
}

func (s *Server) guardianUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in guardianIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := guardianState(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if err = c.validateGuardian(&in, id); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE guardians SET first_name=?,last_name=?,sort_name=?,email=?,phone=?,address=?,postal_code=?,city=?,language=?,version=version+1 WHERE id=? AND version=?`,
		in.FirstName, in.LastName, strings.ToLower(in.LastName+" "+in.FirstName), in.Email, in.Phone, in.Address, in.PostalCode, in.City, in.Language, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, err := s.guardianGet(c.withID(id))
		if err != nil {
			return nil, err
		}
		p := c.Fail(409, "conflict", "Someone else changed this guardian. Compare and choose.", "Noen andre har endret den foresatte. Sammenlign og velg.")
		p.Current = current
		return nil, p
	}
	after, _ := guardianState(c.DB, id)
	var changes []change
	for _, k := range []string{"firstName", "lastName", "email", "phone", "address", "postalCode", "city", "language"} {
		if before[k] != after[k] {
			changes = append(changes, change{Field: k, From: before[k], To: after[k]})
		}
	}
	if err = c.Audit("guardian.update", "guardian", id, "Guardian changed: "+in.FirstName+" "+in.LastName, changes); err != nil {
		return nil, err
	}
	return s.guardianGet(c.withID(id))
}
