package main

import (
	"encoding/json"
	"regexp"
	"strings"
	"unicode/utf8"
)

// platformSettings is the object in platform_settings.json: the seller on invoices, the dunning
// days, the payment terms and the message templates (E3).
type platformSettings struct {
	SellerName       string                  `json:"sellerName"`
	SellerAddress    string                  `json:"sellerAddress"`
	SellerOrgNumber  string                  `json:"sellerOrgNumber"`
	DunningDays      []int                   `json:"dunningDays"`
	PaymentTermsDays int                     `json:"paymentTermsDays"`
	Templates        map[string]mailTemplate `json:"templates"`
}

func loadSettings(db DB) platformSettings {
	var raw string
	var cfg platformSettings
	if err := db.QueryRow(`SELECT json FROM platform_settings WHERE id=1`).Scan(&raw); err == nil {
		_ = json.Unmarshal([]byte(raw), &cfg)
	}
	return cfg
}

// settingsAnswer is what GET and a saved PUT return: the settings with every template filled in
// (the built-in text where none is stored), the version and the template variables.
func settingsAnswer(db DB) (any, error) {
	_, version, err := settingsJSON(db)
	if err != nil {
		return nil, err
	}
	cfg := loadSettings(db)
	templates := map[string]mailTemplate{}
	for _, k := range templateKinds {
		templates[k] = templateOf(db, k)
	}
	days, terms := billingSettings(db)
	cfg.DunningDays, cfg.PaymentTermsDays = days, terms
	return map[string]any{
		"sellerName": cfg.SellerName, "sellerAddress": cfg.SellerAddress, "sellerOrgNumber": cfg.SellerOrgNumber,
		"dunningDays": cfg.DunningDays, "paymentTermsDays": cfg.PaymentTermsDays, "templates": templates,
		"templateKinds": templateKinds, "variables": templateVars, "version": version,
	}, nil
}

// getPlatformSettings: GET /api/platform-settings (platform.settings).
func getPlatformSettings(c *Ctx) (any, error) { return settingsAnswer(c.DB) }

var varPattern = regexp.MustCompile(`\{\{\s*([A-Za-z0-9_]*)\s*\}\}`)

// putPlatformSettings: PUT /api/platform-settings (platform.settings). The version that was read
// must still be current; otherwise 409 conflict with the settings as they are now.
func putPlatformSettings(c *Ctx) (any, error) {
	var in struct {
		SellerName       string                  `json:"sellerName"`
		SellerAddress    string                  `json:"sellerAddress"`
		SellerOrgNumber  string                  `json:"sellerOrgNumber"`
		DunningDays      []int                   `json:"dunningDays"`
		PaymentTermsDays int                     `json:"paymentTermsDays"`
		Templates        map[string]mailTemplate `json:"templates"`
		Version          int                     `json:"version"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Templates == nil {
		in.Templates = map[string]mailTemplate{}
	}
	v := c.Fields()
	in.SellerName, in.SellerAddress = strings.TrimSpace(in.SellerName), strings.TrimSpace(in.SellerAddress)
	if n := utf8.RuneCountInString(in.SellerName); n < 2 || n > 120 {
		v.Add("sellerName", "Enter a name of 2 to 120 characters.", "Skriv inn et navn på 2 til 120 tegn.")
	}
	if n := utf8.RuneCountInString(in.SellerAddress); n < 5 || n > 200 {
		v.Add("sellerAddress", "Enter an address of 5 to 200 characters.", "Skriv inn en adresse på 5 til 200 tegn.")
	}
	digits := strings.NewReplacer(" ", "", "MVA", "", "mva", "").Replace(in.SellerOrgNumber)
	if !validOrgNumber(digits) {
		v.Add("sellerOrgNumber", "Enter a valid nine-digit organisation number.", "Skriv inn et gyldig organisasjonsnummer på ni sifre.")
	} else {
		in.SellerOrgNumber = digits[:3] + " " + digits[3:6] + " " + digits[6:] + " MVA"
	}
	ok := len(in.DunningDays) == 3
	for i, d := range in.DunningDays {
		if d < 1 || d > 60 || (i > 0 && d <= in.DunningDays[i-1]) {
			ok = false
		}
	}
	if !ok {
		v.Add("dunningDays", "Give three rising numbers of days, 1 to 60.", "Oppgi tre stigende dagtall fra 1 til 60.")
	}
	if in.PaymentTermsDays < 1 || in.PaymentTermsDays > 90 {
		v.Add("paymentTermsDays", "Payment terms are 1 to 90 days.", "Betalingsfristen er 1 til 90 dager.")
	}
	for _, kind := range templateKinds {
		t, found := in.Templates[kind]
		key := "templates." + kind
		t.Subject, t.Body = strings.TrimSpace(t.Subject), strings.TrimSpace(t.Body)
		if !found || t.Subject == "" || utf8.RuneCountInString(t.Subject) > 200 {
			v.Add(key+".subject", "Enter a subject of up to 200 characters.", "Skriv inn et emne på opptil 200 tegn.")
		}
		if t.Body == "" || utf8.RuneCountInString(t.Body) > 4000 {
			v.Add(key+".body", "Enter a text of up to 4000 characters.", "Skriv inn en tekst på opptil 4000 tegn.")
		}
		for _, part := range []struct{ field, text string }{{".subject", t.Subject}, {".body", t.Body}} {
			for _, m := range varPattern.FindAllStringSubmatch(part.text, -1) {
				if !oneOf(m[1], templateVars) {
					v.Add(key+part.field, "Unknown variable {{"+m[1]+"}}. Use tenant, amount, dueDate or link.", "Ukjent variabel {{"+m[1]+"}}. Bruk tenant, amount, dueDate eller link.")
				}
			}
		}
		in.Templates[kind] = t
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	object, _, err := settingsJSON(c.DB)
	if err != nil {
		return nil, err
	}
	set := func(key string, value any) { raw, _ := json.Marshal(value); object[key] = raw }
	before := loadSettings(c.DB)
	set("sellerName", in.SellerName)
	set("sellerAddress", in.SellerAddress)
	set("sellerOrgNumber", in.SellerOrgNumber)
	set("dunningDays", in.DunningDays)
	set("paymentTermsDays", in.PaymentTermsDays)
	set("templates", in.Templates)
	raw, _ := json.Marshal(object)
	res, err := c.DB.Exec(`UPDATE platform_settings SET json=?,version=version+1 WHERE id=1 AND version=?`, string(raw), in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, err := settingsAnswer(c.DB)
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: current,
			Message: c.Say("Someone else changed the platform settings. Compare and choose.", "Noen andre har endret plattforminnstillingene. Sammenlign og velg.")}
	}
	diff := []change{}
	for _, p := range []struct {
		field    string
		from, to any
	}{{"sellerName", before.SellerName, in.SellerName}, {"sellerAddress", before.SellerAddress, in.SellerAddress},
		{"sellerOrgNumber", before.SellerOrgNumber, in.SellerOrgNumber}, {"paymentTermsDays", before.PaymentTermsDays, in.PaymentTermsDays}} {
		if p.from != p.to {
			diff = append(diff, change{Field: p.field, From: p.from, To: p.to})
		}
	}
	if err := c.audit("settings.update", "settings", 1, c.User.Name+" changed the platform settings", changes(diff...)); err != nil {
		return nil, err
	}
	return settingsAnswer(c.DB)
}
