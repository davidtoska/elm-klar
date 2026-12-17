package main

import (
	"encoding/json"
	"time"
)

// The seeded messages (3.4, F12): two sent by the office, one draft by Ingrid Solberg. Kari
// Haugen has one unread message, Omar Farah has read his; the rest read in a spread that is
// the same on every seed.
func (sd *seeder) messages() {
	if sd.err != nil {
		return
	}
	user := func(name string) int64 {
		var id int64
		if err := sd.tx.QueryRow(`SELECT id FROM users WHERE name=?`, name).Scan(&id); err != nil && sd.err == nil {
			sd.err = err
		}
		return id
	}
	guardianOf := func(name string) int64 {
		var id int64
		_ = sd.tx.QueryRow(`SELECT g.id FROM guardians g WHERE g.first_name||' '||g.last_name=? ORDER BY g.id LIMIT 1`, name).Scan(&id)
		return id
	}
	kari, omar := guardianOf("Kari Haugen"), guardianOf("Omar Farah")
	type seedMessage struct {
		sender, subject, body, subjectNb, bodyNb string
		audience                                 []audienceNode
		daysAgo                                  int
		sent                                     bool
	}
	list := []seedMessage{
		{"Marte Nygård", "Winter concert and the last day before the break",
			"Dear guardians,\n\nThe **winter concert** is on Thursday 17 December at 18:00 in the main hall. Doors open at 17:30.\n\nThe last school day before the break is Friday 18 December; lessons end at 12:45.\n\nKind regards,\nThe school office",
			"Vinterkonsert og siste skoledag før ferien",
			"Kjære foresatte,\n\n**Vinterkonserten** er torsdag 17. desember kl. 18:00 i aulaen. Dørene åpner kl. 17:30.\n\nSiste skoledag før ferien er fredag 18. desember; undervisningen slutter kl. 12:45.\n\nVennlig hilsen\nSkolekontoret",
			[]audienceNode{{Kind: "school", Label: "Hele skolen"}}, 2, true},
		{"Marte Nygård", "Parents' evening for Year 10",
			"Parents' evening for Year 10 is on Tuesday 12 January. Book a ten-minute slot with each subject teacher through the office.",
			"", "", []audienceNode{{Kind: "year", ID: 10, Label: "Trinn 10"}}, 9, true},
		{"Ingrid Solberg", "Homework club moves to room B205",
			"From January the homework club for 10B meets in room B205 on Wednesdays after the last lesson.",
			"", "", []audienceNode{{Kind: "group", ID: sd.groups["10B"], Label: "Klasse 10B"}}, 0, false},
	}
	for _, m := range list {
		if sd.err != nil {
			return
		}
		at := sd.today.AddDate(0, 0, -m.daysAgo).Add(9 * time.Hour)
		audience, _ := json.Marshal(m.audience)
		status, sentAt := "draft", any(nil)
		if m.sent {
			status, sentAt = "sent", formatMoment(at)
		}
		id := sd.exec(`INSERT INTO messages(subject,body,subject_nb,body_nb,sender_id,status,audience,created_at,sent_at) VALUES(?,?,?,?,?,?,?,?,?)`,
			m.subject, m.body, m.subjectNb, m.bodyNb, user(m.sender), status, string(audience), formatMoment(at), sentAt)
		if !m.sent || sd.err != nil {
			continue
		}
		recipients, err := expandAudience(sd.tx, m.audience)
		if err != nil {
			sd.err = err
			return
		}
		read := 0
		for _, r := range recipients {
			readAt := any(nil)
			opened := r.Guardian == omar || (r.Guardian%5 != 0 && (m.daysAgo > 2 || r.Guardian%2 == 0))
			if r.Guardian == kari {
				opened = m.daysAgo > 2
			}
			if opened {
				readAt = formatMoment(at.Add(time.Duration(30+r.Guardian%600) * time.Minute))
				read++
			}
			sd.exec(`INSERT INTO message_recipients(message_id,guardian_id,student_id,read_at) VALUES(?,?,?,?)`, id, r.Guardian, r.Student, readAt)
		}
		sd.exec(`UPDATE messages SET recipient_count=?,read_count=? WHERE id=?`, len(recipients), read, id)
	}
}
