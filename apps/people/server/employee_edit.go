package main

import (
	"encoding/json"
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"regexp"
	"sort"
	"strings"
	"time"
)

// PUT /api/employees/{id} writes personal fields only (plan section 6). A field
// of a group the user may not edit, and every job or pay field, is 403: job and
// pay are written by records (POST /changes).

var (
	editColumns = map[string]string{
		"firstName": "first_name", "lastName": "last_name", "email": "email", "phone": "phone", "preferredName": "preferred_name",
		"birthDate": "birth_date", "gender": "gender", "nationalId": "national_id", "address": "address", "privatePhone": "private_phone", "bankAccount": "bank_account",
	}
	selfEditable = map[string]bool{"phone": true, "privatePhone": true, "address": true, "bankAccount": true}
	// never written by PUT, whoever asks
	recordFields = []string{"title", "departmentId", "managerId", "status", "location", "employmentType", "hireDate", "salary", "salaryMinor", "currency",
		"bonusPercent", "jobFamily", "level", "ftePercent", "workDays", "probationEnd", "noticeMonths", "terminationDate"}
	contactKey    = regexp.MustCompile(`^contacts\.([1-3])\.(name|relation|phone)$`)
	legacyContact = map[string]string{"emergencyName": "contacts.1.name", "emergencyPhone": "contacts.1.phone", "emergencyRelation": "contacts.1.relation"}
)

// editWords are the words of the trail for the fields; the others are words already.
var editWords = map[string]string{"firstName": "first name", "lastName": "last name", "preferredName": "preferred name", "birthDate": "birth date",
	"nationalId": "national ID", "privatePhone": "private phone", "bankAccount": "bank account"}

func editWord(field string) string {
	if contactKey.MatchString(field) {
		return "emergency contacts"
	}
	if word, ok := editWords[field]; ok {
		return word
	}
	return field
}

func oldValue(e *employeeRecord, key string) string {
	switch key {
	case "firstName":
		return e.FirstName
	case "lastName":
		return e.LastName
	case "email":
		return e.Email
	case "phone":
		return e.Phone
	case "preferredName":
		return e.PreferredName
	case "birthDate":
		return e.BirthDate
	case "gender":
		return e.Gender
	case "nationalId":
		return e.NationalID
	case "address":
		return e.Address
	case "privatePhone":
		return e.PrivatePhone
	case "bankAccount":
		return e.BankAccount
	}
	return ""
}

func (s *Server) validatePersonal(db DB, id int64, vals map[string]string) map[string]string {
	f := map[string]string{}
	max := func(key, label string, n int) {
		if v, ok := vals[key]; ok && len([]rune(v)) > n {
			f[key] = fmt.Sprintf("%s can be at most %d characters.", label, n)
		}
	}
	for key, label := range map[string]string{"firstName": "First name", "lastName": "Last name"} {
		if v, ok := vals[key]; ok && v == "" {
			f[key] = label + " is required."
		}
	}
	max("firstName", "First name", 60)
	max("lastName", "Last name", 60)
	max("preferredName", "Preferred name", 60)
	max("address", "Address", 200)
	max("nationalId", "National id", 20)
	max("bankAccount", "Bank account", 34)
	if v, ok := vals["email"]; ok {
		if v == "" {
			f["email"] = "Email is required."
		} else if !emailPattern.MatchString(v) {
			f["email"] = "Enter an email address like name@company.example."
		} else if count(db, `SELECT COUNT(*) FROM employees WHERE email=? AND id<>?`, v, id) > 0 {
			f["email"] = "Another employee already uses this email address."
		}
	}
	for _, key := range []string{"phone", "privatePhone"} {
		if v := vals[key]; v != "" && !phonePattern.MatchString(v) {
			f[key] = "Use digits, spaces, + ( ) and - (6 to 24 characters)."
		}
	}
	if v, ok := vals["birthDate"]; ok && v != "" {
		if b, ok := parseDate(v); !ok {
			f["birthDate"] = "Enter the birth date as YYYY-MM-DD."
		} else if b.AddDate(16, 0, 0).After(s.now()) {
			f["birthDate"] = "An employee must be at least 16 years old."
		}
	}
	if v, ok := vals["gender"]; ok && !oneOf(v, []string{"", "f", "m", "x"}) {
		f["gender"] = "Choose f, m, x or leave it empty."
	}
	return f
}

func (s *Server) updateEmployee(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var raw map[string]json.RawMessage
	if err := q.decode(&raw); err != nil {
		return nil, err
	}
	denied := map[string]string{}
	vals := map[string]string{} // posted text fields, contacts under their contacts.N.field key
	version := 0
	for key, v := range raw {
		switch {
		case key == "version":
			if err := json.Unmarshal(v, &version); err != nil {
				return nil, httpErr(400, "badRequest", "version must be a number")
			}
		case oneOf(key, recordFields):
			denied[key] = "This field is changed with a record, not with a save of the personal details."
		default:
			name := key
			if to, ok := legacyContact[key]; ok {
				name = to
			}
			if _, ok := editColumns[name]; !ok && !contactKey.MatchString(name) {
				return nil, httpErr(400, "badRequest", "The request body is not valid JSON for this operation: unknown field "+key)
			}
			var text string
			if err := json.Unmarshal(v, &text); err != nil {
				return nil, httpErr(400, "badRequest", "The request body is not valid JSON for this operation: "+key+" must be text")
			}
			vals[name] = strings.TrimSpace(text)
		}
	}
	if len(denied) > 0 {
		e := httpErr(403, "forbidden", "You are not allowed to change these fields.")
		e.Fields = denied
		return nil, e
	}
	old, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	g := s.groupsFor(db, q.user, old)
	if g.Personal != accEdit {
		return nil, forbidden()
	}
	if version != old.Version {
		d, err := s.detailFor(db, q.user, old, g)
		if err != nil {
			return nil, err
		}
		e := httpErr(409, "conflict", q.say("Someone else changed this employee. Review the current values and save again.", "Noen andre har endret denne personen. Se gjennom gjeldende verdier og lagre igjen."))
		e.Current = d
		return nil, e
	}
	contacts, err := loadContacts(db, id)
	if err != nil {
		return nil, err
	}
	var changed []fieldChange
	hrOnly := map[string]string{}
	for key, v := range vals {
		if contactKey.MatchString(key) {
			continue
		}
		if v != oldValue(old, key) {
			changed = append(changed, fieldChange{key, oldValue(old, key), v})
			if !selfEditable[key] && !q.user.can("personal.editAll") {
				hrOnly[key] = "Only HR can change this."
			}
		}
	}
	if len(hrOnly) > 0 {
		e := httpErr(403, "forbidden", "You are not allowed to change these fields.")
		e.Fields = hrOnly
		return nil, e
	}
	if f := s.validatePersonal(db, id, vals); len(f) > 0 {
		return nil, fieldErrors(f)
	}
	merged, cChanges, cErr := mergeContacts(contacts, vals)
	if len(cErr) > 0 {
		return nil, fieldErrors(cErr)
	}
	changed = append(changed, cChanges...)
	if len(changed) == 0 {
		return s.detailFor(db, q.user, old, g)
	}
	// A new account of one's own waits for Payroll, the old one stays in force; the first
	// account of a new employee has nothing to protect and is saved at once.
	held := ""
	for i, c := range changed {
		if c.field == "bankAccount" && id == q.user.EmployeeID && c.old != "" {
			held = c.new
			if held == "" {
				return nil, fieldErrors(map[string]string{"bankAccount": q.say("Enter the new account; an account cannot be removed.", "Skriv inn den nye kontoen; en konto kan ikke fjernes.")})
			}
			changed = append(changed[:i], changed[i+1:]...)
			break
		}
	}
	if held != "" {
		if err := s.holdBankAccount(q, db, old, held); err != nil {
			return nil, err
		}
		if len(changed) == 0 {
			return s.detailFor(db, q.user, old, g)
		}
	}
	stamp := s.stamp()
	sort.Slice(changed, func(i, j int) bool { return changed[i].field < changed[j].field })
	sets, args := []string{}, []any{}
	for _, c := range changed {
		if col, ok := editColumns[c.field]; ok {
			sets, args = append(sets, col+"=?"), append(args, c.new)
		}
	}
	args = append(args, stamp, id)
	if _, err := db.Exec(`UPDATE employees SET `+strings.Join(append(sets, "version=version+1", "updated_at=?"), ",")+` WHERE id=?`, args...); err != nil {
		return nil, err
	}
	if err := writeContacts(db, id, merged); err != nil {
		return nil, err
	}
	names := []string{}
	detail := []klar.Change{}
	for _, c := range changed {
		o, n := c.old, c.new
		if c.field == "nationalId" || c.field == "bankAccount" {
			o, n = maskID(o), maskID(n)
		}
		detail = append(detail, klar.Change{Field: c.field, From: o, To: n})
		if err := historyRow(db, q, id, stamp, c.field, o, n); err != nil {
			return nil, err
		}
		name := editWord(c.field) // a group once; the log has each field
		if !oneOf(name, names) {
			names = append(names, name)
		}
	}
	if err := q.auditChanges(db, "update", "employee", id, fmt.Sprintf("Changed %s %s: %s", old.FirstName, old.LastName, strings.Join(names, ", ")), detail...); err != nil {
		return nil, err
	}
	if err := refreshDetails(db, id, q.today(), stamp); err != nil {
		return nil, err
	}
	updated, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	return s.detailFor(db, q.user, updated, g)
}

type fieldChange struct{ field, old, new string }

// mergeContacts overlays the posted contacts.N.field values on the stored rows.
func mergeContacts(cur []contact, vals map[string]string) ([]contact, []fieldChange, map[string]string) {
	byPos := map[int]contact{}
	for _, c := range cur {
		byPos[c.Position] = c
	}
	var changes []fieldChange
	errs := map[string]string{}
	for pos := 1; pos <= 3; pos++ {
		c, had := byPos[pos]
		c.Position = pos
		touched := false
		for _, field := range []string{"name", "relation", "phone"} {
			key := fmt.Sprintf("contacts.%d.%s", pos, field)
			v, ok := vals[key]
			if !ok {
				continue
			}
			touched = true
			var p *string
			switch field {
			case "name":
				p = &c.Name
			case "relation":
				p = &c.Relation
			default:
				p = &c.Phone
			}
			if *p != v {
				changes = append(changes, fieldChange{key, *p, v})
				*p = v
			}
		}
		if !touched {
			continue
		}
		switch {
		case c.Name != "" && c.Phone == "":
			errs[fmt.Sprintf("contacts.%d.phone", pos)] = "Give the emergency contact a phone number."
		case c.Phone != "" && c.Name == "":
			errs[fmt.Sprintf("contacts.%d.name", pos)] = "Name the emergency contact."
		case c.Phone != "" && !phonePattern.MatchString(c.Phone):
			errs[fmt.Sprintf("contacts.%d.phone", pos)] = "Use digits, spaces, + ( ) and - (6 to 24 characters)."
		case len([]rune(c.Relation)) > 40:
			errs[fmt.Sprintf("contacts.%d.relation", pos)] = "Relation can be at most 40 characters."
		case len([]rune(c.Name)) > 80:
			errs[fmt.Sprintf("contacts.%d.name", pos)] = "Name can be at most 80 characters."
		}
		if had || c.Name != "" {
			byPos[pos] = c
		}
	}
	out := []contact{}
	for pos := 1; pos <= 3; pos++ {
		if c, ok := byPos[pos]; ok && c.Name != "" {
			out = append(out, c)
		}
	}
	return out, changes, errs
}

func writeContacts(db DB, id int64, cs []contact) error {
	if _, err := db.Exec(`DELETE FROM emergency_contacts WHERE employee_id=?`, id); err != nil {
		return err
	}
	for _, c := range cs {
		if _, err := db.Exec(`INSERT INTO emergency_contacts(employee_id,position,name,relation,phone) VALUES(?,?,?,?,?)`, id, c.Position, c.Name, c.Relation, c.Phone); err != nil {
			return err
		}
	}
	return nil
}

var _ = time.Now
