package main

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

func invPath(ts *testServer, suffix string) string {
	return fmt.Sprintf("/api/tenants/%d/invitations%s", ts.tenantID("nordlys"), suffix)
}

func inviteBody(rows ...[2]any) map[string]any {
	list := []any{}
	for _, r := range rows {
		list = append(list, map[string]any{"email": r[0], "roleId": r[1]})
	}
	return map[string]any{"invitations": list}
}

func (ts *testServer) clockAt(at time.Time) { ts.srv.now = func() time.Time { return at } }

func TestInvitationRowsAllOrNothing(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	invites, audits := ts.count("invitations"), ts.count("klar_audit")
	// Row 2 (position 1) already has an account: the whole request is refused, with the error on its row.
	r := kari.send("POST", invPath(ts, ""), inviteBody([2]any{"ny.en@nordlys.example", 3}, [2]any{"emma@nordlys.example", 3}, [2]any{"ny.tre@nordlys.example", 5}))
	if r.code != 422 {
		t.Fatalf("row with an account: %d %s", r.code, r.body)
	}
	fields := r.obj(t)["fields"].(map[string]any)
	if fields["invitations.1.email"] == nil || len(fields) != 1 {
		t.Errorf("fields: %v", fields)
	}
	if strings.Contains(string(r.body), "Nordlys") {
		t.Error("the refusal names a tenant")
	}
	if ts.count("invitations") != invites || ts.count("klar_audit") != audits {
		t.Fatal("a refused request left rows behind")
	}
	// Every kind of row problem at once.
	r = kari.send("POST", invPath(ts, ""), inviteBody([2]any{"not-an-address", 3}, [2]any{"a@nordlys.example", 99999}, [2]any{"a@nordlys.example", 3}))
	fields = r.obj(t)["fields"].(map[string]any)
	if r.code != 422 || fields["invitations.0.email"] == nil || fields["invitations.1.roleId"] == nil || fields["invitations.2.email"] == nil {
		t.Errorf("several problems: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", invPath(ts, ""), inviteBody()); r.code != 422 || r.obj(t)["fields"].(map[string]any)["invitations"] == nil {
		t.Errorf("no rows: %d %s", r.code, r.body)
	}
	// Fixed: three invitations, three audit rows, a link each, and the list has them as pending.
	r = kari.send("POST", invPath(ts, ""), inviteBody([2]any{"ny.en@nordlys.example", 3}, [2]any{"ny.to@nordlys.example", 3}, [2]any{"Ny.Tre@Nordlys.example", 5}))
	if r.code != 201 {
		t.Fatalf("create: %d %s", r.code, r.body)
	}
	items := r.items(t)
	if len(items) != 3 || items[2]["email"] != "ny.tre@nordlys.example" {
		t.Fatalf("items: %s", r.body)
	}
	for _, it := range items {
		if !strings.HasPrefix(it["acceptLink"].(string), "/invite/") || it["status"] != "pending" {
			t.Errorf("item: %v", it)
		}
	}
	if ts.count("invitations") != invites+3 || ts.count("klar_audit") != audits+3 {
		t.Errorf("rows: %d invitations, %d audit", ts.count("invitations")-invites, ts.count("klar_audit")-audits)
	}
	if got := ts.one(`SELECT COUNT(*) FROM invitations WHERE token_hash IN (?,?)`, items[0]["acceptLink"].(string)[8:], items[1]["acceptLink"].(string)[8:]); got != 0 {
		t.Error("a token was stored in the clear")
	}
	// Already invited, and the list.
	r = kari.send("POST", invPath(ts, ""), inviteBody([2]any{"ny.en@nordlys.example", 3}))
	if r.code != 422 || !strings.Contains(string(r.body), "already invited") {
		t.Errorf("already invited: %d %s", r.code, r.body)
	}
	list := kari.get(invPath(ts, "?status=pending&q=ny.&pageSize=50"))
	if list.code != 200 || len(list.items(t)) != 3 {
		t.Errorf("list: %d %s", list.code, list.body)
	}
	if r := kari.get(invPath(ts, "?status=nope")); r.code != 422 {
		t.Errorf("unknown status: %d", r.code)
	}
	if r := kari.get(invPath(ts, "?sort=nope")); r.code != 422 {
		t.Errorf("unknown sort: %d", r.code)
	}
	if r := kari.get(invPath(ts, "?sort=status&dir=asc")); r.code != 200 {
		t.Errorf("sort status: %d", r.code)
	}
	opt := kari.get(invPath(ts, "/options")).obj(t)
	if opt["seatsLeft"] == nil || opt["roles"] == nil || opt["currency"] != "NOK" {
		t.Errorf("options: %v", opt)
	}
	// Emma may read the list but not invite.
	emma := ts.as("emma@nordlys.example")
	if r := emma.get(invPath(ts, "")); r.code != 200 {
		t.Errorf("member list: %d", r.code)
	}
	if r := emma.send("POST", invPath(ts, ""), inviteBody([2]any{"x@nordlys.example", 5})); r.code != 403 {
		t.Errorf("member invite: %d", r.code)
	}
}

func TestInvitationStates(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	nordlys := ts.tenantID("nordlys")
	pending := ts.one(`SELECT MIN(id) FROM invitations WHERE tenant_id=? AND status='pending'`, nordlys)
	expired := ts.one(`SELECT MIN(id) FROM invitations WHERE tenant_id=? AND status='expired'`, nordlys)
	accepted := ts.one(`SELECT MIN(id) FROM invitations WHERE tenant_id=? AND status='accepted'`, nordlys)
	// Resend: a new link, one more send, a new expiry.
	before := ts.one(`SELECT sent_count FROM invitations WHERE id=?`, pending)
	r := kari.send("POST", invPath(ts, fmt.Sprintf("/%d/resend", pending)), map[string]any{})
	if r.code != 200 || !strings.HasPrefix(r.obj(t)["acceptLink"].(string), "/invite/") || ts.one(`SELECT sent_count FROM invitations WHERE id=?`, pending) != before+1 {
		t.Fatalf("resend: %d %s", r.code, r.body)
	}
	// An expired one becomes pending again.
	if r := kari.send("POST", invPath(ts, fmt.Sprintf("/%d/resend", expired)), map[string]any{}); r.code != 200 || r.obj(t)["status"] != "pending" {
		t.Errorf("resend expired: %d %s", r.code, r.body)
	}
	// Not an accepted one, and not a sixth send.
	if r := kari.send("POST", invPath(ts, fmt.Sprintf("/%d/resend", accepted)), map[string]any{}); r.code != 409 || r.obj(t)["code"] != "invalidTransition" {
		t.Errorf("resend accepted: %d %s", r.code, r.body)
	}
	if _, err := ts.store.db.Exec(`UPDATE invitations SET sent_count=5 WHERE id=?`, pending); err != nil {
		t.Fatal(err)
	}
	if r := kari.send("POST", invPath(ts, fmt.Sprintf("/%d/resend", pending)), map[string]any{}); r.code != 409 || r.obj(t)["code"] != "tooManySends" {
		t.Errorf("sixth send: %d %s", r.code, r.body)
	}
	// Expiry is applied on read: a pending invitation past its date lists as expired.
	if _, err := ts.store.db.Exec(`UPDATE invitations SET expires_at=? WHERE id=?`, stamp(testNow.Add(-time.Hour)), pending); err != nil {
		t.Fatal(err)
	}
	for _, it := range kari.get(invPath(ts, "?status=expired&pageSize=100")).items(t) {
		if int64(it["id"].(float64)) == pending {
			goto found
		}
	}
	t.Error("the lapsed invitation is not listed as expired")
found:
	// Revoke: only a live pending one; another tenant's record is 404.
	live := ts.one(`SELECT MIN(id) FROM invitations WHERE tenant_id=? AND status='pending' AND expires_at>?`, nordlys, stamp(testNow))
	if r := kari.send("DELETE", invPath(ts, fmt.Sprintf("/%d", live)), nil); r.code != 200 || r.obj(t)["status"] != "revoked" {
		t.Errorf("revoke: %d %s", r.code, r.body)
	}
	logged := ts.count("klar_audit")
	if r := kari.send("DELETE", invPath(ts, fmt.Sprintf("/%d", live)), nil); r.code != 200 || r.obj(t)["status"] != "revoked" || ts.count("klar_audit") != logged {
		t.Errorf("revoke twice: %d %s", r.code, r.body)
	}
	if r := kari.send("DELETE", invPath(ts, fmt.Sprintf("/%d", accepted)), nil); r.code != 409 {
		t.Errorf("revoke one that was used: %d", r.code)
	}
	other := ts.one(`SELECT MIN(id) FROM invitations WHERE tenant_id<>?`, nordlys)
	if r := kari.send("DELETE", invPath(ts, fmt.Sprintf("/%d", other)), nil); r.code != 404 {
		t.Errorf("another tenant's invitation: %d", r.code)
	}
}

func TestInvitationRestoreWindow(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	nordlys := ts.tenantID("nordlys")
	revoke := func() int64 {
		id := ts.one(`SELECT MIN(id) FROM invitations WHERE tenant_id=? AND status='pending' AND expires_at>?`, nordlys, stamp(testNow.Add(time.Hour)))
		if r := kari.send("DELETE", invPath(ts, fmt.Sprintf("/%d", id)), nil); r.code != 200 {
			t.Fatalf("revoke: %d %s", r.code, r.body)
		}
		return id
	}
	id := revoke()
	ts.clockAt(testNow.Add(60 * time.Second))
	if r := kari.send("POST", invPath(ts, fmt.Sprintf("/%d/restore", id)), map[string]any{}); r.code != 200 || r.obj(t)["status"] != "pending" {
		t.Fatalf("restore within the window: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", invPath(ts, fmt.Sprintf("/%d/restore", id)), map[string]any{}); r.code != 200 || r.obj(t)["status"] != "pending" {
		t.Errorf("restore twice: %d %s", r.code, r.body)
	}
	// After 61 seconds: 409 cannotRestore.
	ts.clockAt(testNow)
	id = revoke()
	ts.clockAt(testNow.Add(61 * time.Second))
	if r := kari.send("POST", invPath(ts, fmt.Sprintf("/%d/restore", id)), map[string]any{}); r.code != 409 || r.obj(t)["code"] != "cannotRestore" {
		t.Errorf("restore after 61 s: %d %s", r.code, r.body)
	}
	// Another person within the window, and a newer pending invitation for the address.
	ts.clockAt(testNow)
	id = revoke()
	ts.clockAt(testNow.Add(10 * time.Second))
	if r := ts.as("astrid@fjordbase.example").send("POST", invPath(ts, fmt.Sprintf("/%d/restore", id)), map[string]any{}); r.code != 409 {
		t.Errorf("restore by another person: %d", r.code)
	}
	var email string
	if err := ts.store.db.QueryRow(`SELECT email FROM invitations WHERE id=?`, id).Scan(&email); err != nil {
		t.Fatal(err)
	}
	if r := kari.send("POST", invPath(ts, ""), inviteBody([2]any{email, 3})); r.code != 201 {
		t.Fatalf("new invitation for the address: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", invPath(ts, fmt.Sprintf("/%d/restore", id)), map[string]any{}); r.code != 409 || r.obj(t)["code"] != "cannotRestore" {
		t.Errorf("restore with a newer one: %d %s", r.code, r.body)
	}
}

func TestAcceptInvitationStates(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	anon := ts.anon()
	make1 := func(email string) (string, int64) {
		r := kari.send("POST", invPath(ts, ""), inviteBody([2]any{email, 3}))
		if r.code != 201 {
			t.Fatalf("create: %d %s", r.code, r.body)
		}
		it := r.items(t)[0]
		return strings.TrimPrefix(it["acceptLink"].(string), "/invite/"), int64(it["id"].(float64))
	}
	token, id := make1("nina@nordlys.example")
	info := anon.get("/api/invitations/accept/" + token).obj(t)
	if info["state"] != "valid" || info["tenantName"] != "Nordlys Energi AS" || info["roleName"] != "Developer" || info["inviterName"] != "Kari Nordmann" || info["email"] != "nina@nordlys.example" {
		t.Errorf("info: %v", info)
	}
	// An unknown token says only that.
	if got := anon.get("/api/invitations/accept/nope").obj(t); got["state"] != "unknown" || len(got) != 1 {
		t.Errorf("unknown: %v", got)
	}
	if r := anon.send("POST", "/api/invitations/accept/nope", map[string]any{"name": "X", "password": "0123456789"}); r.code != 404 {
		t.Errorf("accept unknown: %d", r.code)
	}
	// Field rules.
	r := anon.send("POST", "/api/invitations/accept/"+token, map[string]any{"name": " ", "password": "short"})
	if f, _ := r.obj(t)["fields"].(map[string]any); r.code != 422 || f["name"] == nil || f["password"] == nil {
		t.Errorf("fields: %d %s", r.code, r.body)
	}
	// An account appears for the address meanwhile: refused, without a tenant's name.
	if _, err := ts.store.db.Exec(`INSERT INTO users(kind,email,name,created_at,role_id,tenant_id) SELECT 'member','nina@nordlys.example','Nina',?,5,tenant_id FROM invitations WHERE id=?`, stamp(testNow), id); err != nil {
		t.Fatal(err)
	}
	r = anon.send("POST", "/api/invitations/accept/"+token, map[string]any{"name": "Nina", "password": "0123456789"})
	if r.code != 409 || r.obj(t)["code"] != "accountExists" || strings.Contains(string(r.body), "Nordlys") {
		t.Errorf("account meanwhile: %d %s", r.code, r.body)
	}
	if _, err := ts.store.db.Exec(`DELETE FROM users WHERE email='nina@nordlys.example'`); err != nil {
		t.Fatal(err)
	}
	// The accept: a member, a session, two audit rows (the accept, and the auth.login of
	// klar's SignIn); the second try is 409 invitationUsed.
	users, audits := ts.count("users"), ts.count("klar_audit")
	r = anon.send("POST", "/api/invitations/accept/"+token, map[string]any{"name": "Nina Vik", "password": "0123456789"})
	if r.code != 201 {
		t.Fatalf("accept: %d %s", r.code, r.body)
	}
	got := r.obj(t)
	if got["scope"] != "member" || got["user"].(map[string]any)["name"] != "Nina Vik" || ts.count("users") != users+1 || ts.count("klar_audit") != audits+2 {
		t.Errorf("accepted: %s", r.body)
	}
	if s := anon.get("/api/session"); s.code != 200 {
		t.Errorf("signed in after accept: %d", s.code)
	}
	if ts.one(`SELECT COUNT(*) FROM invitations WHERE id=? AND status='accepted' AND accepted_at IS NOT NULL`, id) != 1 {
		t.Error("the invitation is not marked accepted")
	}
	if r := ts.anon().send("POST", "/api/invitations/accept/"+token, map[string]any{"name": "Nina Vik", "password": "0123456789"}); r.code != 409 || r.obj(t)["code"] != "invitationUsed" {
		t.Errorf("second accept: %d %s", r.code, r.body)
	}
	if got := ts.anon().get("/api/invitations/accept/" + token).obj(t); got["state"] != "accepted" || got["inviterName"] != "Kari Nordmann" {
		t.Errorf("used: %v", got)
	}
	// Revoked and expired.
	token2, id2 := make1("rune@nordlys.example")
	if r := kari.send("DELETE", invPath(ts, fmt.Sprintf("/%d", id2)), nil); r.code != 200 {
		t.Fatalf("revoke: %d", r.code)
	}
	if got := ts.anon().get("/api/invitations/accept/" + token2).obj(t); got["state"] != "revoked" {
		t.Errorf("revoked: %v", got)
	}
	if r := ts.anon().send("POST", "/api/invitations/accept/"+token2, map[string]any{"name": "Rune", "password": "0123456789"}); r.code != 409 || r.obj(t)["code"] != "invitationRevoked" {
		t.Errorf("accept revoked: %d %s", r.code, r.body)
	}
	token3, _ := make1("siri@nordlys.example")
	ts.clockAt(testNow.Add(8 * 24 * time.Hour))
	if got := ts.anon().get("/api/invitations/accept/" + token3).obj(t); got["state"] != "expired" {
		t.Errorf("expired: %v", got)
	}
	if r := ts.anon().send("POST", "/api/invitations/accept/"+token3, map[string]any{"name": "Siri", "password": "0123456789"}); r.code != 409 || r.obj(t)["code"] != "invitationExpired" {
		t.Errorf("accept expired: %d %s", r.code, r.body)
	}
}
