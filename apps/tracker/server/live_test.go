package main

import (
	"fmt"
	"io"
	"math/rand/v2"
	"testing"
	"time"
)

// simulate runs n steps, one transaction each, ten seconds apart on the server's clock.
func (a *app) simulate(n int, seed uint64) {
	a.t.Helper()
	rng := rand.New(rand.NewPCG(seed, 3))
	base := a.srv().now()
	for i := 0; i < n; i++ {
		tx, err := a.store.db.Begin()
		if err != nil {
			a.t.Fatal(err)
		}
		if err = simulateStep(tx, base.Add(time.Duration(i)*10*time.Second), rng); err != nil {
			_ = tx.Rollback()
			a.t.Fatalf("step %d: %v", i, err)
		}
		if err = tx.Commit(); err != nil {
			a.t.Fatal(err)
		}
	}
}

func (a *app) userID(email string) int64 {
	a.t.Helper()
	return int64(a.count(`SELECT id FROM users WHERE email=?`, email))
}

var liveInvariants = map[string]string{
	"status outside its workflow":    `SELECT count(*) FROM issues i WHERE NOT EXISTS(SELECT 1 FROM workflow_statuses w WHERE w.project=i.project AND w.key=i.status)`,
	"two active sprints":             `SELECT count(*) FROM (SELECT project FROM sprints WHERE state='active' GROUP BY project HAVING count(*)>1)`,
	"comment_count off":              `SELECT count(*) FROM issues i WHERE comment_count<>(SELECT count(*) FROM comments c WHERE c.issue=i.id)`,
	"version without activity":       `SELECT count(*) FROM issues i WHERE EXISTS(SELECT 1 FROM activity a WHERE a.issue=i.id AND a.version_after>0) AND version<>(SELECT max(version_after) FROM activity a WHERE a.issue=i.id)`,
	"closed epic with open children": `SELECT count(*) FROM issues e JOIN workflow_statuses we ON we.project=e.project AND we.key=e.status WHERE e.type='epic' AND we.category='done' AND EXISTS(SELECT 1 FROM issues c JOIN workflow_statuses wc ON wc.project=c.project AND wc.key=c.status WHERE c.parent=e.id AND c.deleted_at='' AND wc.category<>'done')`,
}

func TestSimulateKeepsInvariants(t *testing.T) {
	a := newApp(t, 330)
	before := map[string]int{}
	for name, q := range liveInvariants {
		before[name] = a.count(q)
	}
	rows, err := a.store.db.Query(`SELECT project,key,wip_limit FROM workflow_statuses WHERE wip_limit IS NOT NULL`)
	if err != nil {
		t.Fatal(err)
	}
	type limited struct {
		project    int64
		key        string
		limit, was int
	}
	var list []limited
	for rows.Next() {
		var l limited
		if err = rows.Scan(&l.project, &l.key, &l.limit); err != nil {
			t.Fatal(err)
		}
		list = append(list, l)
	}
	rows.Close()
	for i := range list {
		list[i].was = wipCount(a.store.db, list[i].project, list[i].key)
	}
	audits := a.count(`SELECT count(*) FROM klar_audit`)
	a.simulate(300, 1)
	for name, q := range liveInvariants {
		if got := a.count(q); got > before[name] {
			t.Errorf("%s: %d after, %d before", name, got, before[name])
		}
	}
	for _, l := range list {
		if now := wipCount(a.store.db, l.project, l.key); now > max(l.limit, l.was) {
			t.Errorf("%d/%s holds %d, limit %d, was %d", l.project, l.key, now, l.limit, l.was)
		}
	}
	if made := a.count(`SELECT count(*) FROM klar_audit WHERE idempotency_key LIKE 'sim-%' AND user_id IS NULL AND user_name='System'`); made < 100 || a.count(`SELECT count(*) FROM klar_audit`) < audits+made {
		t.Errorf("only %d simulated audit rows after 300 steps", made)
	}
	if a.count(`SELECT count(*) FROM issues WHERE triaged_at='' AND id IN (SELECT entity_id FROM klar_audit WHERE idempotency_key LIKE 'sim-%' AND action='create')`) == 0 &&
		a.count(`SELECT count(*) FROM klar_audit WHERE action='create' AND idempotency_key LIKE 'sim-%'`) == 0 {
		t.Error("no customer request was written")
	}
	// Mia's bell rises by at most three in 60 steps (at most one in 90 seconds, so one on a fixed clock too).
	mia := a.userID("mia@northwind.test")
	was := unreadItems(a.store.db, mia)
	a.simulate(60, 2)
	if rise := unreadItems(a.store.db, mia) - was; rise > 3 {
		t.Errorf("Mia's unread count rose by %d in 60 steps", rise)
	}
}

func TestSimulateSparesFixtures(t *testing.T) {
	a := newApp(t, 330)
	fixtures := `SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE ` + fixtureWhere
	state := func() string {
		rows, err := a.store.db.Query(`SELECT i.id,i.version,i.status,COALESCE(i.assignee,0),i.comment_count FROM issues i JOIN projects p ON p.id=i.project WHERE ` + fixtureWhere + ` OR (p.key='WEB' AND i.status='review') ORDER BY i.id`)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		out := ""
		for rows.Next() {
			var id, v, as, cc int64
			var st string
			if err = rows.Scan(&id, &v, &st, &as, &cc); err != nil {
				t.Fatal(err)
			}
			out += fmt.Sprintln(id, v, st, as, cc)
		}
		return out
	}
	if a.count(`SELECT count(*) FROM (`+fixtures+`)`) < 20 {
		t.Fatal("the small seed has no fixtures")
	}
	before := state()
	a.simulate(300, 7)
	if after := state(); after != before {
		t.Errorf("a fixture or a review card changed:\n%s\nafter:\n%s", before, after)
	}
	// An issue a real session changed a moment ago is left alone.
	a2 := newApp(t, 330)
	now := a2.srv().now()
	if _, err := a2.store.db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,idempotency_key) SELECT ?,NULL,'Test','update','issue',id,'real','real-key' FROM issues`, stamp(now)); err != nil {
		t.Fatal(err)
	}
	last := a2.count(`SELECT max(id) FROM issues`)
	versions := a2.count(`SELECT sum(version) FROM issues`)
	a2.simulate(50, 9) // 50 steps of ten seconds: inside the ten minutes
	if got := a2.count(`SELECT sum(version) FROM issues WHERE id<=?`, last); got != versions {
		t.Errorf("issues changed by a real session were touched: version sum %d, was %d", got, versions)
	}
}

func TestChangesSince(t *testing.T) {
	a := newApp(t, 100)
	mia := a.member()
	first := a.get(mia, "/api/changes?since=0").obj(t)
	latest := int64(first["latest"].(float64))
	if latest == 0 {
		t.Fatal("no audit rows")
	}
	if e := first["entities"].([]any); len(e) == 0 {
		t.Error("since=0 names no entity")
	}
	quiet := a.get(mia, fmt.Sprintf("/api/changes?since=%d", latest)).obj(t)
	if len(quiet["entities"].([]any)) != 0 || int64(quiet["latest"].(float64)) != latest {
		t.Errorf("nothing happened, got %v", quiet)
	}
	expect(t, a.send(a.admin(), "POST", "/api/issues/1/comments", map[string]any{"body": "Ping @mia.dahl"}), 201)
	after := a.get(mia, fmt.Sprintf("/api/changes?since=%d", latest)).obj(t)
	if int64(after["latest"].(float64)) <= latest || fmt.Sprint(after["entities"]) != "[comment user]" {
		t.Errorf("after a comment: %v", after)
	}
	if int(after["unread"].(float64)) != unreadItems(a.store.db, a.userID("mia@northwind.test")) {
		t.Errorf("unread %v disagrees with the notifications", after["unread"])
	}
	expect(t, a.get(mia, "/api/changes?since=x"), 422)
	expect(t, a.get("", "/api/changes"), 401)
}

func TestNotificationsOwnOnly(t *testing.T) {
	a := newApp(t, 330)
	mia, ada := a.member(), a.admin()
	miaID, adaID := a.userID("mia@northwind.test"), a.userID("ada@northwind.test")
	var list struct {
		Items  []NotificationItem `json:"items"`
		Total  int                `json:"total"`
		Unread int                `json:"unread"`
	}
	a.get(mia, "/api/notifications").into(t, &list)
	if list.Unread != 2 {
		t.Fatalf("Mia has %d unread items, the demo says 2", list.Unread)
	}
	for _, it := range list.Items {
		if it.Issue != nil && a.count(`SELECT count(*) FROM notifications WHERE user=? AND issue=?`, miaID, *it.Issue) == 0 {
			t.Errorf("item %d is not Mia's", it.ID)
		}
	}
	// Ada cannot read or dismiss Mia's rows: the issue ids reach only Ada's own rows.
	var mine NotificationItem
	for _, it := range list.Items {
		if it.Issue != nil && it.Unread > 0 && a.count(`SELECT count(*) FROM notifications WHERE user=? AND issue=?`, adaID, *it.Issue) == 0 {
			mine = it
			break
		}
	}
	if mine.Issue == nil {
		t.Fatal("no unread item of Mia that Ada does not share")
	}
	r := a.send(ada, "POST", "/api/notifications/dismiss", map[string]any{"issues": []int64{*mine.Issue}}).obj(t)
	if r["changed"].(float64) != 0 {
		t.Errorf("Ada changed %v of Mia's rows", r["changed"])
	}
	if unreadItems(a.store.db, miaID) != 2 || a.count(`SELECT count(*) FROM notifications WHERE user=? AND dismissed_at<>''`, miaID) != 0 {
		t.Error("Mia's notifications changed")
	}
	expect(t, a.send(mia, "POST", "/api/notifications/read", map[string]any{}), 422)
	expect(t, a.get("", "/api/notifications"), 401)
	r = a.send(mia, "POST", "/api/notifications/dismiss", map[string]any{"all": true}).obj(t)
	if r["unread"].(float64) != 0 || a.count(`SELECT count(*) FROM notifications WHERE user=? AND dismissed_at=''`, adaID) == 0 && a.count(`SELECT count(*) FROM notifications WHERE user=?`, adaID) > 0 {
		t.Errorf("dismiss all: %v", r)
	}
}

func TestNotificationsGroupPerIssue(t *testing.T) {
	a := newApp(t, 330)
	mia, ola := a.member(), a.login("ola@northwind.test", "tracker-member-2")
	miaID := a.userID("mia@northwind.test")
	issue := a.count(`SELECT id FROM issues WHERE id NOT IN (SELECT issue FROM notifications WHERE user=? AND issue IS NOT NULL) AND deleted_at='' AND triaged_at<>'' ORDER BY id LIMIT 1`, miaID)
	was := unreadItems(a.store.db, miaID)
	path := fmt.Sprintf("/api/issues/%d/comments", issue)
	expect(t, a.send(ola, "POST", path, map[string]any{"body": "@mia.dahl first"}), 201)
	expect(t, a.send(ola, "POST", path, map[string]any{"body": "@mia.dahl second"}), 201)
	if got := unreadItems(a.store.db, miaID); got != was+1 {
		t.Fatalf("two mentions on one issue: unread items %d -> %d, want one more", was, got)
	}
	var list struct {
		Items  []NotificationItem `json:"items"`
		Unread int                `json:"unread"`
	}
	a.get(mia, "/api/notifications?unread=1").into(t, &list)
	var found *NotificationItem
	for i, it := range list.Items {
		if it.Issue != nil && *it.Issue == int64(issue) {
			found = &list.Items[i]
		}
	}
	if found == nil || found.Count != 2 || found.Unread != 2 || len(found.Actors) != 1 || found.Actors[0] != "Ola Haugen" || !found.Mentions {
		t.Fatalf("the group: %+v", found)
	}
	r := a.send(mia, "POST", "/api/notifications/read", map[string]any{"issues": []int{issue}}).obj(t)
	if r["changed"].(float64) != 2 || int(r["unread"].(float64)) != was {
		t.Errorf("marking read: %v", r)
	}
	a.get(mia, "/api/notifications?unread=1").into(t, &list)
	for _, it := range list.Items {
		if it.Issue != nil && *it.Issue == int64(issue) {
			t.Error("a read item is still in the unread list")
		}
	}
}

func TestNotificationSettingsSkipKinds(t *testing.T) {
	a := newApp(t, 330)
	mia, ola := a.member(), a.login("ola@northwind.test", "tracker-member-2")
	miaID := a.userID("mia@northwind.test")
	got := a.get(mia, "/api/notification-settings").obj(t)
	if got["mention"] != true || len(got) != len(notificationKinds) {
		t.Fatalf("defaults: %v", got)
	}
	expect(t, a.send(mia, "PUT", "/api/notification-settings", map[string]any{"bogus": true}), 422)
	got = a.send(mia, "PUT", "/api/notification-settings", map[string]any{"mention": false}).obj(t)
	if got["mention"] != false || got["assigned"] != true {
		t.Fatalf("after the switch: %v", got)
	}
	before := a.count(`SELECT count(*) FROM notifications WHERE user=?`, miaID)
	expect(t, a.send(ola, "POST", "/api/issues/1/comments", map[string]any{"body": "@mia.dahl are you there?"}), 201)
	if a.count(`SELECT count(*) FROM notifications WHERE user=?`, miaID) != before {
		t.Error("a switched-off kind still notified")
	}
	a.send(mia, "PUT", "/api/notification-settings", map[string]any{"mention": true})
	expect(t, a.send(ola, "POST", "/api/issues/1/comments", map[string]any{"body": "@mia.dahl now?"}), 201)
	if a.count(`SELECT count(*) FROM notifications WHERE user=?`, miaID) != before+1 {
		t.Error("switched on again, no notification")
	}
	// The simulation respects it too: no sim notification of a kind that is off.
	a.send(mia, "PUT", "/api/notification-settings", map[string]any{"mention": false, "assigned": false})
	was := a.count(`SELECT count(*) FROM notifications WHERE user=?`, miaID)
	a.simulate(150, 5)
	if a.count(`SELECT count(*) FROM notifications WHERE user=?`, miaID) != was {
		t.Error("the ticker notified a kind that is off")
	}
}

func TestProfileUpdate(t *testing.T) {
	a := newApp(t, 100)
	vera := a.viewer() // every signed-in person may change their own profile
	var p Profile
	a.get(vera, "/api/profile").into(t, &p)
	if p.Name != "Vera Moen" || p.Version < 1 {
		t.Fatalf("profile: %+v", p)
	}
	r := a.send(vera, "PUT", "/api/profile", map[string]any{"name": "Vera Moen-Lie", "title": "Auditor, æøå", "color": "#2f6fdd", "version": p.Version})
	expect(t, r, 200)
	var next Profile
	r.into(t, &next)
	if next.Name != "Vera Moen-Lie" || next.Version != p.Version+1 || next.Title != "Auditor, æøå" {
		t.Fatalf("saved: %+v", next)
	}
	stale := a.send(vera, "PUT", "/api/profile", map[string]any{"name": "Old", "title": "", "color": "", "version": p.Version})
	expect(t, stale, 409)
	var body problemBody
	stale.into(t, &body)
	if body.Code != "conflict" || body.Current == nil {
		t.Errorf("conflict body: %+v", body)
	}
	for field, bad := range map[string]map[string]any{
		"name":  {"name": " ", "title": "", "color": "", "version": next.Version},
		"color": {"name": "Vera", "title": "", "color": "blue", "version": next.Version},
	} {
		r = a.send(vera, "PUT", "/api/profile", bad)
		expect(t, r, 422)
		var pb problemBody
		r.into(t, &pb)
		if pb.Fields[field] == "" {
			t.Errorf("no message on %s: %s", field, r.Raw)
		}
	}
	if a.count(`SELECT count(*) FROM klar_audit WHERE action='update' AND entity='user' AND summary='Changed own profile'`) != 1 {
		t.Error("the profile change is not audited")
	}
	expect(t, a.get("", "/api/profile"), 401)
}

func TestSimulateFlags(t *testing.T) {
	if _, err := parseFlags([]string{"--simulate"}, io.Discard); err == nil {
		t.Error("--simulate without --demo was accepted")
	}
	o, err := parseFlags([]string{"--demo", "--simulate", "--simulate-interval", "300ms"}, io.Discard)
	if err != nil || !o.simulate || o.simulateEvery != 300*time.Millisecond {
		t.Errorf("flags: %+v %v", o, err)
	}
	if _, err = parseFlags([]string{"--demo", "--simulate", "--simulate-interval", "0s"}, io.Discard); err == nil {
		t.Error("a zero interval was accepted")
	}
}
