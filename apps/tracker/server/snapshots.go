package main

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
