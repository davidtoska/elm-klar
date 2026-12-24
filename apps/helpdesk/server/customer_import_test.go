package main

import (
	"bytes"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"strings"
	"testing"
	"time"
)

type importAnswer struct {
	ID       int64       `json:"id"`
	FileName string      `json:"fileName"`
	Ready    int         `json:"ready"`
	Rows     []ImportRow `json:"rows"`
}

func (c *client) importFile(name string, content []byte) (int, []byte) {
	c.e.t.Helper()
	c.n++
	var body bytes.Buffer
	w := multipart.NewWriter(&body)
	part, _ := w.CreateFormFile("file", name)
	_, _ = part.Write(content)
	_ = w.Close()
	req, _ := http.NewRequest("POST", c.e.ts.URL+"/api/customer-imports", &body)
	req.Header.Set("Content-Type", w.FormDataContentType())
	req.Header.Set(idempotencyKey, fmt.Sprintf("imp-%p-%d", c, c.n))
	res, err := c.http.Do(req)
	if err != nil {
		c.e.t.Fatal(err)
	}
	defer res.Body.Close()
	out, _ := io.ReadAll(res.Body)
	return res.StatusCode, out
}

func (c *client) checked(content string) importAnswer {
	c.e.t.Helper()
	status, body := c.importFile("new customers.csv", []byte(content))
	if status != 201 {
		c.e.t.Fatalf("import: %d %s", status, body)
	}
	var out importAnswer
	decodeInto(c.e.t, body, &out)
	return out
}

func (e *env) orgName() string {
	e.t.Helper()
	var name string
	if err := e.store.db.QueryRow(`SELECT name FROM organisations WHERE id=1`).Scan(&name); err != nil {
		e.t.Fatal(err)
	}
	return name
}

func TestImportCheck(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead, org := e.lead(), e.orgName()
	var known string
	if err := e.store.db.QueryRow(`SELECT email FROM customers WHERE id=1`).Scan(&known); err != nil {
		t.Fatal(err)
	}
	before := count(t, e, `SELECT COUNT(*) FROM customers`)
	// A Norwegian spreadsheet: byte order mark, semicolons, Norwegian headings, CRLF, an empty line.
	out := lead.checked("\ufeffNavn;E-post;Organisasjon;Språk;Telefon;Rolle\r\n" +
		"Åse Øvrebø;ase@example.test;" + strings.ToUpper(org) + ";norsk;'+47 900 00 000;sjef\r\n" +
		"\r\n" +
		";not-an-address;Nobody AS;tysk;;\r\n" +
		"Known;" + strings.ToUpper(known) + ";" + org + ";;;\r\n" +
		"Twice;ASE@example.test;" + org + ";en;;\r\n")
	if out.Ready != 1 || len(out.Rows) != 4 || out.FileName != "new customers.csv" {
		t.Fatalf("answer: %+v", out)
	}
	if r := out.Rows[0]; r.Line != 2 || r.Phone != "+47 900 00 000" || len(r.Problems) != 0 {
		t.Fatalf("the good row: %+v", r)
	}
	fields := func(r ImportRow) string {
		names := []string{}
		for _, p := range r.Problems {
			names = append(names, p.Field)
		}
		return strings.Join(names, " ")
	}
	if got := fields(out.Rows[1]); got != "name email orgId language" || out.Rows[1].Line != 4 {
		t.Fatalf("the bad row, line %d: %q", out.Rows[1].Line, got)
	}
	if got := fields(out.Rows[2]); got != "email" {
		t.Fatalf("a customer who exists: %q", got)
	}
	if p := out.Rows[3].Problems; len(p) != 1 || !strings.Contains(p[0].Message, "Line 2") {
		t.Fatalf("the same address twice: %+v", p)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM customers`); n != before {
		t.Fatalf("the check made %d customers", n-before)
	}

	// Files that cannot be read at all.
	for name, content := range map[string]string{
		"empty":        "  \n",
		"no heading":   "Ada,ada@example.test\n",
		"only heading": "name,email,organisation\n",
		"not text":     "name,email,organisation\n\xff\xfe\n",
		"quotes":       "name,email,organisation\n\"Ada,ada@example.test,x\n",
		"too many":     "name,email,organisation\n" + strings.Repeat("a,b,c\n", maxImportRows+1),
	} {
		if status, body := lead.importFile("x.csv", []byte(content)); status != 422 || fieldsOf(t, body)["file"] == "" {
			t.Fatalf("%s: %d %s", name, status, body)
		}
	}
	if status, _ := e.agent().importFile("x.csv", []byte("name,email,organisation\nA,a@b.test,"+org+"\n")); status != 403 {
		t.Fatalf("an agent imports: %d", status)
	}
}

// The export's own file is read back: every row is a customer who exists already.
func TestImportReadsTheExport(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	_, csv := lead.do("GET", "/api/customers/export.csv", nil, "")
	out := lead.checked(string(csv))
	if out.Ready != 0 || len(out.Rows) != count(t, e, `SELECT COUNT(*) FROM customers`) {
		t.Fatalf("%d ready of %d", out.Ready, len(out.Rows))
	}
	for _, r := range out.Rows {
		if len(r.Problems) != 1 || r.Problems[0].Field != "email" {
			t.Fatalf("line %d: %+v", r.Line, r.Problems)
		}
	}
}

func TestImportConfirm(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead, org := e.lead(), e.orgName()
	before := count(t, e, `SELECT COUNT(*) FROM customers`)
	out := lead.checked("name,email,organisation,language,notes\n" +
		"Imported One,one@import.test," + org + ",nb,\"Two lines\nof notes\"\n" +
		"Imported Two,two@import.test," + org + ",,\n" +
		"Bad,bad,Nobody,,\n")
	path := fmt.Sprintf("/api/customer-imports/%d/confirm", out.ID)
	// Somebody else cannot confirm it, whatever their role; an agent may not import at all.
	if status, _ := e.admin().write("POST", path, map[string]any{}); status != 404 {
		t.Fatalf("another person's import: %d", status)
	}
	if status, _ := e.agent().write("POST", path, map[string]any{}); status != 403 {
		t.Fatalf("an agent confirms: %d", status)
	}
	// A colleague makes one of the customers between the check and the yes.
	if status, body := lead.write("POST", "/api/customers", map[string]any{"name": "Two", "email": "two@import.test", "orgId": 1, "language": "en"}); status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	status, body := lead.write("POST", path, map[string]any{})
	var done struct{ Created, Skipped int }
	decodeInto(t, body, &done)
	if status != 200 || done.Created != 1 || done.Skipped != 2 {
		t.Fatalf("confirm: %d %s", status, body)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM customers`); n != before+2 {
		t.Fatalf("%d new customers", n-before)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM customers WHERE email='one@import.test' AND language='nb' AND org_id=1 AND notes LIKE 'Two lines%of notes'`); n != 1 {
		t.Fatal("the imported customer is not as in the file")
	}
	if n := count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='customer.create' AND summary='Imported One'`); n != 1 {
		t.Fatal("the imported customer has no audit row")
	}
	if n := count(t, e, `SELECT COUNT(*) FROM customer_imports WHERE id=? AND rows='[]' AND done_at<>''`, out.ID); n != 1 {
		t.Fatal("the draft still holds the rows")
	}
	if status, body = lead.write("POST", path, map[string]any{}); status != 409 || problemCode(t, body) != "alreadyImported" {
		t.Fatalf("twice: %d %s", status, body)
	}
	none := lead.checked("name,email,organisation\nBad,bad,Nobody\n")
	if status, body = lead.write("POST", fmt.Sprintf("/api/customer-imports/%d/confirm", none.ID), map[string]any{}); status != 409 || problemCode(t, body) != "nothingToImport" {
		t.Fatalf("nothing ready: %d %s", status, body)
	}
}

func TestOldImportsAreDropped(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	out := e.lead().checked("name,email,organisation\nLate,late@import.test," + e.orgName() + "\n")
	for _, step := range []struct {
		after time.Duration
		left  int
	}{{importLife, 1}, {importLife + time.Second, 0}} {
		if err := dropOldImports(e.store.db, testNow.Add(step.after)); err != nil {
			t.Fatal(err)
		}
		if n := count(t, e, `SELECT COUNT(*) FROM customer_imports WHERE id=?`, out.ID); n != step.left {
			t.Fatalf("after %s: %d drafts, want %d", step.after, n, step.left)
		}
	}
}
