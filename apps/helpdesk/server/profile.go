package main

// profile is what a person may change about themselves (PUT /api/me) and what the session
// answer carries as `profile`.
type profile struct {
	Name               string `json:"name"`
	Signature          string `json:"signature"`
	Availability       string `json:"availability"`
	SingleKeyShortcuts bool   `json:"singleKeyShortcuts"`
}

func loadProfile(db DB, id int64) (profile, error) {
	var p profile
	var single int
	err := db.QueryRow(`SELECT name,signature,availability,single_key_shortcuts FROM users WHERE id=?`, id).Scan(&p.Name, &p.Signature, &p.Availability, &single)
	p.SingleKeyShortcuts = single == 1
	return p, err
}

func saveProfile(c *Ctx) (any, error) {
	in, err := loadProfile(c.DB, c.User.ID)
	if err != nil {
		return nil, err
	}
	var body struct {
		Name               *string `json:"name"`
		Signature          *string `json:"signature"`
		Availability       *string `json:"availability"`
		SingleKeyShortcuts *bool   `json:"singleKeyShortcuts"`
	}
	if err = c.Decode(&body); err != nil {
		return nil, err
	}
	if body.Name != nil {
		in.Name = *body.Name
	}
	if body.Signature != nil {
		in.Signature = *body.Signature
	}
	if body.Availability != nil {
		in.Availability = *body.Availability
	}
	if body.SingleKeyShortcuts != nil {
		in.SingleKeyShortcuts = *body.SingleKeyShortcuts
	}
	f := c.Fields()
	if n := length(in.Name); n < 1 || n > 80 {
		f.Add("name", "Use 1 to 80 characters.", "Bruk 1 til 80 tegn.")
	}
	if length(in.Signature) > 500 {
		f.Add("signature", "Use at most 500 characters.", "Bruk høyst 500 tegn.")
	}
	if !contains([]string{"online", "away", "offline"}, in.Availability) {
		f.Add("availability", "Choose online, away or offline.", "Velg online, away eller offline.")
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	single := 0
	if in.SingleKeyShortcuts {
		single = 1
	}
	if _, err = c.DB.Exec(`UPDATE users SET name=?,signature=?,availability=?,single_key_shortcuts=?,version=version+1 WHERE id=?`,
		in.Name, in.Signature, in.Availability, single, c.User.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("user.profile", "user", c.User.ID, "Profile changed", nil); err != nil {
		return nil, err
	}
	return in, nil
}
