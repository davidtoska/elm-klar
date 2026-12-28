package main

import (
	"fmt"
	"maps"
	"testing"
	"time"
)

// newestNotice is what the bell of a person says first.
func (x *testServer) newestNotice(role string) (kind string, params map[string]any, notice map[string]any) {
	x.t.Helper()
	items := asMap(x.t, x.get(role, "/api/notifications"))["items"].([]any)
	if len(items) == 0 {
		x.t.Fatalf("%s has no notices", role)
	}
	notice = items[0].(map[string]any)
	return notice["kind"].(string), notice["params"].(map[string]any), notice
}

// A notice is a code and the values of its sentence, whatever language the sender reads: the client words
// it in the reader's (Copy.Notices).
func TestNoticesAreCodesAndValues(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	at, d := x.startPostmortem()
	marcus, aisha := x.idOf("Marcus Lindqvist"), x.idOf("Aisha Rahman")
	postmortem := map[string]any{"incident": incidentLabel(int64(d["number"].(float64))), "postmortem": d["title"]}
	with := func(more map[string]any) map[string]any {
		all := maps.Clone(postmortem)
		maps.Copy(all, more)
		return all
	}
	check := func(role, kind, entity string, entityID any, want map[string]any) {
		t.Helper()
		gotKind, params, notice := x.newestNotice(role)
		if gotKind != kind || !maps.Equal(params, want) || notice["entity"] != entity || notice["entityId"] != entityID {
			t.Errorf("%s: %v, want %s %v %s %v", role, notice, kind, want, entity, entityID)
		}
	}
	norwegian := func(as, method, path string, body any, status int) {
		t.Helper()
		expect(t, x.do(req{as: as, method: method, path: path, body: body, lang: "nb"}), status)
	}

	norwegian("engineer", "PUT", at, map[string]any{"body": d["body"], "rootCause": "deploy", "version": 1,
		"actionItems": []any{map[string]any{"title": "Alert on the age", "ownerId": marcus, "due": "2026-12-20", "priority": "high", "status": "open"},
			map[string]any{"title": "My own", "ownerId": aisha, "due": "2026-12-21", "priority": "low", "status": "open"}}}, 200)
	norwegian("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{marcus}}, 200)
	check("lead", "postmortem.review", "postmortem", d["id"], postmortem)

	norwegian("lead", "POST", at+"/comments", map[string]any{"body": "Which queue?\nThe second line stays out."}, 201)
	check("engineer", "postmortem.comment", "postmortem", d["id"], map[string]any{"incident": postmortem["incident"], "by": "Marcus Lindqvist", "text": "Which queue?"})

	norwegian("lead", "POST", at+"/review", map[string]any{"decision": "reject", "comment": "Name the queue."}, 200)
	check("engineer", "postmortem.reviewed", "postmortem", d["id"], with(map[string]any{"by": "Marcus Lindqvist", "decision": "rejected"}))
	norwegian("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{marcus}}, 200)
	norwegian("lead", "POST", at+"/review", map[string]any{"decision": "approve"}, 200)
	check("engineer", "postmortem.reviewed", "postmortem", d["id"], with(map[string]any{"by": "Marcus Lindqvist", "decision": "approved"}))

	if _, err := x.store.db.Exec(`UPDATE postmortem_comments SET resolved=1`); err != nil {
		t.Fatal(err)
	}
	expect(t, x.send("admin", "POST", at+"/publish", map[string]any{}), 200)
	check("lead", "actionItem.assigned", "postmortem", d["id"], map[string]any{"item": "Alert on the age", "due": "2026-12-20"})
	check("engineer", "actionItem.assigned", "postmortem", d["id"], map[string]any{"item": "My own", "due": "2026-12-21"})
	if n := x.scalar(`SELECT COUNT(*) FROM klar_notifications WHERE user_id=? AND kind='postmortem.published' AND params->>'incident'=? AND params->>'postmortem'=?`, aisha, postmortem["incident"], postmortem["postmortem"]); n != 1 {
		t.Errorf("the author was told %d times that it is published", n)
	}
}

// Each change of an override is told with its own code, to those it touches and once.
func TestOverrideNoticesNameTheChange(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	body := map[string]any{"userId": 5, "startsAt": ms(utc(2026, 12, 13, 18, 0)), "endsAt": ms(utc(2026, 12, 14, 6, 0)), "reason": ""}
	w := x.do(req{as: "lead", method: "POST", path: "/api/schedules/1/overrides", body: body, lang: "nb"})
	expect(t, w, 201)
	at := fmt.Sprintf("/api/overrides/%v", asMap(t, w)["id"])
	told := func(change string, to time.Time) {
		t.Helper()
		kind, params, notice := x.newestNotice("engineer")
		want := map[string]any{"schedule": "Payments primary", "by": "Marcus Lindqvist", "change": change, "from": float64(ms(utc(2026, 12, 13, 18, 0))), "to": float64(ms(to))}
		if kind != "oncall.override" || !maps.Equal(params, want) || notice["entity"] != "schedule" || notice["entityId"] != 1.0 {
			t.Errorf("%v, want %v", notice, want)
		}
	}
	told("created", utc(2026, 12, 14, 6, 0))
	body["endsAt"], body["version"] = ms(utc(2026, 12, 14, 4, 0)), 1
	expect(t, x.send("lead", "PUT", at, body), 200)
	told("changed", utc(2026, 12, 14, 4, 0))
	expect(t, x.send("lead", "DELETE", at, nil), 200)
	told("removed", utc(2026, 12, 14, 4, 0))
	if n := x.scalar(`SELECT COUNT(*) FROM klar_notifications WHERE user_id=5 AND kind='oncall.override'`); n != 3 {
		t.Errorf("Jonas was told %d times", n)
	}
}
