package main

// The audit rows of the meetings seed (N7b).

import (
	"strings"
)

var auditActions = []struct{ action, verb string }{{"event.create", "Created"}, {"event.update", "Moved"}, {"event.respond", "Replied to"}, {"event.update", "Changed the attendees of"}}

func (m *meetingSeeder) auditRows(spec seedSpec, pool []auditSource) error {
	if len(pool) == 0 {
		return nil
	}
	stmt, err := m.tx.Prepare(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,'{}','')`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	span := m.now.UnixMilli() - m.from*1000
	for i := 0; i < spec.auditRows; i++ {
		src := pool[i%len(pool)]
		a := auditActions[m.rng.intn(len(auditActions))]
		at := m.from*1000 + int64(i)*span/int64(spec.auditRows)
		if _, err = stmt.Exec(at, src.email, src.name, a.action, "event", src.id, a.verb+" "+strings.TrimSpace(src.title)); err != nil {
			return err
		}
	}
	return nil
}

// blockDemoWindows keeps single meetings out of the room slots the demo script needs:
// Galdhøpiggen on the Wednesday of the demo week, 10:00-11:00 and 15:00-15:45.
