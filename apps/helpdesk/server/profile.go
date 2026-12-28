package main

import (
	"encoding/json"
	"reflect"
)

// profile is what a person may change about themselves (PUT /api/me) and what the session
// answer carries as `profile`.
type profile struct {
	Name               string `json:"name"`
	Signature          string `json:"signature"`
	Availability       string `json:"availability"`
	SingleKeyShortcuts bool   `json:"singleKeyShortcuts"`
	// NotificationsOff lists the notification kinds this person has switched off (S27).
	NotificationsOff []string `json:"notificationsOff"`
}

func loadProfile(db DB, id int64) (profile, error) {
	var p profile
	var single int
	var off string
	err := db.QueryRow(`SELECT name,signature,availability,single_key_shortcuts,notification_kinds_off FROM users WHERE id=?`, id).Scan(&p.Name, &p.Signature, &p.Availability, &single, &off)
	p.SingleKeyShortcuts = single == 1
	p.NotificationsOff = []string{}
	if err == nil && off != "" {
		_ = json.Unmarshal([]byte(off), &p.NotificationsOff)
	}
	return p, err
}

func saveProfile(c *Ctx) (any, error) {
	in, err := loadProfile(c.DB, c.User.ID)
	if err != nil {
		return nil, err
	}
	before := in
	var body struct {
		Name               *string   `json:"name"`
		Signature          *string   `json:"signature"`
		Availability       *string   `json:"availability"`
		SingleKeyShortcuts *bool     `json:"singleKeyShortcuts"`
		NotificationsOff   *[]string `json:"notificationsOff"`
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
	if body.NotificationsOff != nil {
		in.NotificationsOff = []string{}
		for _, k := range *body.NotificationsOff {
			if !contains(notificationKinds, k) {
				return nil, c.Invalid("notificationsOff", "Unknown notification kind: "+k+".", "Ukjent varseltype: "+k+".")
			}
			if !contains(in.NotificationsOff, k) {
				in.NotificationsOff = append(in.NotificationsOff, k)
			}
		}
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
	if reflect.DeepEqual(in, before) {
		return c.asItIs(in, nil)
	}
	off, err := json.Marshal(in.NotificationsOff)
	if err != nil {
		return nil, err
	}
	single := 0
	if in.SingleKeyShortcuts {
		single = 1
	}
	if _, err = c.DB.Exec(`UPDATE users SET name=?,signature=?,availability=?,single_key_shortcuts=?,notification_kinds_off=?,version=version+1 WHERE id=?`,
		in.Name, in.Signature, in.Availability, single, string(off), c.User.ID); err != nil {
		return nil, err
	}
	if err = c.Audit("user.profile", "user", c.User.ID, "Profile changed", changesOf([][3]string{{"name", before.Name, in.Name}, {"availability", before.Availability, in.Availability}})); err != nil {
		return nil, err
	}
	return in, nil
}
