package main

import "fmt"

// A section's status: planned -> open -> closed, and planned or open -> cancelled. Closed and
// cancelled have no way back, so the page asks first and this file says what the step carries with it.

func sectionStep(from, to string) bool {
	switch from {
	case "planned":
		return to == "open" || to == "cancelled"
	case "open":
		return to == "closed" || to == "cancelled"
	}
	return false
}

func sectionEnded(status string) bool { return status == "closed" || status == "cancelled" }

// checkSectionStep refuses a step the status does not have, and a new capacity for a section that has ended.
func (c *Ctx) checkSectionStep(f sectionFacts, in sectionIn) error {
	if in.Status != f.status && !sectionStep(f.status, in.Status) {
		return c.Fail(409, "invalidTransition", f.name+" cannot take that step from where it is now.", f.name+" kan ikke ta det steget fra der den er nå.")
	}
	if sectionEnded(f.status) && in.Capacity != f.capacity {
		return c.Fail(409, "invalidTransition", f.name+" is closed or cancelled: its capacity cannot change.", f.name+" er avsluttet eller avlyst: antall plasser kan ikke endres.")
	}
	return nil
}

// refuseCancelledSection stops new and restored lessons of a section that is cancelled.
func (c *Ctx) refuseCancelledSection(section int64) error {
	f, err := loadSection(c.DB, section)
	if err != nil {
		return err
	}
	if f.status == "cancelled" {
		return c.Fail(409, "sectionCancelled", f.name+" is cancelled and can have no lessons.", f.name+" er avlyst og kan ikke ha timer.")
	}
	return nil
}

// openLessons counts the lessons without a register that a cancelled section would lose.
func openLessons(db DB, section int64) (int, error) {
	var n int
	err := db.QueryRow(`SELECT count(*) FROM lessons WHERE section_id=? AND register_status='none' AND status<>'cancelled'`, section).Scan(&n)
	return n, err
}

// endSection carries out what closing or cancelling means. Both empty the waiting list: nobody gets a
// place any more, and a place in the queue keeps a student out of the other sections of the course.
// Cancelling also takes the students off the roster, which frees their block, and cancels every lesson
// that has no register. What is recorded stays: registers, scores and the events of the history.
func (c *Ctx) endSection(f sectionFacts, to string) error {
	states, note := `'waitlisted'`, c.Say("The section was closed.", "Gruppen ble avsluttet.")
	if to == "cancelled" {
		states, note = `'waitlisted','enrolled'`, c.Say("The section was cancelled.", "Gruppen ble avlyst.")
	}
	rows, err := c.DB.Query(`SELECT id FROM enrollments WHERE section_id=? AND status IN (`+states+`) ORDER BY id`, f.id)
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		if _, err = c.DB.Exec(`UPDATE enrollments SET status='dropped',waitlist_position=NULL,dropped_at=?,version=version+1 WHERE id=?`, formatMoment(c.Now()), id); err != nil {
			return fmt.Errorf("end section %d: %w", f.id, err)
		}
		if err = c.event(id, "dropped", note); err != nil {
			return err
		}
	}
	if to == "cancelled" {
		// a lesson a no-school day has cancelled lets go of that day, or it would come back with it
		if _, err = c.DB.Exec(`UPDATE lessons SET status='cancelled',status_before='',cancel_reason=?,calendar_event_id=NULL,version=version+1
			WHERE section_id=? AND register_status='none' AND (status<>'cancelled' OR calendar_event_id IS NOT NULL)`, note, f.id); err != nil {
			return err
		}
	}
	return recount(c.DB, f.id)
}
