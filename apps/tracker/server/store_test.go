package main

import (
	"fmt"
	"path/filepath"
	"testing"
	"time"
)

func TestMigrationsFreshAndRepeat(t *testing.T) {
	path := filepath.Join(t.TempDir(), "m.sqlite")
	s, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	if s.schemaVersion() != len(migrations) {
		t.Fatalf("version %d, want %d", s.schemaVersion(), len(migrations))
	}
	s.db.Close()
	s, err = openStore(path)
	if err != nil {
		t.Fatal("a second open must not fail:", err)
	}
	s.db.Close()
}

func TestSeedDeterministic(t *testing.T) {
	digest := func() string {
		a := newFreshApp(t, 300)
		var sum, comments string
		err := a.store.db.QueryRow(`SELECT group_concat(project||':'||number||':'||type||':'||title||':'||description||':'||status||':'||priority||':'||estimate||':'||ifnull(assignee,0)||':'||ifnull(sprint,0)||':'||created_at, '|') FROM (SELECT * FROM issues ORDER BY id)`).Scan(&sum)
		if err != nil {
			t.Fatal(err)
		}
		if err = a.store.db.QueryRow(`SELECT group_concat(issue||':'||author||':'||body||':'||created_at, '|') FROM (SELECT * FROM comments ORDER BY id)`).Scan(&comments); err != nil {
			t.Fatal(err)
		}
		counts := ""
		rows, err := a.store.db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT IN('sessions','idempotency','schema_migrations') AND name NOT LIKE 'sqlite_%' ORDER BY name`)
		if err != nil {
			t.Fatal(err)
		}
		var names []string
		for rows.Next() {
			var n string
			rows.Scan(&n)
			names = append(names, n)
		}
		rows.Close()
		for _, n := range names {
			counts += fmt.Sprintf("%s=%d,", n, a.count(`SELECT count(*) FROM `+n))
		}
		return sum + "#" + comments + "#" + counts
	}
	if digest() != digest() {
		t.Fatal("two seeds of the same size differ")
	}
}

func TestFullSeedSize(t *testing.T) {
	if testing.Short() {
		t.Skip("full seed")
	}
	a := newApp(t, fullSeed.Issues)
	if n := a.count(`SELECT count(*) FROM issues`); n < 10000 {
		t.Fatalf("%d issues", n)
	}
	if n := a.count(`SELECT count(*) FROM activity`); n < 20000 {
		t.Fatalf("%d activity rows", n)
	}
	if n := a.count(`SELECT count(*) FROM issues i JOIN issues p ON p.id=i.parent JOIN workflow_statuses w ON w.project=p.project AND w.key=p.status WHERE w.category='done' AND EXISTS(SELECT 1 FROM issues c JOIN workflow_statuses cw ON cw.project=c.project AND cw.key=c.status WHERE c.parent=p.id AND c.deleted_at = '' AND cw.category<>'done')`); n != 0 {
		t.Fatalf("%d done epics have open children", n)
	}
	// Search over the comments (E7) at this size: a word of half the comments is the worst case.
	admin := a.admin()
	for _, path := range []string{"kind=comments&q=customer", "kind=comments&q=restart+log", "kind=comments&q=the", "q=checkout", "q=WEB-12"} {
		start := time.Now()
		expect(t, a.get(admin, "/api/search?"+path), 200)
		d := time.Since(start)
		t.Logf("full seed: search?%s in %v", path, d)
		if d > 700*time.Millisecond {
			t.Errorf("search?%s took %v", path, d)
		}
	}
	// A large page of the biggest table stays quick and correct.
	token := a.member()
	var list issueList
	r := a.get(token, "/api/issues?pageSize=200&page=5&sort=priority&dir=desc")
	expect(t, r, 200)
	r.into(t, &list)
	if list.Total < 10000 || len(list.Items) != 200 || list.Page != 5 {
		t.Fatalf("total %d items %d page %d", list.Total, len(list.Items), list.Page)
	}
}
