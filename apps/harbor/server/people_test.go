package main

import (
	"encoding/csv"
	"encoding/json"
	"net/http/httptest"
	"net/url"
	"strconv"
	"strings"
	"testing"
)

func membershipOf(t *testing.T, s *Store, id string) Record {
	t.Helper()
	return record(t, s, "harbor-membership-"+id)
}

func fieldProblem(t *testing.T, e error, field string) {
	t.Helper()
	p, ok := e.(*Problem)
	if !ok || p.Status != 422 || p.Fields[field] == "" {
		t.Fatalf("want a problem on %s, got %#v", field, e)
	}
}

func TestInviteAndDeactivate(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	invite := func(who string, f map[string]string) (Outcome, error) {
		return s.execute(actor(who), "memberships", "", Command{ID: newID("test"), Action: "create", Fields: f})
	}
	const first = "a first password"
	person := func(more ...string) map[string]string {
		f := fields("name", "Kari  Ås", "email", "Kari@HarborSupply.example", "password", first, "role", "warehouse", "warehouses", "harbor-warehouse-1")
		for i := 0; i < len(more); i += 2 {
			f[more[i]] = more[i+1]
		}
		return f
	}
	// Every refusal lands on its field, several at once.
	_, e := invite("drew", person("email", "nobody", "password", "short"))
	fieldProblem(t, e, "email")
	fieldProblem(t, e, "password")
	_, e = invite("drew", person("email", "MORGAN@harborsupply.example"))
	fieldProblem(t, e, "email")
	_, e = invite("drew", person("role", "system"))
	fieldProblem(t, e, "role")
	_, e = invite("drew", person("role", "customer", "warehouses", ""))
	fieldProblem(t, e, "scope")
	_, e = invite("drew", person("role", "customer", "warehouses", "", "scope", "harbor-supplier-north"))
	fieldProblem(t, e, "scope")
	_, e = invite("drew", person("role", "sales"))
	fieldProblem(t, e, "warehouses")
	_, e = invite("drew", person("role", "sales", "warehouses", "", "limit", "100"))
	fieldProblem(t, e, "limit")
	_, e = invite("morgan", person())
	mustError(t, e, "forbidden")

	out, e := invite("drew", person())
	if e != nil {
		t.Fatal(e)
	}
	r := record(t, s, out.Record)
	if r.Title != "Kari Ås · warehouse" || str(r.Data, "email") != "kari@harborsupply.example" || str(r.Data, "actor") != "kari" {
		t.Fatalf("the record: %q %v", r.Title, r.Data)
	}
	var leaks int
	if e = s.db.QueryRow(`SELECT (SELECT count(*) FROM records WHERE instr(data,?)>0)+(SELECT count(*) FROM klar_audit WHERE instr(detail||summary,?)>0)`, first, first).Scan(&leaks); e != nil || leaks != 0 {
		t.Fatalf("the first password is stored in clear in %d rows (%v)", leaks, e)
	}
	// A second person with the same first name has an id of their own, and an approver without a
	// limit approves nothing.
	out, e = invite("drew", fields("name", "Kari Vik", "email", "kv@harborsupply.example", "password", first, "role", "commercial"))
	if e != nil {
		t.Fatal(e)
	}
	second := record(t, s, out.Record)
	if str(second.Data, "actor") != "kari-2" || num(second.Data, "approvalLimit") != 0 || second.Data["approvalLimit"] == nil {
		t.Fatalf("the second Kari: %v", second.Data)
	}
	if seats, _ := seatsOf(s.db, "harbor", "commercial", 1, nil); len(seats) != 1 {
		t.Fatalf("a new approver has a seat before a limit is set: %v", seats)
	}

	signIn := func() int {
		response := httpCall(t, server.Client(), "POST", server.URL+"/api/v1/session", Object{"email": "kari@harborsupply.example", "password": first, "org": "harbor"})
		defer response.Body.Close()
		return response.StatusCode
	}
	if status := signIn(); status != 200 {
		t.Fatalf("the new person cannot sign in: %d", status)
	}
	// The warehouse list holds from the first command.
	kari := Actor{ID: "kari", Name: "Kari Ås", Role: "warehouse", Org: "harbor"}
	if own := memberWarehouses(s.db, kari); len(own) != 1 || own[0] != "harbor-warehouse-1" {
		t.Fatalf("warehouses: %v", own)
	}
	r = command(t, s, "drew", r, "set-warehouses", fields("warehouses", "", "reason", "Works everywhere"))
	if own := memberWarehouses(s.db, kari); len(own) != 0 {
		t.Fatalf("an empty list is every warehouse: %v", own)
	}

	// Deactivating ends the session that is open now, not only the next sign-in.
	morgan := clientFor(t, server.URL, "morgan", "harbor")
	command(t, s, "drew", membershipOf(t, s, "morgan"), "revoke", fields("reason", "Left the company"))
	response := httpCall(t, morgan, "GET", server.URL+"/api/v1/session", nil)
	response.Body.Close()
	if response.StatusCode != 401 {
		t.Fatalf("a deactivated person's session answers %d", response.StatusCode)
	}
	command(t, s, "drew", r, "revoke", fields("reason", "Ended"))
	if status := signIn(); status != 401 {
		t.Fatalf("a deactivated person signs in: %d", status)
	}
	command(t, s, "drew", record(t, s, r.ID), "restore", fields("reason", "Back again"))
	if status := signIn(); status != 200 {
		t.Fatalf("a reactivated person signs in: %d", status)
	}
}

func TestRoleAndLimitRules(t *testing.T) {
	s, _ := testStore(t)
	run := func(id, action string, f map[string]string) error {
		r := membershipOf(t, s, id)
		_, e := s.execute(actor("drew"), r.Kind, r.ID, Command{ID: newID("test"), Action: action, Revision: r.Revision, Fields: f})
		return e
	}
	limitOf := func(id string) any {
		var v any
		if e := s.db.QueryRow(`SELECT approval_limit FROM memberships WHERE org='harbor' AND actor=?`, id).Scan(&v); e != nil {
			t.Fatal(e)
		}
		return v
	}
	fieldProblem(t, run("drew", "change-role", fields("role", "sales", "reason", "Mine")), "actor")
	fieldProblem(t, run("sam", "set-limit", fields("limit", "100", "reason", "x")), "limit")
	fieldProblem(t, run("noor", "set-limit", fields("limit", "-1", "reason", "x")), "limit")
	fieldProblem(t, run("noor", "set-limit", fields("limit", "a lot", "reason", "x")), "limit")
	fieldProblem(t, run("noor", "set-warehouses", fields("warehouses", "harbor-warehouse-1", "reason", "x")), "warehouses")
	fieldProblem(t, run("sam", "set-warehouses", fields("warehouses", "cove-warehouse-1", "reason", "x")), "warehouses")
	fieldProblem(t, run("noor", "set-limit", fields("limit", "100")), "reason")

	if e := run("noor", "set-limit", fields("limit", noLimit, "reason", "Holiday cover")); e != nil || limitOf("noor") != nil {
		t.Fatalf("no limit: %v %v", e, limitOf("noor"))
	}
	if e := run("noor", "set-limit", fields("limit", "5000000", "reason", "Back to normal")); e != nil || limitOf("noor") != int64(5000000) {
		t.Fatalf("a limit: %v %v", e, limitOf("noor"))
	}
	// A new approving role does not start as an unlimited one, and the old scope does not follow.
	if e := run("sam", "change-role", fields("role", "manager", "scope", "harbor-customer-beacon", "reason", "Promoted")); e != nil {
		t.Fatal(e)
	}
	sam := membershipOf(t, s, "sam")
	if limitOf("sam") != int64(0) || str(sam.Data, "scope") != "" || len(stringsIn(sam.Data, "warehouses")) != 0 || sam.Title != "Sam · manager" {
		t.Fatalf("Sam as manager: %v %q %v", limitOf("sam"), sam.Title, sam.Data)
	}
	// The history says what changed.
	entries, e := auditEntries(s.db, "harbor", sam.ID, 1)
	if e != nil || !strings.Contains(string(entries[0].Detail), `"field":"role","from":"warehouse","to":"manager"`) {
		t.Fatalf("the audit of a changed role: %v %s", e, entries[0].Detail)
	}
}

func TestPermissionsMatrixEndpoint(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	for _, p := range personas {
		client := clientFor(t, server.URL, p.ID, "harbor")
		for _, path := range []string{"permissions", "people/options", "memberships"} {
			response := httpCall(t, client, "GET", server.URL+"/api/v1/scope/harbor/"+p.ID+"/"+path, nil)
			text := bodyText(t, response)
			if (p.Role == "admin") != (response.StatusCode == 200) || (p.Role != "admin" && response.StatusCode != 403) {
				t.Errorf("%s as %s: %d %s", path, p.Role, response.StatusCode, text)
			}
		}
	}
	drew := clientFor(t, server.URL, "drew", "harbor")
	base := server.URL + "/api/v1/scope/harbor/drew/"
	var matrix struct {
		Roles       []string
		Permissions []permissionRow
	}
	if e := json.Unmarshal([]byte(bodyText(t, httpCall(t, drew, "GET", base+"permissions", nil))), &matrix); e != nil {
		t.Fatal(e)
	}
	if len(matrix.Roles) != 12 || contains(matrix.Roles, "system") {
		t.Fatalf("roles: %v", matrix.Roles)
	}
	if want := len(permissions) + len(handWritten); len(matrix.Permissions) != want {
		t.Fatalf("%d permissions of %d", len(matrix.Permissions), want)
	}
	for _, row := range matrix.Permissions {
		if row.Label == "" || contains(row.Roles, "system") {
			t.Fatalf("the row %v", row)
		}
		for _, role := range matrix.Roles {
			if can(Actor{Role: role}, row.Name) != contains(row.Roles, role) {
				t.Fatalf("%s for %s is not what the server does", row.Name, role)
			}
		}
	}
	// The list of people: the ticker is not in it, the scope has its name, search finds an address.
	var people struct {
		Items []personRow
		Total int
	}
	read := func(path string) {
		people.Items = nil
		if e := json.Unmarshal([]byte(bodyText(t, httpCall(t, drew, "GET", base+path, nil))), &people); e != nil {
			t.Fatal(e)
		}
	}
	read("memberships?pageSize=100")
	byID := map[string]personRow{}
	for _, p := range people.Items {
		byID[p.Actor] = p
	}
	if people.Total != len(personas)+1 || byID["riley"].ScopeTitle == "" || len(byID["sam"].Warehouses) != 2 || byID["noor"].Limit == nil || byID["priya"].Limit != nil || !byID["priya"].Approves || byID["kai"].Status != "revoked" || byID["drew"].LastSeen == "" {
		t.Fatalf("%d people: %+v", people.Total, byID)
	}
	read("memberships?q=beaconoffices")
	if people.Total != 1 || people.Items[0].Actor != "riley" {
		t.Fatalf("search by address: %+v", people)
	}
	read("memberships?role=warehouse")
	if people.Total != 2 {
		t.Fatalf("two warehouse workers: %+v", people)
	}
}

func TestAuditListFilters(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	command(t, s, "morgan", record(t, s, "harbor-customer-beacon"), "edit-site", fields("site", "site-12", "contact", "Ada, facilities", "access", "Weekdays 09:00–16:00"))
	command(t, s, "drew", membershipOf(t, s, "noor"), "set-limit", fields("limit", "100", "reason", "Less for now"))
	ellis := clientFor(t, server.URL, "ellis", "harbor")
	type page struct {
		Items []auditRow
		Total int
	}
	get := func(who, path string) (int, string) {
		c := ellis
		if who != "ellis" {
			c = clientFor(t, server.URL, who, "harbor")
		}
		r := httpCall(t, c, "GET", server.URL+"/api/v1/scope/harbor/"+who+"/"+path, nil)
		return r.StatusCode, bodyText(t, r)
	}
	list := func(query string) page {
		var p page
		status, text := get("ellis", "audit?"+query)
		if e := json.Unmarshal([]byte(text), &p); status != 200 || e != nil {
			t.Fatalf("%s: %d %s", query, status, text)
		}
		return p
	}
	all := list("")
	// Nothing in the seeded log happened after now, though orders are dated ahead.
	if now := clock().UTC().Format("2006-01-02"); all.Items[0].At[:10] > now {
		t.Fatalf("the log has an entry of %s", all.Items[0].At)
	}
	today := clock().UTC().Format("2006-01-02")
	for query, holds := range map[string]func(auditRow) bool{
		"actor=morgan":                  func(r auditRow) bool { return r.Actor == "morgan" },
		"kind=memberships":              func(r auditRow) bool { return r.Kind == "memberships" },
		"action=edit-site":              func(r auditRow) bool { return r.Action == "edit-site" },
		"record=harbor-customer-beacon": func(r auditRow) bool { return r.Record == "harbor-customer-beacon" },
		"origin=human&from=" + today:    func(r auditRow) bool { return r.Origin == "human" && r.At >= today },
	} {
		p := list(query)
		if p.Total == 0 || p.Total >= all.Total {
			t.Errorf("%s: %d of %d", query, p.Total, all.Total)
		}
		for _, r := range p.Items {
			if !holds(r) {
				t.Errorf("%s gave %+v", query, r)
			}
		}
	}
	if status, _ := get("ellis", "audit?origin=human&who=x"); status != 422 {
		t.Errorf("an unknown filter: %d", status)
	}

	// What the filters choose from.
	_, text := get("ellis", "audit-filters")
	for _, want := range []string{`"edit-site"`, `"memberships"`, `"Morgan"`} {
		if !strings.Contains(text, want) {
			t.Errorf("the filters lack %s: %s", want, text)
		}
	}
	// One entry has its changes; the administrator, who may not read customers, sees who and when.
	site, limit := list("action=edit-site").Items[0].ID, list("action=set-limit").Items[0].ID
	entry := func(id int64) string { return "audit-entries/" + strconv.FormatInt(id, 10) }
	if status, text := get("ellis", entry(site)); status != 200 || !strings.Contains(text, `"field":"sites.site-12.contact"`) || !strings.Contains(text, `"to":"Ada, facilities"`) || !strings.Contains(text, `"hidden":false`) || strings.Contains(text, `"command"`) {
		t.Errorf("the entry for the auditor: %d %s", status, text)
	}
	if status, text := get("drew", entry(site)); status != 200 || strings.Contains(text, "Ada, facilities") || !strings.Contains(text, `"hidden":true`) {
		t.Errorf("the entry for the administrator: %d %s", status, text)
	}
	if _, text := get("ellis", entry(limit)); !strings.Contains(text, `"approvalLimit","from":75000000,"to":100`) {
		t.Errorf("the changed limit: %s", text)
	}
	for _, path := range []string{"audit", "audit-filters", entry(site), "audit/export.csv"} {
		for _, p := range personas {
			want := 403
			if contains(handWritten["audit.read"], p.Role) {
				want = 200
			}
			if status, _ := get(p.ID, path); status != want {
				t.Errorf("%s as %s: %d", path, p.Role, status)
			}
		}
	}
	// Another organisation's entry does not exist here.
	var foreign int64
	if e := s.db.QueryRow(`SELECT k.id FROM ` + auditFrom + ` WHERE ` + auditOwn + ` AND o.id='cove' LIMIT 1`).Scan(&foreign); e == nil {
		if status, _ := get("ellis", entry(foreign)); status != 404 {
			t.Errorf("Cove's entry: %d", status)
		}
	}
}

func TestAuditExportCsv(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	command(t, s, "morgan", record(t, s, "harbor-customer-beacon"), "edit-site", fields("site", "site-12", "contact", "Ada", "access", "Weekdays 09:00–16:00"))
	ellis := clientFor(t, server.URL, "ellis", "harbor")
	base := server.URL + "/api/v1/scope/harbor/ellis/"
	query := url.Values{"actor": {"morgan"}, "sort": {"at"}, "dir": {"desc"}}.Encode()
	var p struct {
		Items []auditRow
		Total int
	}
	if e := json.Unmarshal([]byte(bodyText(t, httpCall(t, ellis, "GET", base+"audit?"+query, nil))), &p); e != nil {
		t.Fatal(e)
	}
	response := httpCall(t, ellis, "GET", base+"audit/export.csv?"+query, nil)
	if got := response.Header.Get("Content-Type"); got != "text/csv; charset=utf-8" {
		t.Fatalf("content type %q", got)
	}
	rows, e := csv.NewReader(strings.NewReader(strings.TrimPrefix(bodyText(t, response), "\xef\xbb\xbf"))).ReadAll()
	if e != nil {
		t.Fatal(e)
	}
	if p.Total == 0 || len(rows) != p.Total+1 || rows[1][0] != strconv.FormatInt(p.Items[0].ID, 10) || rows[1][2] != "Morgan" {
		t.Fatalf("%d rows for %d entries: %v", len(rows), p.Total, rows[:2])
	}
	// The export is itself in the log.
	if e = json.Unmarshal([]byte(bodyText(t, httpCall(t, ellis, "GET", base+"audit?actor=ellis&action=export.csv", nil))), &p); e != nil || p.Total != 1 {
		t.Fatalf("the export is not in the log: %d %v", p.Total, e)
	}
}
