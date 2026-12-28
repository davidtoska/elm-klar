package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"strings"
	"testing"
)

// upload sends a file and its fields the way the browser does.
func (c *client) upload(path, fileName string, content []byte, fields map[string]string) reply {
	c.t.Helper()
	var buf bytes.Buffer
	w := multipart.NewWriter(&buf)
	for k, v := range fields {
		_ = w.WriteField(k, v)
	}
	if fileName != "" {
		part, _ := w.CreateFormFile("file", fileName)
		_, _ = part.Write(content)
	}
	_ = w.Close()
	r, _ := http.NewRequest("POST", c.base+path, &buf)
	r.Header.Set("Content-Type", w.FormDataContentType())
	r.Header.Set(idempotencyHeader, fmt.Sprintf("up-%d", keyCounter.Add(1)))
	r.AddCookie(c.cookie)
	resp, err := http.DefaultClient.Do(r)
	if err != nil {
		c.t.Fatal(err)
	}
	defer resp.Body.Close()
	out := reply{status: resp.StatusCode, header: resp.Header}
	out.raw, _ = io.ReadAll(resp.Body)
	_ = json.Unmarshal(out.raw, &out.body)
	return out
}

func docID(r reply) int64 { return int64(r.body["id"].(float64)) }

var pdf = []byte("%PDF-1.4\na small file\n%%EOF")

func TestUploadCapAndType(t *testing.T) {
	s, r := setup(t)
	const path = "/api/employees/20/documents"
	before := count(s.db, `SELECT COUNT(*) FROM documents`)
	ok := map[string]string{"category": "certificate", "title": "C"}
	big := append([]byte("%PDF-1.4\n"), bytes.Repeat([]byte("a"), 5<<20)...)
	if got := r.employee.upload(path, "big.pdf", big, ok); got.status != 422 || fieldOf(got, "file") == "" {
		t.Fatalf("a file just over 5 MiB: %d %.200s", got.status, got.raw)
	}
	if got := r.employee.upload(path, "huge.pdf", append(big, bytes.Repeat([]byte("a"), 1<<20)...), ok); got.status != 413 {
		t.Fatalf("a file of 6 MiB: %d %.200s", got.status, got.raw)
	}
	for _, bad := range []struct {
		name string
		body []byte
	}{{"page.html", []byte("<html><script>x</script>")}, {"fake.pdf", []byte("<html><script>x</script>")}, {"fake.png", pdf}, {"empty.pdf", nil}, {"run.exe", []byte("MZ")}} {
		if got := r.employee.upload(path, bad.name, bad.body, ok); got.status != 422 || fieldOf(got, "file") == "" {
			t.Fatalf("%s: %d %.200s", bad.name, got.status, got.raw)
		}
	}
	if got := r.employee.upload(path, "", nil, map[string]string{"category": "x", "expiresOn": "tomorrow"}); got.status != 422 || fieldOf(got, "file") == "" || fieldOf(got, "category") == "" || fieldOf(got, "expiresOn") == "" {
		t.Fatalf("an empty form: %d %s", got.status, got.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM documents`); n != before {
		t.Fatalf("a refused upload left %d rows", n-before)
	}
	got := r.employee.upload(path, "first.pdf", pdf, map[string]string{"category": "certificate", "expiresOn": "2027-01-15"})
	if got.status != 201 || got.body["title"] != "first" || got.body["mime"] != "application/pdf" || got.body["expiry"] != "soon" {
		t.Fatalf("a good file: %d %s", got.status, got.raw)
	}
	file := r.employee.get(fmt.Sprintf("/api/documents/%d/content", docID(got)))
	if file.status != 200 || !bytes.Equal(file.raw, pdf) || !strings.HasPrefix(file.header.Get("Content-Disposition"), "attachment") || file.header.Get("X-Content-Type-Options") != "nosniff" {
		t.Fatalf("the download: %d %v", file.status, file.header)
	}
}

func TestDocumentScopes(t *testing.T) {
	s, r := setup(t)
	admin := signIn(t, r.hr.base, "admin@people.example", "people-admin-1")
	auditor := signIn(t, r.hr.base, "auditor@people.example", "people-auditor-1")
	payroll := signIn(t, r.hr.base, "payroll@people.example", "people-payroll-1")
	// The whole list is for documents.manage.
	for name, c := range map[string]*client{"employee": r.employee, "manager": r.manager, "auditor": auditor, "payroll": payroll} {
		if got := c.get("/api/documents"); got.status != 403 {
			t.Fatalf("%s lists every document: %d", name, got.status)
		}
		if got := c.write("DELETE", "/api/documents/1", nil); got.status != 403 {
			t.Fatalf("%s deletes: %d", name, got.status)
		}
	}
	for name, c := range map[string]*client{"hr": r.hr, "admin": admin} {
		if got := c.get("/api/documents"); got.status != 200 || got.body["total"].(float64) < 25 {
			t.Fatalf("%s: %d %.200s", name, got.status, got.raw)
		}
	}
	// Maja sees her own, without the one HR kept for itself; her manager sees none.
	mine := r.employee.get("/api/employees/20/documents")
	all := r.hr.get("/api/employees/20/documents")
	if mine.status != 200 || all.body["total"].(float64) != mine.body["total"].(float64)+1 {
		t.Fatalf("own %v, hr %v", mine.body["total"], all.body["total"])
	}
	if got := r.manager.get("/api/employees/20/documents"); got.status != 403 {
		t.Fatalf("the manager lists a report's documents: %d", got.status)
	}
	hidden := int64(count(s.db, `SELECT id FROM documents WHERE employee_id=20 AND for_employee=0`))
	contract := int64(count(s.db, `SELECT id FROM documents WHERE employee_id=20 AND category='contract'`))
	for _, c := range []*client{r.employee, r.manager, auditor, payroll} {
		if got := c.get(fmt.Sprintf("/api/documents/%d/content", hidden)); got.status != 404 {
			t.Fatalf("the hidden document: %d", got.status)
		}
	}
	for _, c := range []*client{r.manager, auditor, payroll} {
		if got := c.get(fmt.Sprintf("/api/documents/%d/content", contract)); got.status != 404 {
			t.Fatalf("a stranger reads the contract: %d", got.status)
		}
	}
	// The seeded contract is readable text with the person's name and start date.
	text := string(r.employee.get(fmt.Sprintf("/api/documents/%d/content", contract)).raw)
	if hired := queryString(t, s.db, `SELECT hire_date FROM employees WHERE id=20`); !strings.Contains(text, "Maja Lunde") || !strings.Contains(text, hired) {
		t.Fatalf("the contract: %s", text)
	}
	// Uploads: one's own with profile.editOwn, anyone's with documents.manage.
	form := map[string]string{"category": "other", "forEmployee": "false"}
	if got := r.manager.upload("/api/employees/20/documents", "a.pdf", pdf, form); got.status != 403 {
		t.Fatalf("the manager uploads to a report: %d", got.status)
	}
	if got := auditor.upload("/api/employees/25/documents", "a.pdf", pdf, form); got.status != 403 {
		t.Fatalf("the read-only auditor uploads: %d", got.status)
	}
	if got := r.employee.upload("/api/employees/20/documents", "a.pdf", pdf, form); got.status != 201 || got.body["forEmployee"] != true {
		t.Fatalf("one's own is always visible to oneself: %d %s", got.status, got.raw)
	}
	kept := r.hr.upload("/api/employees/20/documents", "b.pdf", pdf, form)
	if kept.status != 201 || r.employee.get(fmt.Sprintf("/api/documents/%d/content", docID(kept))).status != 404 {
		t.Fatalf("HR's own file: %d", kept.status)
	}
	if got := r.hr.write("DELETE", fmt.Sprintf("/api/documents/%d", docID(kept)), nil); got.status != 204 {
		t.Fatalf("delete: %d %s", got.status, got.raw)
	}
	if got := r.hr.get(fmt.Sprintf("/api/documents/%d/content", docID(kept))); got.status != 404 {
		t.Fatalf("a deleted document answers %d", got.status)
	}
	// An empty file is told apart from no file.
	if got := r.employee.upload("/api/employees/20/documents", "a.pdf", nil, form); got.status != 422 || fieldOf(got, "file") != "The file is empty." {
		t.Fatalf("an empty file: %d %s", got.status, got.raw)
	}
	// Search: HR finds a document by its title, a stranger does not.
	found := func(c *client) int { return len(c.get("/api/search?q=reference+check").body["documents"].([]any)) }
	if found(r.hr) == 0 || found(r.employee) != 0 || found(r.manager) != 0 {
		t.Fatalf("search: hr %d, employee %d, manager %d", found(r.hr), found(r.employee), found(r.manager))
	}
}

func TestMedicalClearsCertificateFlag(t *testing.T) {
	s, r := setup(t)
	if _, err := s.db.Exec(`INSERT INTO leave_requests(employee_id,kind,start_date,end_date,days,status,reason,created_at,amount_c,needs_certificate,updated_at) VALUES(20,'sick','2026-11-16','2026-11-24',7,'approved','','2026-11-16T07:00:00Z',700,1,'2026-11-16T07:00:00Z')`); err != nil {
		t.Fatal(err)
	}
	id := count(s.db, `SELECT MAX(id) FROM leave_requests`)
	path := fmt.Sprintf("/api/leave/requests/%d", id)
	flag := func() int { return count(s.db, `SELECT needs_certificate FROM leave_requests WHERE id=?`, id) }
	got := r.employee.get(path)
	if c, _ := got.body["certificate"].(map[string]any); c == nil || c["canAttach"] != true {
		t.Fatalf("the certificate block: %s", got.raw)
	}
	// The manager sees the request, not the certificate.
	if got := r.manager.get(path); got.status != 200 || got.body["certificate"] != nil {
		t.Fatalf("the manager: %d %v", got.status, got.body["certificate"])
	}
	form := map[string]string{"category": "contract", "leaveRequestId": fmt.Sprint(id)}
	if got := r.employee.upload("/api/employees/20/documents", "note.pdf", pdf, form); got.status != 422 || flag() != 1 {
		t.Fatalf("a contract is no certificate: %d", got.status)
	}
	form["category"] = "medical"
	if got := r.manager.upload("/api/employees/21/documents", "note.pdf", pdf, form); got.status != 404 {
		t.Fatalf("another person's leave: %d", got.status)
	}
	doc := r.employee.upload("/api/employees/20/documents", "note.pdf", pdf, form)
	if doc.status != 201 || flag() != 0 {
		t.Fatalf("attach: %d, flag %d", doc.status, flag())
	}
	after := r.employee.get(path).body["certificate"].(map[string]any)
	if len(after["items"].([]any)) != 1 || after["canAttach"] != false {
		t.Fatalf("after: %v", after)
	}
	if got := r.hr.write("DELETE", fmt.Sprintf("/api/documents/%d", docID(doc)), nil); got.status != 204 || flag() != 1 {
		t.Fatalf("delete the certificate: %d, flag %d", got.status, flag())
	}
}

func TestDownloadWritesAccessLog(t *testing.T) {
	s, r := setup(t)
	id := count(s.db, `SELECT id FROM documents WHERE employee_id=20 AND category='contract'`)
	rows := func() int {
		return count(s.db, `SELECT COUNT(*) FROM access_log WHERE viewer_id=23 AND employee_id=20 AND grp='documents'`)
	}
	before := count(s.db, `SELECT COUNT(*) FROM access_log`)
	r.employee.get(fmt.Sprintf("/api/documents/%d/content", id)) // one's own is not logged
	if n := count(s.db, `SELECT COUNT(*) FROM access_log`); n != before {
		t.Fatalf("an own download wrote %d rows", n-before)
	}
	r.hr.get(fmt.Sprintf("/api/documents/%d/content", id))
	r.hr.get(fmt.Sprintf("/api/documents/%d/content", id))
	if rows() != 1 {
		t.Fatalf("%d rows for one viewer and day", rows())
	}
	if got := r.employee.get("/api/employees/20/access-log"); !strings.Contains(string(got.raw), `"documents"`) {
		t.Fatalf("the person does not see it: %s", got.raw)
	}
}

func TestDocumentTaskCompletesOnUpload(t *testing.T) {
	s, r := setup(t)
	nh := signIn(t, r.hr.base, "newhire@people.example", "people-newhire-1")
	if _, err := s.db.Exec(`UPDATE documents SET deleted_at='x' WHERE employee_id=27`); err != nil {
		t.Fatal(err)
	}
	if _, err := s.db.Exec(`UPDATE checklist_tasks SET status='open',done_at='',done_by=0 WHERE item_id='contract' AND run_id IN (SELECT id FROM checklist_runs WHERE employee_id=27)`); err != nil {
		t.Fatal(err)
	}
	run := runFor(t, r.hr, "Sofie", "onboarding")
	task := taskOf(detail(t, nh, run["id"]), "contract")
	if task["kind"] != "document" || task["param"] != "contract" {
		t.Fatalf("the contract task: %v", task)
	}
	id := int64(task["id"].(float64))
	if got := nh.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/done", id), map[string]any{}); got.status != 409 || got.body["code"] != "completesItself" {
		t.Fatalf("ticked by hand: %d", got.status)
	}
	if got := nh.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/skip", id), map[string]any{"note": "x"}); got.status != 403 {
		t.Fatalf("skipped by the employee: %d", got.status)
	}
	nh.upload("/api/employees/27/documents", "other.pdf", pdf, map[string]string{"category": "identity"})
	if taskOf(detail(t, nh, run["id"]), "contract")["status"] != "open" {
		t.Fatal("a document of another category completed the task")
	}
	if got := nh.upload("/api/employees/27/documents", "contract.pdf", pdf, map[string]string{"category": "contract"}); got.status != 201 {
		t.Fatalf("upload: %d %s", got.status, got.raw)
	}
	done := taskOf(detail(t, nh, run["id"]), "contract")
	if done["status"] != "done" || done["doneByName"] != "Sofie Dahl" {
		t.Fatalf("after the upload: %v", done)
	}
}

// A document that expires in 30 days is told to the person and the HR partner once.
func TestDocumentExpiryNotice(t *testing.T) {
	s, _ := setup(t)
	atDate(s, "2026-12-11") // the certificate of Maja (20) expires on 10 January 2027
	s.ensureRolled()
	n := func(id int) int {
		return count(s.db, `SELECT COUNT(*) FROM `+allNotices+` WHERE employee_id=? AND kind='document.expires'`, id)
	}
	if n(20) != 1 {
		t.Fatalf("Maja has %d notices", n(20))
	}
	atDate(s, "2026-12-12")
	s.ensureRolled()
	if n(20) != 1 {
		t.Fatalf("a second day repeats the notice: %d", n(20))
	}
}
