package main

func (o Operation) work(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "assign":
		if e := o.owner(f["owner"]); e != nil {
			return r, e
		}
		r.Data["owner"] = f["owner"]
	case "dependency":
		dep, e := o.sameKind(f["dependency"], "work-items")
		if e != nil {
			return r, e
		}
		seen := map[string]bool{}
		var visit func(string) error
		visit = func(id string) error {
			if id == r.ID {
				return invalid("dependency", say("This dependency would create a cycle.", "Avhengigheten ville gått i ring."))
			}
			if seen[id] {
				return nil
			}
			seen[id] = true
			t, e := getRecord(o.db, r.Org, id)
			if e != nil {
				return e
			}
			for _, p := range stringsIn(t.Data, "dependencies") {
				if e = visit(p); e != nil {
					return e
				}
			}
			return nil
		}
		if e = visit(dep.ID); e != nil {
			return r, e
		}
		deps := stringsIn(r.Data, "dependencies")
		if !contains(deps, dep.ID) {
			deps = append(deps, dep.ID)
		}
		r.Data["dependencies"] = deps
		if dep.Status != "done" {
			r.Status = "blocked"
		}
	case "start", "complete":
		if str(r.Data, "owner") != o.actor.ID && o.actor.Role != "manager" {
			return r, fail(403, "assignment", say("Only the assigned operator or manager may perform this task.", "Bare den ansvarlige eller en leder kan utføre oppgaven."))
		}
		for _, id := range stringsIn(r.Data, "dependencies") {
			dep, e := getRecord(o.db, r.Org, id)
			if e != nil {
				return r, e
			}
			if dep.Status != "done" {
				return r, fail(409, "blocked", say("A mandatory predecessor is not complete: ", "En oppgave som må gjøres først, er ikke ferdig: ")+dep.Title)
			}
		}
		r.Status = "in progress"
		if o.command.Action == "complete" {
			r.Status = "done"
			r.Data["completionEvidence"] = f["reason"]
		}
	case "book", "rebook":
		return o.book(r)
	case "unbook":
		return o.unbook(r)
	}
	return r, o.save(&r)
}
