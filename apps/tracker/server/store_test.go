package main

import (
	"path/filepath"
	"testing"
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
		var sum string
		err := a.store.db.QueryRow(`SELECT group_concat(project||':'||number||':'||type||':'||title||':'||status||':'||priority||':'||created_at, '|') FROM (SELECT * FROM issues ORDER BY id)`).Scan(&sum)
		if err != nil {
			t.Fatal(err)
		}
		return sum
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
	if n := a.count(`SELECT count(*) FROM issues i JOIN issues p ON p.id=i.parent JOIN workflow_statuses w ON w.project=p.project AND w.key=p.status WHERE w.category='done' AND EXISTS(SELECT 1 FROM issues c JOIN workflow_statuses cw ON cw.project=c.project AND cw.key=c.status WHERE c.parent=p.id AND cw.category<>'done')`); n != 0 {
		t.Fatalf("%d done epics have open children", n)
	}
	// A large page of the biggest table stays quick and correct.
	token := a.member()
	var list issueList
	r := a.get(token, "/api/v1/issues?pageSize=200&page=5&sort=priority&dir=desc")
	expect(t, r, 200)
	r.into(t, &list)
	if list.Total < 10000 || len(list.Items) != 200 || list.Page != 5 {
		t.Fatalf("total %d items %d page %d", list.Total, len(list.Items), list.Page)
	}
}
