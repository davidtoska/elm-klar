package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
)

// upload sends a statement as multipart/form-data with the Idempotency-Key the route needs.
func (h *harness) upload(role, path, key string, fields map[string]string, filename string, content []byte, lang string) reply {
	h.t.Helper()
	var body bytes.Buffer
	w := multipart.NewWriter(&body)
	for k, v := range fields {
		_ = w.WriteField(k, v)
	}
	if filename != "" {
		part, _ := w.CreateFormFile("file", filename)
		_, _ = part.Write(content)
	}
	_ = w.Close()
	req := httptest.NewRequest("POST", path, &body)
	req.Header.Set("Content-Type", w.FormDataContentType())
	if key == "" {
		key = fmt.Sprintf("up-%d", atomic.AddInt64(&h.keys, 1))
	}
	if key != "none" {
		req.Header.Set(idempotencyHeader, key)
	}
	if lang != "" {
		req.Header.Set("Accept-Language", lang)
	}
	req.AddCookie(&http.Cookie{Name: sessionCookie, Value: h.as(role)})
	rec := httptest.NewRecorder()
	h.serve(rec, req)
	out := reply{status: rec.Code, header: rec.Header()}
	_ = json.Unmarshal(rec.Body.Bytes(), &out.body)
	return out
}

func (h *harness) sample(variant string) []byte {
	h.t.Helper()
	req := httptest.NewRequest("GET", "/api/bank/sample.csv?variant="+variant, nil)
	req.AddCookie(&http.Cookie{Name: sessionCookie, Value: h.as("accountant")})
	rec := httptest.NewRecorder()
	h.serve(rec, req)
	if rec.Code != 200 || !strings.HasPrefix(rec.Header().Get("Content-Type"), "text/csv") {
		h.t.Fatalf("sample %s: %d %s", variant, rec.Code, rec.Header().Get("Content-Type"))
	}
	return rec.Body.Bytes()
}

func (h *harness) stage(content []byte, name string) reply {
	h.t.Helper()
	r := h.upload("accountant", "/api/bank/imports", "", map[string]string{"bankAccountId": "1"}, name, content, "")
	if r.status != 201 {
		h.t.Fatalf("upload %s: %d %v", name, r.status, r.body)
	}
	return r
}

func (h *harness) commit(id float64) reply {
	return h.send("accountant", "POST", fmt.Sprintf("/api/bank/imports/%d/commit", int64(id)), map[string]any{})
}

func rowsOf(r reply) []map[string]any {
	raw, _ := r.body["rows"].([]any)
	out := make([]map[string]any, len(raw))
	for i, x := range raw {
		out[i], _ = x.(map[string]any)
	}
	return out
}

func TestImportParsesNorwegianCsv(t *testing.T) {
	h := newHarness(t, 25)
	r := h.stage(h.sample("utf8"), "utf8.csv")
	m, _ := r.body["mapping"].(map[string]any)
	if m["separator"] != ";" || m["decimal"] != "comma" || m["dateFormat"] != "dmy" || m["date"] != "Dato" || m["amount"] != "Beløp" || m["text"] != "Tekst" || m["kid"] != "KID" {
		t.Fatalf("mapping guessed: %v", m)
	}
	rows := rowsOf(r)
	if len(rows) < 6 || r.num("errorCount") != 0 || int(r.num("newCount")) != len(rows) {
		t.Fatalf("rows %d, counts %v", len(rows), r.body)
	}
	for _, row := range rows {
		if row["text"] == "Gebyr kontoføring Banken" && row["amount"].(float64) != -35000 {
			t.Errorf("a negative amount with a decimal comma: %v", row)
		}
	}
	before := h.count(`SELECT COUNT(*) FROM bank_transactions`)
	c := h.commit(r.num("id"))
	if c.status != 200 || c.str("status") != "committed" || int(c.num("newCount")) != len(rows) {
		t.Fatalf("commit: %d %v", c.status, c.body)
	}
	if got := h.count(`SELECT COUNT(*) FROM bank_transactions`); got != before+len(rows) {
		t.Fatalf("lines %d, want %d", got, before+len(rows))
	}
	if h.count(`SELECT COUNT(*) FROM bank_transactions WHERE import_id=? AND status='open' AND bank_account_id=1 AND currency='NOK'`, int64(r.num("id"))) != len(rows) {
		t.Fatal("imported lines are not open NOK lines of the account")
	}
}

func TestImportWindows1252(t *testing.T) {
	h := newHarness(t, 25)
	raw := h.sample("cp1252")
	if bytes.Contains(raw, []byte("ø")) {
		t.Fatal("the cp1252 sample is UTF-8")
	}
	r := h.stage(raw, "cp.csv")
	m, _ := r.body["mapping"].(map[string]any)
	if m["encoding"] != "cp1252" || m["in"] != "Inn" || m["out"] != "Ut" || m["date"] != "Bokføringsdato" || m["amount"] != "" {
		t.Fatalf("mapping: %v", m)
	}
	found := false
	for _, row := range rowsOf(r) {
		if row["counterparty"] == "Bjørnsgård Sjømat & Fiskeri AS" && row["amount"].(float64) == 125000 {
			found = true
		}
	}
	if !found || r.num("errorCount") != 0 {
		t.Fatalf("æøå not read right: %v", r.body)
	}
}

func TestImportSkipsPreamble(t *testing.T) {
	h := newHarness(t, 25)
	r := h.stage(h.sample("cp1252"), "cp.csv")
	m, _ := r.body["mapping"].(map[string]any)
	if m["headerRow"].(float64) != 2 {
		t.Fatalf("header row %v", m["headerRow"])
	}
	for _, row := range rowsOf(r) {
		if row["rowNo"].(float64) <= 3 {
			t.Fatalf("a preamble or header line became a row: %v", row)
		}
	}
}

func TestImportFlagsDuplicatesByFingerprint(t *testing.T) {
	h := newHarness(t, 25)
	first := h.stage(h.sample("utf8"), "a.csv")
	h.commit(first.num("id"))
	again := h.stage(h.sample("utf8"), "a.csv")
	if again.num("newCount") != 0 || again.num("duplicateCount") != first.num("rowCount") {
		t.Fatalf("second upload: new %v duplicates %v of %v", again.num("newCount"), again.num("duplicateCount"), first.num("rowCount"))
	}
	for _, row := range rowsOf(again) {
		if row["duplicate"] != true {
			t.Fatalf("not flagged: %v", row)
		}
	}
	before := h.count(`SELECT COUNT(*) FROM bank_transactions`)
	h.commit(again.num("id"))
	if h.count(`SELECT COUNT(*) FROM bank_transactions`) != before {
		t.Fatal("a duplicate was imported")
	}
	// The same lines on another account are not duplicates.
	other := h.upload("accountant", "/api/bank/imports", "", map[string]string{"bankAccountId": "2"}, "a.csv", h.sample("utf8"), "")
	if other.status != 201 || other.num("newCount") != first.num("rowCount") {
		t.Fatalf("other account: %d %v", other.status, other.body)
	}
}

func TestImportKeepsTwoEqualRowsOfOneFile(t *testing.T) {
	h := newHarness(t, 25)
	r := h.stage(h.sample("utf8"), "a.csv")
	h.commit(r.num("id"))
	if n := h.count(`SELECT COUNT(*) FROM bank_transactions WHERE import_id=? AND description LIKE 'Kortkjøp Telenor%'`, int64(r.num("id"))); n != 2 {
		t.Fatalf("two equal card payments kept as %d", n)
	}
	if n := h.count(`SELECT COUNT(DISTINCT fingerprint) FROM bank_transactions WHERE import_id=?`, int64(r.num("id"))); n != int(r.num("rowCount")) {
		t.Fatalf("fingerprints %d of %v rows", n, r.num("rowCount"))
	}
}

func TestImportCommitIsIdempotent(t *testing.T) {
	h := newHarness(t, 25)
	r := h.stage(h.sample("iso"), "iso.csv")
	path := fmt.Sprintf("/api/bank/imports/%d/commit", int64(r.num("id")))
	token := h.as("accountant")
	first := h.call(token, "POST", path, map[string]any{}, "commit-1")
	n := h.count(`SELECT COUNT(*) FROM bank_transactions`)
	again := h.call(token, "POST", path, map[string]any{}, "commit-1")
	if first.status != 200 || again.status != 200 || again.header.Get("Idempotent-Replay") != "true" || again.num("newCount") != first.num("newCount") {
		t.Fatalf("replay: %d %d %v", first.status, again.status, again.header)
	}
	if h.count(`SELECT COUNT(*) FROM bank_transactions`) != n {
		t.Fatal("the replay wrote lines")
	}
	if other := h.call(token, "POST", path, map[string]any{}, "commit-2"); other.status != 409 || other.str("code") != "notStaged" {
		t.Fatalf("a second commit: %d %v", other.status, other.body)
	}
}

func TestImportBadDateIsRowProblem(t *testing.T) {
	h := newHarness(t, 25)
	csv := "Dato;Tekst;Beløp\n01.12.2026;Fine;100,00\n32.13.2026;Bad date;200,00\n03.12.2026;Bad amount;abc\n04.12.2026;Fine too;-50,25\n"
	r := h.stage([]byte(csv), "bad.csv")
	if r.num("errorCount") != 2 || r.num("newCount") != 2 {
		t.Fatalf("counts: %v", r.body)
	}
	var bad map[string]any
	for _, row := range rowsOf(r) {
		if row["text"] == "Bad date" {
			bad = row
		}
	}
	if bad == nil || bad["problemCode"] != "badDate" || !strings.Contains(bad["problem"].(string), "32.13.2026") {
		t.Fatalf("problem on the row: %v", bad)
	}
	if probs, _ := r.body["problems"].([]any); len(probs) != 2 {
		t.Fatalf("problem list: %v", r.body["problems"])
	}
	h.commit(r.num("id"))
	if h.count(`SELECT COUNT(*) FROM bank_transactions WHERE import_id=?`, int64(r.num("id"))) != 2 {
		t.Fatal("a row with a problem was imported")
	}
	if h.count(`SELECT COUNT(*) FROM bank_transactions WHERE import_id=? AND description='Bad date'`, int64(r.num("id"))) != 0 {
		t.Fatal("the bad-date row is in the ledger of the bank")
	}
	nb := h.upload("accountant", "/api/bank/imports", "", map[string]string{"bankAccountId": "1"}, "bad.csv", []byte(csv), "nb")
	if nb.status != 201 {
		t.Fatal(nb.body)
	}
	if p, _ := nb.body["problems"].([]any); len(p) == 0 || !strings.Contains(p[0].(map[string]any)["problem"].(string), "ikke en dato") {
		t.Fatalf("the problem is not in Norwegian: %v", nb.body["problems"])
	}
}

func TestImportMappingIsCorrectedAndRereads(t *testing.T) {
	h := newHarness(t, 25)
	csv := "Dato;Tekst;Beløp;Annet\n2026-12-01;One;1.250,00;x\n2026-12-02;Two;300,00;y\n"
	r := h.stage([]byte(csv), "m.csv")
	if r.num("errorCount") != 0 {
		t.Fatalf("guess: %v", r.body)
	}
	// A wrong choice: day first on an ISO date, and a column the file does not have.
	m, _ := r.body["mapping"].(map[string]any)
	m["dateFormat"] = "dmy"
	path := fmt.Sprintf("/api/bank/imports/%d/mapping", int64(r.num("id")))
	put := h.send("accountant", "PUT", path, m)
	if put.status != 200 || put.num("errorCount") != 2 {
		t.Fatalf("dmy on iso dates: %d %v", put.status, put.body)
	}
	m["dateFormat"] = "iso"
	m["amount"] = "Nope"
	if bad := h.send("accountant", "PUT", path, m); bad.status != 422 || bad.field("amount") == "" {
		t.Fatalf("unknown column: %d %v", bad.status, bad.body)
	}
	m["amount"] = "Beløp"
	if ok := h.send("accountant", "PUT", path, m); ok.status != 200 || ok.num("errorCount") != 0 || ok.num("newCount") != 2 {
		t.Fatalf("corrected: %d %v", ok.status, ok.body)
	}
	if h.send("sales", "PUT", path, m).status != 403 {
		t.Fatal("sales may change a mapping")
	}
	discard := h.send("accountant", "POST", fmt.Sprintf("/api/bank/imports/%d/discard", int64(r.num("id"))), map[string]any{})
	if discard.status != 200 || h.count(`SELECT COUNT(*) FROM bank_import_rows WHERE import_id=?`, int64(r.num("id"))) != 0 {
		t.Fatalf("discard: %d %v", discard.status, discard.body)
	}
	if h.commit(r.num("id")).status != 409 {
		t.Fatal("a discarded import was committed")
	}
}

// ledger-r-2: an import that was left can be read again and finished, and it says what is left of it when
// the same lines came in with another import meanwhile.
func TestWaitingImportIsTakenUpAgain(t *testing.T) {
	h := newHarness(t, 25)
	first := h.stage([]byte("Dato;Tekst;Beløp\n01.12.2026;One;100,00\n02.12.2026;Two;200,00\n"), "left.csv")
	second := h.stage([]byte("Dato;Tekst;Beløp\n01.12.2026;One;100,00\n03.12.2026;Three;300,00\n"), "other.csv")
	path := fmt.Sprintf("/api/bank/imports/%d", int64(first.num("id")))
	if r := h.get("controller", path); r.status != 200 || r.str("status") != "staged" || r.num("newCount") != 2 || len(rowsOf(r)) != 2 {
		t.Fatalf("read again: %d %v", r.status, r.body)
	}
	h.commit(second.num("id"))
	r := h.get("accountant", path)
	if r.num("newCount") != 1 || r.num("duplicateCount") != 1 {
		t.Fatalf("what is left: %v new, %v duplicates", r.num("newCount"), r.num("duplicateCount"))
	}
	if row := rowsOf(r)[0]; row["duplicate"] != true {
		t.Fatalf("the row that came in with the other import: %v", row)
	}
	if done := h.commit(first.num("id")); done.status != 200 || done.num("newCount") != 1 || done.num("duplicateCount") != 1 {
		t.Fatalf("finished: %d %v", done.status, done.body)
	}
}

func TestUploadRoute(t *testing.T) {
	h := newHarness(t, 25)
	file := h.sample("utf8")
	fields := map[string]string{"bankAccountId": "1"}
	if r := h.upload("sales", "/api/bank/imports", "", fields, "a.csv", file, ""); r.status != 403 {
		t.Errorf("sales: %d", r.status)
	}
	if r := h.upload("auditor", "/api/bank/imports", "", fields, "a.csv", file, ""); r.status != 403 {
		t.Errorf("auditor: %d", r.status)
	}
	if r := h.upload("accountant", "/api/bank/imports", "none", fields, "a.csv", file, ""); r.status != 400 || r.str("code") != "idempotencyKeyRequired" {
		t.Errorf("no key: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", "/api/bank/imports", map[string]any{}); r.status != 415 {
		t.Errorf("json to an upload route: %d", r.status)
	}
	if r := h.upload("accountant", "/api/bank/imports", "", fields, "", nil, ""); r.status != 422 || r.field("file") == "" {
		t.Errorf("no file: %d %v", r.status, r.body)
	}
	if r := h.upload("accountant", "/api/bank/imports", "", map[string]string{"bankAccountId": "9"}, "a.csv", file, ""); r.status != 422 || r.field("bankAccountId") == "" {
		t.Errorf("unknown account: %d %v", r.status, r.body)
	}
	if r := h.upload("accountant", "/api/bank/imports", "", fields, "a.csv", []byte("a\x00b\x00c"), ""); r.status != 422 || r.field("file") == "" {
		t.Errorf("binary: %d %v", r.status, r.body)
	}
	if r := h.upload("accountant", "/api/bank/imports", "", fields, "a.csv", []byte("just one line"), "nb"); r.status != 422 || !strings.Contains(r.field("file"), "kolonner") {
		t.Errorf("no columns, nb: %d %v", r.status, r.body)
	}
	if r := h.upload("accountant", "/api/bank/imports", "", fields, "big.csv", bytes.Repeat([]byte("x"), importMaxBytes+(128<<10)), ""); r.status != 413 {
		t.Errorf("over the cap: %d", r.status)
	}
	// One file, one key: the same file again replays and stores once; another file is 422.
	a := h.upload("accountant", "/api/bank/imports", "same-key", fields, "a.csv", file, "")
	n := h.count(`SELECT COUNT(*) FROM bank_imports`)
	b := h.upload("accountant", "/api/bank/imports", "same-key", fields, "a.csv", file, "")
	if a.status != 201 || b.status != 201 || b.header.Get("Idempotent-Replay") != "true" || b.num("id") != a.num("id") || h.count(`SELECT COUNT(*) FROM bank_imports`) != n {
		t.Fatalf("replay: %d %d", a.status, b.status)
	}
	if c := h.upload("accountant", "/api/bank/imports", "same-key", fields, "a.csv", h.sample("iso"), ""); c.status != 422 || c.str("code") != "idempotencyKeyReused" {
		t.Fatalf("another file, same key: %d %v", c.status, c.body)
	}
	if r := h.upload("accountant", "/api/bank/imports", "", fields, "a.csv", file, ""); r.status != 201 {
		t.Fatalf("a new key: %d", r.status)
	}
}

func TestBankAccountsShowTheFourFigures(t *testing.T) {
	h := newHarness(t, 25)
	r := h.get("auditor", "/api/bank/accounts")
	items := r.items()
	if r.status != 200 || len(items) != 3 {
		t.Fatalf("accounts: %d %v", r.status, r.body)
	}
	for _, a := range items {
		for _, f := range []string{"ledgerBalance", "statementBalance", "openSum", "inLedgerNotOnStatement", "openCount", "difference", "reconciles"} {
			if _, ok := a[f]; !ok {
				t.Errorf("%v lacks %s", a["name"], f)
			}
		}
	}
	op := items[0]
	var ledger int64
	_ = h.store.db.QueryRow(`SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE account_id=?`, h.accountID("1920")).Scan(&ledger)
	if int64(op["ledgerBalance"].(float64)) != ledger {
		t.Errorf("ledger balance %v, want %d", op["ledgerBalance"], ledger)
	}
	if int(op["openCount"].(float64)) != h.count(`SELECT COUNT(*) FROM bank_transactions WHERE bank_account_id=1 AND currency='NOK' AND status='open'`) {
		t.Errorf("open count %v", op["openCount"])
	}
	imp := h.stage(h.sample("utf8"), "a.csv")
	h.commit(imp.num("id"))
	after := h.get("auditor", "/api/bank/accounts").items()[0]
	if int(after["openCount"].(float64)) != int(op["openCount"].(float64))+int(imp.num("rowCount")) {
		t.Errorf("open count after import %v", after["openCount"])
	}
	li, _ := after["lastImport"].(map[string]any)
	if li == nil || li["filename"] != "a.csv" || li["by"] == "" {
		t.Errorf("last import %v", after["lastImport"])
	}
	if lines := h.get("auditor", "/api/bank/transactions?account=1&status=open&import="+fmt.Sprint(int64(imp.num("id")))); int(lines.num("total")) != int(imp.num("rowCount")) {
		t.Errorf("the lines of the import: %v", lines.body)
	}
	if r := h.get("auditor", "/api/bank/transactions?status=nope"); r.status != 422 {
		t.Errorf("bad status: %d", r.status)
	}
	var sum int64
	_ = h.store.db.QueryRow(`SELECT COALESCE(SUM(amount),0) FROM bank_transactions WHERE bank_account_id=1 AND currency='NOK'`).Scan(&sum)
	if int64(after["statementBalance"].(float64)) != sum {
		t.Errorf("statement balance %v, want %d", after["statementBalance"], sum)
	}
}
