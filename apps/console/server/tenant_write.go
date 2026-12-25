package main

import (
	"database/sql"
	"net/mail"
	"regexp"
	"sort"
	"strings"
	"time"
	"unicode/utf8"
)

// vatPatterns is the VAT id format per country (section 3); NO uses the organisation number.
var vatPatterns = map[string]*regexp.Regexp{
	"SE": regexp.MustCompile(`^SE[0-9]{10}01$`),
	"DK": regexp.MustCompile(`^DK[0-9]{8}$`),
	"FI": regexp.MustCompile(`^FI[0-9]{8}$`),
	"DE": regexp.MustCompile(`^DE[0-9]{9}$`),
	"NL": regexp.MustCompile(`^NL[0-9]{9}B[0-9]{2}$`),
	"GB": regexp.MustCompile(`^GB([0-9]{9}|[0-9]{12})$`),
}

// tenantInput is the body of PUT T/ (and, from S5, of the create).
type tenantInput struct {
	Version      int      `json:"version"`
	Name         string   `json:"name"`
	BillingEmail string   `json:"billingEmail"`
	Country      string   `json:"country"`
	OrgNumber    string   `json:"orgNumber"`
	VatID        string   `json:"vatId"`
	AddressLine  string   `json:"addressLine"`
	PostalCode   string   `json:"postalCode"`
	City         string   `json:"city"`
	Timezone     string   `json:"timezone"`
	Tags         []string `json:"tags"`
	Theme        *string  `json:"theme"`
}

var norwegianPostalCode = regexp.MustCompile(`^[0-9]{4}$`)

// validZone says whether the name is a zone of the time zone database. The database is part of the
// program (time/tzdata in main.go), so the answer is the same on every machine.
func validZone(name string) bool {
	if name != "UTC" && !strings.Contains(name, "/") {
		return false
	}
	_, err := time.LoadLocation(name)
	return err == nil
}

func oneOf(v string, list []string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

// check trims the input and returns the field errors, keyed by the JSON names.
func (in *tenantInput) check(c *Ctx) error {
	in.Name, in.BillingEmail = strings.TrimSpace(in.Name), strings.TrimSpace(in.BillingEmail)
	in.OrgNumber, in.VatID = strings.ReplaceAll(strings.TrimSpace(in.OrgNumber), " ", ""), strings.ToUpper(strings.ReplaceAll(strings.TrimSpace(in.VatID), " ", ""))
	in.AddressLine, in.PostalCode, in.City = strings.TrimSpace(in.AddressLine), strings.TrimSpace(in.PostalCode), strings.TrimSpace(in.City)
	in.Timezone = strings.TrimSpace(in.Timezone)
	v := c.Fields()
	if n := utf8.RuneCountInString(in.Name); n < 2 || n > 120 {
		v.Add("name", "Enter a name of 2 to 120 characters.", "Skriv inn et navn på 2 til 120 tegn.")
	}
	if a, err := mail.ParseAddress(in.BillingEmail); err != nil || a.Address != in.BillingEmail || len(in.BillingEmail) > 200 {
		v.Add("billingEmail", "Enter a valid email address.", "Skriv inn en gyldig e-postadresse.")
	}
	if !oneOf(in.Country, countryCodes) {
		v.Add("country", "Choose a country from the list.", "Velg et land fra listen.")
	}
	if in.Country == "NO" && !validOrgNumber(in.OrgNumber) {
		v.Add("orgNumber", "A Norwegian organisation number has nine digits and a valid check digit.", "Et norsk organisasjonsnummer har ni sifre og gyldig kontrollsiffer.")
	}
	if in.Country == "NO" && in.VatID != "" && in.VatID != in.OrgNumber && in.VatID != in.OrgNumber+"MVA" && in.VatID != "NO"+in.OrgNumber+"MVA" {
		v.Add("vatId", "In Norway the VAT id is the organisation number, with or without MVA. It can be left out.", "I Norge er MVA-nummeret organisasjonsnummeret, med eller uten MVA. Det kan utelates.")
	} else if p, ok := vatPatterns[in.Country]; ok && in.VatID != "" && !p.MatchString(in.VatID) {
		v.Add("vatId", "This VAT id does not match the country's format.", "Dette MVA-nummeret passer ikke landets format.")
	}
	if in.AddressLine == "" || utf8.RuneCountInString(in.AddressLine) > 200 {
		v.Add("addressLine", "Enter the street address.", "Skriv inn gateadressen.")
	}
	if in.PostalCode == "" || len(in.PostalCode) > 12 {
		v.Add("postalCode", "Enter the postal code.", "Skriv inn postnummeret.")
	} else if in.Country == "NO" && !norwegianPostalCode.MatchString(in.PostalCode) {
		v.Add("postalCode", "A Norwegian postal code has four digits.", "Et norsk postnummer har fire sifre.")
	}
	if in.City == "" || utf8.RuneCountInString(in.City) > 100 {
		v.Add("city", "Enter the city.", "Skriv inn poststedet.")
	}
	if !validZone(in.Timezone) {
		v.Add("timezone", "Enter a time zone that exists, such as Europe/Oslo or UTC.", "Skriv inn en tidssone som finnes, for eksempel Europe/Oslo eller UTC.")
	}
	if len(in.Tags) > 12 {
		v.Add("tags", "At most 12 tags.", "Høyst 12 merker.")
	}
	for _, t := range in.Tags {
		if !tagPattern.MatchString(t) {
			v.Add("tags", "Tags use a-z, 0-9 and dashes.", "Merker bruker a-z, 0-9 og bindestrek.")
		}
	}
	if in.Theme != nil && !oneOf(*in.Theme, themeKeys) {
		v.Add("theme", "Choose one of the themes.", "Velg et av temaene.")
	}
	return v.Err()
}

func storedTags(tags []string) string {
	seen := map[string]bool{}
	out := []string{}
	for _, t := range tags {
		if !seen[t] {
			seen[t] = true
			out = append(out, t)
		}
	}
	if len(out) == 0 {
		return ""
	}
	return "," + strings.Join(out, ",") + ","
}

// putTenant: PUT T/ (org.update). The update carries the version that was read; a newer
// row answers 409 conflict with the tenant as it is now.
func putTenant(c *Ctx) (any, error) {
	var in tenantInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := in.check(c); err != nil {
		return nil, err
	}
	var old tenantInput
	var tags string
	var theme sql.NullString
	err := c.DB.QueryRow(`SELECT name,billing_email,country,org_number,vat_id,address_line,postal_code,city,timezone,tags,theme FROM tenants WHERE id=?`, c.Tenant()).
		Scan(&old.Name, &old.BillingEmail, &old.Country, &old.OrgNumber, &old.VatID, &old.AddressLine, &old.PostalCode, &old.City, &old.Timezone, &tags, &theme)
	if err != nil {
		return nil, err
	}
	region := "eu"
	if in.Country == "US" {
		region = "us"
	}
	var themeArg any
	if in.Theme != nil {
		themeArg = *in.Theme
	}
	res, err := c.DB.Exec(`UPDATE tenants SET name=?,billing_email=?,country=?,region=?,org_number=?,vat_id=?,address_line=?,postal_code=?,city=?,timezone=?,tags=?,theme=?,version=version+1 WHERE id=? AND version=?`,
		in.Name, in.BillingEmail, in.Country, region, in.OrgNumber, in.VatID, in.AddressLine, in.PostalCode, in.City, in.Timezone, storedTags(in.Tags), themeArg, c.Tenant(), in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, err := getTenant(c)
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: current,
			Message: c.Say("Someone else changed this organisation. Compare and choose.", "Noen andre har endret organisasjonen. Sammenlign og velg.")}
	}
	diff := []change{}
	pairs := []struct {
		field    string
		from, to any
	}{{"name", old.Name, in.Name}, {"billingEmail", old.BillingEmail, in.BillingEmail}, {"country", old.Country, in.Country},
		{"orgNumber", old.OrgNumber, in.OrgNumber}, {"vatId", old.VatID, in.VatID}, {"addressLine", old.AddressLine, in.AddressLine},
		{"postalCode", old.PostalCode, in.PostalCode}, {"city", old.City, in.City}, {"timezone", old.Timezone, in.Timezone},
		{"tags", strings.Trim(tags, ","), strings.Trim(storedTags(in.Tags), ",")}, {"theme", nullText(theme), themeArg}}
	for _, p := range pairs {
		if p.from != p.to {
			diff = append(diff, change{Field: p.field, From: p.from, To: p.to})
		}
	}
	if err := c.audit("tenant.update", "tenant", c.Tenant(), c.User.Name+" edited "+in.Name, changes(diff...)); err != nil {
		return nil, err
	}
	return getTenant(c)
}

// transitions lists every lifecycle event with the states it may start from and the state it
// reaches (section 3). Any other step is 409 invalidTransition.
var transitions = map[string]struct {
	from []string
	to   string
}{
	"activate":   {[]string{"trial"}, "active"},
	"suspend":    {[]string{"trial", "active"}, "suspended"},
	"reactivate": {[]string{"suspended"}, "active"},
	"cancel":     {[]string{"trial", "active", "suspended"}, "cancelled"},
	"restore":    {[]string{"cancelled", "pendingDeletion"}, "active"},
}

// transitionWords say in the audit log what an event did.
var transitionWords = map[string]string{"activate": "activated", "suspend": "suspended", "reactivate": "reactivated", "cancel": "closed", "restore": "restored"}

// transitionTenant: POST /api/tenants/{id}/transition (tenant.transition).
func transitionTenant(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Event    string `json:"event"`
		Reason   string `json:"reason"`
		Confirm  string `json:"confirm"`
		Override bool   `json:"override"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var status, slug, name string
	err = c.DB.QueryRow(`SELECT status,slug,name FROM tenants WHERE id=?`, id).Scan(&status, &slug, &name)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	step, ok := transitions[in.Event]
	if !ok {
		return nil, c.Invalid("event", "Unknown event.", "Ukjent hendelse.")
	}
	if !oneOf(status, step.from) {
		return nil, c.Fail(409, "invalidTransition", "This organisation cannot take that step from its current status.", "Organisasjonen kan ikke ta det steget fra statusen den har nå.")
	}
	in.Reason = strings.TrimSpace(in.Reason)
	v := c.Fields()
	if (in.Event == "suspend" || in.Event == "cancel") && utf8.RuneCountInString(in.Reason) < 10 {
		v.Add("reason", "Give a reason of at least 10 characters.", "Oppgi en begrunnelse på minst 10 tegn.")
	}
	if in.Event == "cancel" && in.Confirm != slug {
		v.Add("confirm", "Type the slug exactly to confirm.", "Skriv inn kortnavnet nøyaktig for å bekrefte.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	now := c.Now()
	switch in.Event {
	case "suspend":
		_, err = c.DB.Exec(`UPDATE tenants SET status='suspended',suspended_at=?,suspended_cause='manual',suspended_reason=?,suspended_by_name=?,version=version+1 WHERE id=?`,
			stamp(now), in.Reason, c.User.Name, id)
	case "cancel":
		_, err = c.DB.Exec(`UPDATE tenants SET status='cancelled',closed_at=?,delete_after=?,version=version+1 WHERE id=?`,
			stamp(now), now.AddDate(0, 0, 60).UTC().Format("2006-01-02"), id)
	default:
		// activate, reactivate and restore. The uncollectible-invoice check of reactivate
		// (and its override) arrives with invoices in S19.
		_, err = c.DB.Exec(`UPDATE tenants SET status='active',trial_ends_at=NULL,suspended_at=NULL,suspended_cause=NULL,suspended_reason='',suspended_by_name='',closed_at=NULL,delete_after=NULL,version=version+1 WHERE id=?`, id)
	}
	if err != nil {
		return nil, err
	}
	// A trial that ends here, or a closed organisation that opens again, starts a period to bill.
	var trialing bool
	if err := c.DB.QueryRow(`SELECT COALESCE(MAX(status='trialing'),0) FROM subscriptions WHERE tenant_id=?`, id).Scan(&trialing); err != nil {
		return nil, err
	}
	if step.to == "active" && (trialing || in.Event == "restore") {
		if err := startPeriod(c.DB, now, id); err != nil {
			return nil, err
		}
	}
	if err := applySubscription(c.DB, id, now); err != nil {
		return nil, err
	}
	summary := c.User.Name + " " + transitionWords[in.Event] + " " + name
	if in.Reason != "" {
		summary += " (" + in.Reason + ")"
	}
	if err := c.auditIn(id, "tenant."+in.Event, "tenant", id, summary, changes(change{Field: "status", From: status, To: step.to})); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "status": step.to}, nil
}

// tenantTags: GET /api/tenants/tags, the distinct tags in use.
func tenantTags(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT tags FROM tenants WHERE tags<>''`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	seen := map[string]bool{}
	out := []string{}
	for rows.Next() {
		var s string
		if err := rows.Scan(&s); err != nil {
			return nil, err
		}
		for _, t := range tagList(s) {
			if !seen[t] {
				seen[t] = true
				out = append(out, t)
			}
		}
	}
	sort.Strings(out)
	return map[string]any{"items": out}, rows.Err()
}

// tenantTrail is the tenant's last ten audit rows, newest first, for "Recent activity".
func tenantTrail(db DB, id int64) ([]map[string]any, error) {
	rows, err := db.Query(`SELECT id,at,user_name,action,summary FROM klar_audit WHERE entity='tenant' AND entity_id=? ORDER BY at DESC, id DESC LIMIT 10`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var rid int64
		var at, user, action, summary string
		if err := rows.Scan(&rid, &at, &user, &action, &summary); err != nil {
			return nil, err
		}
		out = append(out, map[string]any{"id": rid, "at": moment(at), "userName": user, "action": action, "summary": summary})
	}
	return out, rows.Err()
}
