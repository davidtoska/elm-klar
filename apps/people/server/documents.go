package main

import (
	"bytes"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Documents (S18b): contracts, certificates and other papers of a person. A holder of
// documents.manage sees and handles every one; everyone else sees their own that are marked
// for the employee, and adds their own with profile.editOwn. A document a person may not see
// is a 404. A download as another person writes the access log.

const (
	maxDocument     = 5 << 20
	documentBodyCap = 6 << 20
	expiresSoonDays = 60
)

var documentCategories = []string{"contract", "certificate", "identity", "medical", "policy", "other"}

type documentRow struct {
	ID             int64  `json:"id"`
	EmployeeID     int64  `json:"employeeId"`
	EmployeeName   string `json:"employeeName"`
	Category       string `json:"category"`
	Title          string `json:"title"`
	FileName       string `json:"fileName"`
	Mime           string `json:"mime"`
	Size           int    `json:"size"`
	ExpiresOn      string `json:"expiresOn"`
	Expiry         string `json:"expiry"` // "", expired, soon (60 days) or later
	ForEmployee    bool   `json:"forEmployee"`
	LeaveRequestID int64  `json:"leaveRequestId"`
	UploadedBy     string `json:"uploadedBy"`
	UploadedAt     Moment `json:"uploadedAt"`
}

const documentColumns = `x.id,x.employee_id,e.first_name||' '||e.last_name,x.category,x.title,x.file_name,x.mime,x.size,x.expires_on,x.for_employee,COALESCE(x.leave_request_id,0),COALESCE(b.first_name||' '||b.last_name,''),x.uploaded_at`

const documentFrom = `documents x JOIN employees e ON e.id=x.employee_id LEFT JOIN employees b ON b.id=x.uploaded_by`

func scanDocument(row interface{ Scan(...any) error }, today string) (documentRow, error) {
	var d documentRow
	var mine int
	err := row.Scan(&d.ID, &d.EmployeeID, &d.EmployeeName, &d.Category, &d.Title, &d.FileName, &d.Mime, &d.Size, &d.ExpiresOn, &mine, &d.LeaveRequestID, &d.UploadedBy, &d.UploadedAt)
	d.ForEmployee = mine == 1
	switch {
	case d.ExpiresOn == "":
	case d.ExpiresOn < today:
		d.Expiry = "expired"
	case d.ExpiresOn <= dayShift(today, expiresSoonDays):
		d.Expiry = "soon"
	default:
		d.Expiry = "later"
	}
	return d, err
}

func documentList() klar.List {
	return klar.List{
		Columns: documentColumns,
		From:    documentFrom,
		Sorts: map[string]string{
			"uploaded": "x.uploaded_at", "person": byPerson, "category": "x.category",
			"title": "x.title COLLATE NOCASE", "expires": "x.expires_on", "size": "x.size",
		},
		Sort: "uploaded", Desc: true, Key: "x.id",
	}
}

// documentFilters adds category, expiring=<days> and q to a list of documents.
func (q *req) documentFilters(l *klar.List) error {
	l.Where(`x.deleted_at IS NULL`)
	if v := q.param("category"); v != "" {
		marks, args := []string{}, []any{}
		for _, c := range strings.Split(v, ",") {
			if !oneOf(c, documentCategories) {
				return fieldErrors(map[string]string{"category": q.say("Unknown category "+c, "Ukjent kategori "+c)})
			}
			marks, args = append(marks, "?"), append(args, c)
		}
		l.Where(`x.category IN (`+strings.Join(marks, ",")+`)`, args...)
	}
	switch v := q.param("expiry"); v {
	case "":
	case "soon":
		l.Where(`x.expires_on>=? AND x.expires_on<=?`, q.today(), dayShift(q.today(), expiresSoonDays))
	case "expired":
		l.Where(`x.expires_on<>'' AND x.expires_on<?`, q.today())
	default:
		return fieldErrors(map[string]string{"expiry": q.say("expiry must be soon or expired", "expiry må være soon eller expired")})
	}
	l.Search(q.param("q"), `e.first_name||' '||e.last_name||' '||x.title||' '||x.file_name`)
	return nil
}

func (s *Server) listDocuments(q *req, db DB) (any, error) {
	l := documentList()
	if err := q.documentFilters(&l); err != nil {
		return nil, err
	}
	return q.Page(&l, func(rows *sql.Rows) (any, error) { return scanDocument(rows, q.today()) })
}

// employeeDocuments lists one person's documents: all of them for documents.manage, for the
// person those marked for the employee. Anyone else is refused: the person is known to them.
func (s *Server) employeeDocuments(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	if _, err := loadEmployee(db, id); err != nil {
		return nil, err
	}
	l := documentList()
	l.Where(`x.employee_id=?`, id)
	if !q.user.can("documents.manage") {
		if id != q.user.EmployeeID {
			return nil, forbidden()
		}
		l.Where(`x.for_employee=1`)
	}
	if err := q.documentFilters(&l); err != nil {
		return nil, err
	}
	return q.Page(&l, func(rows *sql.Rows) (any, error) { return scanDocument(rows, q.today()) })
}

// loadDocument answers a document the user may see, else a 404 that says nothing more.
func (s *Server) loadDocument(q *req, db DB, id int64) (documentRow, error) {
	d, err := scanDocument(db.QueryRow(`SELECT `+documentColumns+` FROM `+documentFrom+` WHERE x.id=? AND x.deleted_at IS NULL`, id), q.today())
	if errors.Is(err, sql.ErrNoRows) {
		return d, notFound("The document")
	}
	if err != nil {
		return d, err
	}
	if !q.user.can("documents.manage") && (d.EmployeeID != q.user.EmployeeID || !d.ForEmployee) {
		return d, notFound("The document")
	}
	return d, nil
}

func (s *Server) documentContent(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	d, err := s.loadDocument(q, db, id)
	if err != nil {
		return nil, err
	}
	var body []byte
	if err := db.QueryRow(`SELECT content FROM documents WHERE id=?`, id).Scan(&body); err != nil {
		return nil, err
	}
	writeAccessLog(db, q.user.EmployeeID, d.EmployeeID, "documents", q.today())
	return klar.File{Name: d.FileName, Type: d.Mime, Body: body}, nil
}

// documentType names the media type of a file whose extension and first bytes agree, ""
// when they do not or the type is not taken. The type the browser claims is not read.
func documentType(name string, body []byte) string {
	sniffed := http.DetectContentType(body)
	switch strings.ToLower(filepath.Ext(name)) {
	case ".pdf":
		if bytes.HasPrefix(body, []byte("%PDF-")) {
			return "application/pdf"
		}
	case ".png":
		if sniffed == "image/png" {
			return sniffed
		}
	case ".jpg", ".jpeg":
		if sniffed == "image/jpeg" {
			return sniffed
		}
	case ".txt":
		if strings.HasPrefix(sniffed, "text/plain") && utf8.Valid(body) {
			return "text/plain; charset=utf-8"
		}
	}
	return ""
}

func (s *Server) uploadDocument(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	manage, own := q.user.can("documents.manage"), id == q.user.EmployeeID
	if !manage && !(own && q.user.can("profile.editOwn")) {
		return nil, forbidden()
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	var file klar.Part
	form := map[string]string{}
	for _, p := range q.Parts() {
		if p.Name == "file" && p.Filename != "" {
			file = p
		} else {
			form[p.Name] = strings.TrimSpace(string(p.Body))
		}
	}
	fields := map[string]string{}
	category, title, expires := form["category"], form["title"], form["expiresOn"]
	forEmployee := !manage || own || form["forEmployee"] != "false"
	if !oneOf(category, documentCategories) {
		fields["category"] = q.say("Choose a category.", "Velg en kategori.")
	}
	if title == "" {
		title = strings.TrimSuffix(file.Filename, filepath.Ext(file.Filename))
	}
	if utf8.RuneCountInString(title) > 120 {
		fields["title"] = q.say("The title can be at most 120 characters.", "Tittelen kan være på høyst 120 tegn.")
	}
	if expires != "" {
		if _, ok := parseDate(expires); !ok {
			fields["expiresOn"] = q.say("Enter a valid date.", "Skriv inn en gyldig dato.")
		}
	}
	mime := documentType(file.Filename, file.Body)
	switch {
	case file.Filename == "":
		fields["file"] = q.say("Choose a file.", "Velg en fil.")
	case len(file.Body) == 0:
		fields["file"] = q.say("The file is empty.", "Filen er tom.")
	case len(file.Body) > maxDocument:
		fields["file"] = q.say("The file is larger than 5 MB.", "Filen er større enn 5 MB.")
	case mime == "":
		fields["file"] = q.say("Only PDF, PNG, JPEG and text files whose content matches the name are taken.", "Bare PDF-, PNG-, JPEG- og tekstfiler der innholdet stemmer med navnet, tas imot.")
	case utf8.RuneCountInString(file.Filename) > 200:
		fields["file"] = q.say("The file name can be at most 200 characters.", "Filnavnet kan være på høyst 200 tegn.")
	}
	leave, err := q.certificateFor(db, id, category, form["leaveRequestId"], fields)
	if err != nil {
		return nil, err
	}
	if len(fields) > 0 {
		return nil, fieldErrors(fields)
	}
	sum := sha256.Sum256(file.Body)
	now := s.stamp()
	res, err := db.Exec(`INSERT INTO documents(employee_id,category,title,file_name,mime,size,sha256,content,expires_on,for_employee,leave_request_id,uploaded_by,uploaded_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		id, category, title, file.Filename, mime, len(file.Body), hex.EncodeToString(sum[:]), file.Body, expires, boolInt(forEmployee), nullable(leave), q.user.EmployeeID, now)
	if err != nil {
		return nil, err
	}
	docID, _ := res.LastInsertId()
	name := e.FirstName + " " + e.LastName
	if err := q.audit(db, "create", "document", docID, fmt.Sprintf("Added a document (%s) for %s", category, name)); err != nil {
		return nil, err
	}
	if leave != 0 {
		if _, err := db.Exec(`UPDATE leave_requests SET needs_certificate=0,updated_at=? WHERE id=?`, now, leave); err != nil {
			return nil, err
		}
		if err := q.audit(db, "update", "leave", leave, "Received a medical certificate"); err != nil {
			return nil, err
		}
	}
	if err := completeDocumentTasks(db, id, category, q.today(), now, q.user.EmployeeID); err != nil {
		return nil, err
	}
	if !own && forEmployee {
		if err := notify(db, id, "document.added", map[string]any{"title": title}, "document", id, now); err != nil {
			return nil, err
		}
	}
	d, err := s.loadDocument(q, db, docID)
	return created{d}, err
}

// certificateFor reads the sick leave a medical document is attached to, 0 when none is named.
func (q *req) certificateFor(db DB, employee int64, category, raw string, fields map[string]string) (int64, error) {
	if raw == "" {
		return 0, nil
	}
	id, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || count(db, `SELECT COUNT(*) FROM leave_requests WHERE id=? AND employee_id=? AND kind='sick' AND status IN ('pending','approved')`, id, employee) == 0 {
		return 0, notFound("The leave request")
	}
	if category != "medical" {
		fields["category"] = q.say("A certificate for sick leave is a medical document.", "En sykmelding er et medisinsk dokument.")
	}
	return id, nil
}

// deleteDocument hides a document (soft). A sick leave whose only certificate goes needs one again.
func (s *Server) deleteDocument(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	d, err := s.loadDocument(q, db, id)
	if err != nil {
		return nil, err
	}
	now := s.stamp()
	if _, err := db.Exec(`UPDATE documents SET deleted_at=? WHERE id=?`, now, id); err != nil {
		return nil, err
	}
	if d.LeaveRequestID != 0 && !hasCertificate(db, d.LeaveRequestID) {
		if _, err := db.Exec(`UPDATE leave_requests SET needs_certificate=1,updated_at=? WHERE id=?`, now, d.LeaveRequestID); err != nil {
			return nil, err
		}
	}
	return nil, q.audit(db, "delete", "document", id, fmt.Sprintf("Deleted a document (%s) of %s", d.Category, d.EmployeeName))
}

// hasCertificate tells whether a medical document covers the sick leave.
func hasCertificate(db DB, leave int64) bool {
	return count(db, `SELECT COUNT(*) FROM documents WHERE leave_request_id=? AND category='medical' AND deleted_at IS NULL`, leave) > 0
}

// certificateState is what the leave request page shows about the certificate, nil for a
// viewer who may not see the person's documents.
func (s *Server) certificateState(q *req, db DB, l *leaveRequest) (any, error) {
	own := l.EmployeeID == q.user.EmployeeID
	if l.Type != "sick" || (!own && !q.user.can("documents.manage")) {
		return nil, nil
	}
	list, err := queryDocuments(db, q.today(), `x.leave_request_id=? AND x.deleted_at IS NULL ORDER BY x.id`, l.ID)
	if err != nil {
		return nil, err
	}
	attach := l.NeedsCertificate && (l.Status == "approved" || l.Status == "pending") && (q.user.can("documents.manage") || q.user.can("profile.editOwn"))
	return map[string]any{"items": list, "canAttach": attach}, nil
}

func queryDocuments(db DB, today, where string, args ...any) ([]documentRow, error) {
	rows, err := db.Query(`SELECT `+documentColumns+` FROM `+documentFrom+` WHERE `+where, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []documentRow{}
	for rows.Next() {
		d, err := scanDocument(rows, today)
		if err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// hasDocument tells whether the person has a document of the category.
func hasDocument(db DB, employee int64, category string) bool {
	return count(db, `SELECT COUNT(*) FROM documents WHERE employee_id=? AND category=? AND deleted_at IS NULL`, employee, category) > 0
}

// completeDocumentTasks finishes the open checklist tasks that wait for a document of this
// category and lets their runs move on.
func completeDocumentTasks(db DB, employee int64, category, today, now string, by int64) error {
	rows, err := db.Query(`SELECT t.id,t.run_id FROM checklist_tasks t JOIN checklist_runs r ON r.id=t.run_id
		WHERE r.employee_id=? AND r.status='running' AND t.status='open' AND t.kind='document' AND t.param=?`, employee, category)
	if err != nil {
		return err
	}
	var list [][2]int64
	for rows.Next() {
		var t [2]int64
		if err := rows.Scan(&t[0], &t[1]); err != nil {
			rows.Close()
			return err
		}
		list = append(list, t)
	}
	rows.Close()
	for _, t := range list {
		if _, err := db.Exec(`UPDATE checklist_tasks SET status='done',done_by=?,done_at=?,version=version+1 WHERE id=?`, by, now, t[0]); err != nil {
			return err
		}
		if err := advance(db, t[1], today, now, by); err != nil {
			return err
		}
	}
	return nil
}

// documentNotices tells the person and the department's HR partner of a document that
// expires on the day.
func documentNotices(db DB, expires, now string) error {
	rows, err := db.Query(`SELECT x.id,x.employee_id,x.title,x.for_employee,e.first_name||' '||e.last_name,COALESCE(d.hr_partner_id,0)
		FROM documents x JOIN employees e ON e.id=x.employee_id JOIN departments d ON d.id=e.department_id
		WHERE x.expires_on=? AND x.deleted_at IS NULL AND e.status<>'terminated' ORDER BY x.id`, expires)
	if err != nil {
		return err
	}
	type due struct {
		id, employee, partner int64
		title, name           string
		mine                  int
	}
	var list []due
	for rows.Next() {
		var d due
		if err := rows.Scan(&d.id, &d.employee, &d.title, &d.mine, &d.name, &d.partner); err != nil {
			rows.Close()
			return err
		}
		list = append(list, d)
	}
	rows.Close()
	for _, d := range list {
		params := map[string]any{"title": d.title, "name": d.name, "date": expires}
		if d.mine == 1 {
			if err := notify(db, d.employee, "document.expires", params, "document", d.employee, now); err != nil {
				return err
			}
		}
		if d.partner != 0 && d.partner != d.employee {
			if err := notify(db, d.partner, "document.expires", params, "document", d.employee, now); err != nil {
				return err
			}
		}
	}
	return nil
}
