package main

import (
	klar "github.com/davidtoska/elm-klar/klar-go"

	"database/sql"
	"errors"
	"fmt"
	"net/mail"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// studentIn is the body of POST and PUT /api/students (3.1 fields and guardian rows).
type studentIn struct {
	Version         int64             `json:"version"`
	Number          string            `json:"number"`
	FirstName       string            `json:"firstName"`
	LastName        string            `json:"lastName"`
	DateOfBirth     string            `json:"dateOfBirth"`
	YearLevel       int               `json:"yearLevel"`
	GroupID         *int64            `json:"groupId"`
	Status          string            `json:"status"`
	EnrolledOn      string            `json:"enrolledOn"`
	LeftOn          *string           `json:"leftOn"`
	Email           string            `json:"email"`
	Phone           string            `json:"phone"`
	Address         string            `json:"address"`
	PostalCode      string            `json:"postalCode"`
	City            string            `json:"city"`
	Notes           string            `json:"notes"`
	MedicalNote     string            `json:"medicalNote"`
	BillingCurrency string            `json:"billingCurrency"`
	Guardians       []studentGuardian `json:"guardians"`
}

// studentGuardian links an existing guardian (guardianId) or adds one inline (names, contact).
type studentGuardian struct {
	GuardianID       *int64 `json:"guardianId"`
	FirstName        string `json:"firstName"`
	LastName         string `json:"lastName"`
	Email            string `json:"email"`
	Phone            string `json:"phone"`
	Relation         string `json:"relation"`
	IsPrimary        bool   `json:"isPrimary"`
	IsBilling        bool   `json:"isBilling"`
	ReceivesMessages bool   `json:"receivesMessages"`
	PortalAccess     bool   `json:"portalAccess"`
}

var studentNumberPattern = regexp.MustCompile(`^S-\d{4,6}$`)
var postalPattern = regexp.MustCompile(`^\d{4}$`)
var relations = []string{"mother", "father", "guardian", "other"}

func contains(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

// ageOn is the whole years between birth and day.
func ageOn(birth, day time.Time) int {
	age := day.Year() - birth.Year()
	if day.Month() < birth.Month() || day.Month() == birth.Month() && day.Day() < birth.Day() {
		age--
	}
	return age
}

// validateStudent checks every field of the body and collects the problems (422).
func (c *Ctx) validateStudent(in *studentIn, id int64) error {
	v := c.Fields()
	in.FirstName, in.LastName = strings.TrimSpace(in.FirstName), strings.TrimSpace(in.LastName)
	in.Number, in.Email = strings.TrimSpace(in.Number), strings.TrimSpace(in.Email)
	required := [2]string{"Required.", "Må fylles ut."}
	tooLong := [2]string{"At most 120 characters.", "Høyst 120 tegn."}
	for field, val := range map[string]string{"firstName": in.FirstName, "lastName": in.LastName} {
		if val == "" {
			v.Add(field, required[0], required[1])
		} else if len([]rune(val)) > 120 {
			v.Add(field, tooLong[0], tooLong[1])
		}
	}
	if in.Number != "" {
		if !studentNumberPattern.MatchString(in.Number) {
			v.Add("number", "Use the form S-20417.", "Bruk formen S-20417.")
		} else {
			var other int64
			if err := c.DB.QueryRow(`SELECT id FROM students WHERE number=? AND id<>?`, in.Number, id).Scan(&other); err == nil {
				v.Add("number", "Another student has this number.", "En annen elev har dette nummeret.")
			}
		}
	}
	if in.YearLevel < 8 || in.YearLevel > 13 {
		v.Add("yearLevel", "Choose a year from 8 to 13.", "Velg et trinn fra 8 til 13.")
	}
	if in.GroupID != nil {
		var year int
		err := c.DB.QueryRow(`SELECT year_level FROM groups WHERE id=?`, *in.GroupID).Scan(&year)
		if err != nil {
			v.Add("groupId", "Unknown group.", "Ukjent klasse.")
		} else if year != in.YearLevel {
			v.Add("groupId", "The group belongs to another year.", "Klassen hører til et annet trinn.")
		}
	}
	if !contains(studentStatuses, in.Status) {
		v.Add("status", "Choose a status.", "Velg en status.")
	} else if in.Status == "admitted" {
		// only an accepted application makes a student admitted
		var now string
		_ = c.DB.QueryRow(`SELECT status FROM students WHERE id=?`, id).Scan(&now)
		if now != "admitted" {
			v.Add("status", "A student becomes admitted through an application.", "En elev blir tatt opp gjennom en søknad.")
		}
	}
	birth, errBirth := time.Parse("2006-01-02", in.DateOfBirth)
	enrolled, errEnrolled := time.Parse("2006-01-02", in.EnrolledOn)
	if errBirth != nil {
		v.Add("dateOfBirth", "Use the form YYYY-MM-DD.", "Bruk formen ÅÅÅÅ-MM-DD.")
	}
	if errEnrolled != nil {
		v.Add("enrolledOn", "Use the form YYYY-MM-DD.", "Bruk formen ÅÅÅÅ-MM-DD.")
	}
	if errBirth == nil && errEnrolled == nil {
		if age := ageOn(birth, enrolled); age < 11 || age > 21 {
			v.Add("dateOfBirth", "The student must be 11 to 21 years old on the enrolment date.", "Eleven må være 11 til 21 år på innskrivingsdatoen.")
		}
	}
	if in.LeftOn != nil && *in.LeftOn != "" {
		left, err := time.Parse("2006-01-02", *in.LeftOn)
		if err != nil {
			v.Add("leftOn", "Use the form YYYY-MM-DD.", "Bruk formen ÅÅÅÅ-MM-DD.")
		} else if errEnrolled == nil && left.Before(enrolled) {
			v.Add("leftOn", "Cannot be before the enrolment date.", "Kan ikke være før innskrivingsdatoen.")
		}
	} else {
		in.LeftOn = nil
	}
	if in.Email != "" {
		if _, err := mail.ParseAddress(in.Email); err != nil {
			v.Add("email", "Not an email address.", "Ikke en e-postadresse.")
		}
	}
	if in.PostalCode != "" && !postalPattern.MatchString(in.PostalCode) {
		v.Add("postalCode", "Four digits.", "Fire sifre.")
	}
	if in.BillingCurrency == "" {
		in.BillingCurrency = "NOK"
	}
	if in.BillingCurrency != "NOK" && in.BillingCurrency != "EUR" {
		v.Add("billingCurrency", "Choose NOK or EUR.", "Velg NOK eller EUR.")
	}
	if len(in.Notes) > 4000 || len(in.MedicalNote) > 4000 {
		v.Add("notes", "At most 4,000 characters.", "Høyst 4 000 tegn.")
	}
	c.validateGuardianRows(v, in.Guardians)
	return v.Err()
}

func (c *Ctx) validateGuardianRows(v *klar.Fields, rows []studentGuardian) {
	if len(rows) > 6 {
		v.Add("guardians", "At most 6 guardians.", "Høyst 6 foresatte.")
		return
	}
	primary, billing := 0, 0
	seen := map[int64]bool{}
	for i := range rows {
		g := &rows[i]
		at := fmt.Sprintf("guardians.%d.", i)
		if g.IsPrimary {
			primary++
		}
		if g.IsBilling {
			billing++
		}
		if !contains(relations, g.Relation) {
			v.Add(at+"relation", "Choose a relation.", "Velg en relasjon.")
		}
		g.Email = strings.TrimSpace(g.Email)
		if g.GuardianID != nil {
			var n int
			_ = c.DB.QueryRow(`SELECT count(*) FROM guardians WHERE id=?`, *g.GuardianID).Scan(&n)
			if n == 0 {
				v.Add(at+"guardianId", "Unknown guardian.", "Ukjent foresatt.")
			} else if seen[*g.GuardianID] {
				v.Add(at+"guardianId", "This guardian is already listed.", "Denne foresatte står allerede på listen.")
			}
			seen[*g.GuardianID] = true
			continue
		}
		if strings.TrimSpace(g.FirstName) == "" {
			v.Add(at+"firstName", "Required.", "Må fylles ut.")
		}
		if strings.TrimSpace(g.LastName) == "" {
			v.Add(at+"lastName", "Required.", "Må fylles ut.")
		}
		if g.Email != "" {
			if _, err := mail.ParseAddress(g.Email); err != nil {
				v.Add(at+"email", "Not an email address.", "Ikke en e-postadresse.")
			} else {
				var n int
				_ = c.DB.QueryRow(`SELECT count(*) FROM guardians WHERE lower(email)=lower(?)`, g.Email).Scan(&n)
				if n > 0 {
					v.Add(at+"email", "Another guardian has this email. Pick that guardian instead.", "En annen foresatt har denne e-posten. Velg den foresatte i stedet.")
				}
			}
		}
	}
	if len(rows) > 0 && primary != 1 {
		v.Add("guardians", "Mark exactly one guardian as primary.", "Merk nøyaktig én foresatt som hovedkontakt.")
	} else if len(rows) > 0 && billing != 1 {
		v.Add("guardians", "Mark exactly one guardian for billing.", "Merk nøyaktig én foresatt for faktura.")
	}
}

// saveGuardianRows replaces the student's guardian links, adding inline guardians first.
func (c *Ctx) saveGuardianRows(studentID int64, rows []studentGuardian) error {
	if _, err := c.DB.Exec(`DELETE FROM student_guardians WHERE student_id=?`, studentID); err != nil {
		return err
	}
	for _, g := range rows {
		gid := int64(0)
		if g.GuardianID != nil {
			gid = *g.GuardianID
		} else {
			first, last := strings.TrimSpace(g.FirstName), strings.TrimSpace(g.LastName)
			res, err := c.DB.Exec(`INSERT INTO guardians(first_name,last_name,sort_name,email,phone) VALUES(?,?,?,?,?)`,
				first, last, strings.ToLower(last+" "+first), g.Email, strings.TrimSpace(g.Phone))
			if err != nil {
				return err
			}
			gid, _ = res.LastInsertId()
			if err = c.Audit("guardian.create", "guardian", gid, "Guardian added: "+first+" "+last, nil); err != nil {
				return err
			}
		}
		if _, err := c.DB.Exec(`INSERT INTO student_guardians(student_id,guardian_id,relation,is_primary,is_billing,receives_messages,portal_access) VALUES(?,?,?,?,?,?,?)`,
			studentID, gid, g.Relation, g.IsPrimary, g.IsBilling, g.ReceivesMessages, g.PortalAccess); err != nil {
			return err
		}
	}
	return nil
}

// studentState is the comparable form of a student for the audit diff.
func studentState(db DB, id int64) (map[string]any, error) {
	var number, first, last, dob, status, enrolled, email, phone, address, postal, city, notes, medical, currency string
	var year int
	var group sql.NullInt64
	var left sql.NullString
	err := db.QueryRow(`SELECT number,first_name,last_name,date_of_birth,year_level,group_id,status,enrolled_on,left_on,email,phone,address,postal_code,city,notes,medical_note,billing_currency FROM students WHERE id=?`, id).
		Scan(&number, &first, &last, &dob, &year, &group, &status, &enrolled, &left, &email, &phone, &address, &postal, &city, &notes, &medical, &currency)
	if err != nil {
		return nil, err
	}
	return map[string]any{"number": number, "firstName": first, "lastName": last, "dateOfBirth": dob, "yearLevel": year,
		"groupId": nullInt(group), "status": status, "enrolledOn": enrolled, "leftOn": nullString(left), "email": email, "phone": phone,
		"address": address, "postalCode": postal, "city": city, "notes": notes, "medicalNote": medical, "billingCurrency": currency}, nil
}

func diff(before, after map[string]any) []change {
	var out []change
	for _, k := range []string{"number", "firstName", "lastName", "dateOfBirth", "yearLevel", "groupId", "status", "enrolledOn", "leftOn",
		"email", "phone", "address", "postalCode", "city", "notes", "medicalNote", "billingCurrency"} {
		if fmt.Sprint(before[k]) != fmt.Sprint(after[k]) {
			if k == "medicalNote" {
				out = append(out, change{Field: k, From: "…", To: "…"})
				continue
			}
			out = append(out, change{Field: k, From: before[k], To: after[k]})
		}
	}
	return out
}

// withID points the request's {id} at a record, so a write can answer with the read view.
func (c *Ctx) withID(id int64) *Ctx {
	c.R.SetPathValue("id", strconv.FormatInt(id, 10))
	return c
}

func (s *Server) studentCreate(c *Ctx) (any, error) {
	var in studentIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateStudent(&in, 0); err != nil {
		return nil, err
	}
	if in.Number == "" {
		var err error
		if in.Number, err = freeStudentNumber(c.DB); err != nil {
			return nil, err
		}
	}
	res, err := c.DB.Exec(`INSERT INTO students(number,first_name,last_name,sort_name,date_of_birth,year_level,group_id,status,enrolled_on,left_on,email,phone,address,postal_code,city,notes,medical_note,billing_currency)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		in.Number, in.FirstName, in.LastName, strings.ToLower(in.LastName+" "+in.FirstName), in.DateOfBirth, in.YearLevel, in.GroupID,
		in.Status, in.EnrolledOn, in.LeftOn, in.Email, in.Phone, in.Address, in.PostalCode, in.City, in.Notes, in.MedicalNote, in.BillingCurrency)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.saveGuardianRows(id, in.Guardians); err != nil {
		return nil, err
	}
	if err = c.Audit("student.create", "student", id, "Student added: "+in.FirstName+" "+in.LastName+" ("+in.Number+")", nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return s.studentGet(c.withID(id))
}

func (s *Server) studentUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in studentIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := studentState(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if err = c.validateStudent(&in, id); err != nil {
		return nil, err
	}
	if in.Number == "" {
		in.Number = before["number"].(string)
	}
	res, err := c.DB.Exec(`UPDATE students SET number=?,first_name=?,last_name=?,sort_name=?,date_of_birth=?,year_level=?,group_id=?,status=?,enrolled_on=?,left_on=?,
		email=?,phone=?,address=?,postal_code=?,city=?,notes=?,medical_note=?,billing_currency=?,version=version+1 WHERE id=? AND version=?`,
		in.Number, in.FirstName, in.LastName, strings.ToLower(in.LastName+" "+in.FirstName), in.DateOfBirth, in.YearLevel, in.GroupID,
		in.Status, in.EnrolledOn, in.LeftOn, in.Email, in.Phone, in.Address, in.PostalCode, in.City, in.Notes, in.MedicalNote, in.BillingCurrency, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, err := s.studentGet(c.withID(id))
		if err != nil {
			return nil, err
		}
		p := c.Fail(409, "conflict", "Someone else changed this student. Compare and choose.", "Noen andre har endret eleven. Sammenlign og velg.")
		p.Current = current
		return nil, p
	}
	if err = c.saveGuardianRows(id, in.Guardians); err != nil {
		return nil, err
	}
	after, err := studentState(c.DB, id)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("student.update", "student", id, "Student changed: "+in.FirstName+" "+in.LastName, diff(before, after)); err != nil {
		return nil, err
	}
	return s.studentGet(c.withID(id))
}
