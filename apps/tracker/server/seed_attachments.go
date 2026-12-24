package main

import (
	"fmt"
	"net/http"
	"strings"
	"time"
)

// attachments writes a few hundred small files (300 in the full seed) over the newest issues. It draws
// nothing from the seed's random numbers, so the rest of the data is the same with and without it.
func (s *seeder) attachments() {
	want := pick(s.cfg.full(), 300, 12)
	type target struct {
		id, reporter int64
		key          string
		created      time.Time
	}
	var list []target
	rows, err := s.tx.Query(`SELECT i.id,i.reporter,p.key||'-'||i.number,i.created_at FROM issues i JOIN projects p ON p.id=i.project WHERE i.type='bug' AND i.deleted_at='' ORDER BY i.id LIMIT ?`, want)
	if err != nil {
		s.err = err
		return
	}
	for rows.Next() {
		var t target
		var created string
		if err = rows.Scan(&t.id, &t.reporter, &t.key, &created); err == nil {
			t.created, err = time.Parse(time.RFC3339, created)
		}
		if err != nil {
			s.err = err
			break
		}
		list = append(list, t)
	}
	rows.Close()
	for n := 0; n < want && len(list) > 0 && s.err == nil; n++ {
		t := list[n%len(list)]
		name, body := seedFile(n, t.key)
		s.exec(`INSERT INTO attachments(issue,name,mime,size,bytes,created_by,created_at) VALUES(?,?,?,?,?,?,?)`,
			t.id, name, http.DetectContentType(body), len(body), body, t.reporter, stamp(t.created))
	}
}

// seedFile makes one small text file: a log, a table or a note.
func seedFile(n int, key string) (string, []byte) {
	var b strings.Builder
	switch n % 3 {
	case 0:
		for i := 0; i < 40; i++ {
			fmt.Fprintf(&b, "12:%02d:%02d INFO  worker-%d handled request %d\n", n%60, i, i%4, n*100+i)
		}
		fmt.Fprintf(&b, "12:%02d:59 ERROR request failed, see %s\n", n%60, key)
		return "server-" + strings.ToLower(key) + ".log", []byte(b.String())
	case 1:
		b.WriteString("step,seconds,result\n")
		for i := 1; i <= 20; i++ {
			fmt.Fprintf(&b, "%d,%d.%d,%s\n", i, i%7, n%10, pick(i%6 == 0, "failed", "ok"))
		}
		return "timings.csv", []byte(b.String())
	}
	fmt.Fprintf(&b, "Steps to reproduce %s\n\n1. Sign in.\n2. Open the page twice.\n3. Save in the first tab, then in the second.\n", key)
	return "steps.txt", []byte(b.String())
}
