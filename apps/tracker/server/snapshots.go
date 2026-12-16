package main

import "time"

// Pure functions of the daily counters. The seed's replay writes sprint_days and project_days with
// them; the test that recomputes both from the activity history uses them too, and so will the
// live snapshotDay of a later slice.

// sprintMember is one issue of a sprint at a moment: its points and whether it is done.
type sprintMember struct {
	points int
	done   bool
}

// sprintDay is one row of sprint_days.
type sprintDay struct{ remaining, completed, scope, open int }

// sprintDayOf sums the members of a sprint at the end of a day (or at its close on the last day).
func sprintDayOf(members []sprintMember) sprintDay {
	var d sprintDay
	for _, m := range members {
		d.scope += m.points
		if m.done {
			d.completed += m.points
		} else {
			d.remaining += m.points
			d.open++
		}
	}
	return d
}

// projectDay is one row of project_days: issues per status category at the end of the day, and
// how many were created and closed (entered a done status) during it.
type projectDay struct{ todo, doing, done, created, closed int }

// count adds (or, with n = -1, removes) an issue in a category.
func (d *projectDay) count(category string, n int) {
	switch category {
	case "todo":
		d.todo += n
	case "doing":
		d.doing += n
	case "done":
		d.done += n
	}
}

// nextDay keeps the counts by category and starts the day's created and closed at zero.
func (d projectDay) nextDay() projectDay {
	return projectDay{todo: d.todo, doing: d.doing, done: d.done}
}

// runSnapshotTicker writes the days that have ended since the last stored day, once now and then
// every `every` until stop is closed. A server that stays up over midnight gets yesterday's row
// without a restart; the live "today" of the report needs no row.
func runSnapshotTicker(db DB, now func() time.Time, every time.Duration, stop <-chan struct{}, done chan<- error) {
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		err := catchUpSnapshots(db, now())
		if done != nil {
			select {
			case done <- err:
			default:
			}
		}
		select {
		case <-stop:
			return
		case <-t.C:
		}
	}
}
