package main

import (
	"strings"
	"time"
)

// path is the statuses an issue passes on its way to a final one.
func (p *seedProject) path(final string) []string {
	if c := p.cancelled(); c != "" && final == c {
		return []string{p.flow[0].key, final}
	}
	var out []string
	for i := 0; i <= p.indexOf(final); i++ {
		out = append(out, p.flow[i].key)
	}
	return out
}

// epicRule: an epic is done only when all its children are. An epic that is done with an open
// child goes back to the last status before the finish.
func (s *seeder) epicRule() {
	open := map[*seedIssue]bool{}
	for _, is := range s.issues {
		if is.parent != nil {
			if cat := is.p.flow[is.p.indexOf(is.status)].cat; cat != "done" {
				open[is.parent] = true
			}
		}
	}
	for e := range open {
		if cat := e.p.flow[e.p.indexOf(e.status)].cat; cat != "done" {
			continue
		}
		for len(e.steps) > 0 && e.p.flow[e.p.indexOf(e.steps[len(e.steps)-1].new)].cat == "done" {
			e.steps = e.steps[:len(e.steps)-1]
			e.version--
		}
		e.status = e.p.initial()
		if len(e.steps) > 0 {
			e.status = e.steps[len(e.steps)-1].new
			e.updated = e.steps[len(e.steps)-1].at
		} else {
			e.updated = e.created
		}
		e.closed, e.resolution = time.Time{}, ""
		if len(e.steps) == 0 {
			e.status = e.p.initial()
		}
	}
}

// duplicatesOfTitles gives eight of the issues in the triage queue the title of an open issue
// (near-duplicates for the triage screens to find).
func (s *seeder) duplicatesOfTitles() {
	var victims []*seedIssue
	for _, is := range s.issues {
		if !is.fixture && !is.untriaged && is.typ != "epic" && (is.p.key == "WEB" || is.p.key == "API") && is.p.flow[is.p.indexOf(is.status)].cat != "done" && !is.created.IsZero() {
			victims = append(victims, is)
		}
	}
	n := 0
	for _, is := range s.issues {
		if !is.untriaged || is.fixture || is.noSteps || n >= 8 || (is.p.key != "WEB" && is.p.key != "API") {
			continue
		}
		for k := 0; k < len(victims); k++ {
			v := victims[(n*7+k*3)%len(victims)]
			if !v.created.Before(is.created) || v.p != is.p {
				continue
			}
			switch n % 4 {
			case 0:
				is.title = strings.ToLower(v.title[:1]) + v.title[1:]
			case 1:
				is.title = v.title + " - again"
			case 2:
				is.title = "Same as '" + v.title + "'?"
			default:
				is.title = "URGENT " + v.title
			}
			is.typ = v.typ
			n++
			break
		}
	}
}

func (s *seeder) insertIssues(keys map[string]*seedIssue) {
	ins, err := s.tx.Prepare(`INSERT INTO issues(id,project,number,type,title,description,status,priority,estimate,has_estimate,assignee,reporter,sprint,parent,start_date,due_date,rank,resolution,triaged_at,started_at,closed_at,version,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		s.err = err
		return
	}
	defer ins.Close()
	insLabel, _ := s.tx.Prepare(`INSERT OR IGNORE INTO issue_labels VALUES(?,?)`)
	insWatch, _ := s.tx.Prepare(`INSERT OR IGNORE INTO watchers VALUES(?,?)`)
	insCom, _ := s.tx.Prepare(`INSERT INTO comments(issue,author,body,created_at) VALUES(?,?,?,?)`)
	defer insLabel.Close()
	defer insWatch.Close()
	defer insCom.Close()
	nullable := func(v int64) any {
		if v == 0 {
			return nil
		}
		return v
	}
	text := func(t time.Time) string {
		if t.IsZero() {
			return ""
		}
		return stamp(t)
	}
	for _, is := range s.issues {
		var parent any
		if is.parent != nil {
			parent = is.parent.id
		}
		triaged := ""
		if is.triaged {
			triaged = stamp(is.created)
			if s.isGuest(is.reporter) {
				triaged = stamp(is.created.Add(4 * time.Hour))
			}
		}
		var sprint int64
		if is.curSp != nil {
			sprint = is.curSp.id
		}
		if _, s.err = ins.Exec(is.id, is.p.id, is.number, is.typ, is.title, is.desc, is.cur, is.priority, is.estimate, b2i(is.hasEst), nullable(is.assignee), is.reporter, nullable(sprint), parent, is.start, is.due,
			is.id*1024, is.resolution, triaged, text(is.started), text(is.closed), is.ver, stamp(is.created), stamp(is.updated)); s.err != nil {
			return
		}
		for _, l := range is.labels {
			insLabel.Exec(is.id, l)
		}
		for _, w := range is.watchers {
			insWatch.Exec(is.id, w)
		}
		for _, c := range is.comments {
			if _, s.err = insCom.Exec(is.id, c.author, c.body, stamp(c.at)); s.err != nil {
				return
			}
		}
	}
}

// links: the fixtures' blockers first, then a random set of relations between ordinary issues.
// "blocks" always points from the older issue to the newer one, so no cycle can form; a
// duplicate is a finished issue that points at an older one.
func (s *seeder) links(keys map[string]*seedIssue) {
	for _, is := range s.issues {
		for _, b := range is.blockedBy {
			if src := keys[b]; src != nil {
				s.exec(`INSERT OR IGNORE INTO issue_links(source,target,kind,created_by,created_at) VALUES(?,?,'blocks',?,?)`, src.id, is.id, is.reporter, stamp(is.created.Add(time.Hour)))
			}
		}
	}
	var pool []*seedIssue
	for _, is := range s.issues {
		if !is.fixture && !is.untriaged && is.typ != "epic" {
			pool = append(pool, is)
		}
	}
	if len(pool) < 10 {
		return
	}
	want := len(pool) / 7
	for tries := 0; tries < want*3 && want > 0; tries++ {
		a, b := pool[s.rng.IntN(len(pool))], pool[s.rng.IntN(len(pool))]
		if a == b {
			continue
		}
		if a.id > b.id {
			a, b = b, a
		}
		kind := []string{"blocks", "blocks", "relates", "relates", "duplicates"}[s.rng.IntN(5)]
		src, dst := a, b
		if kind == "duplicates" {
			src, dst = b, a // the newer issue duplicates the older one
			if src.p.flow[src.p.indexOf(src.status)].cat != "done" {
				continue
			}
			s.exec(seedMarkDuplicate, src.id)
		}
		s.exec(`INSERT OR IGNORE INTO issue_links(source,target,kind,created_by,created_at) VALUES(?,?,?,?,?)`, src.id, dst.id, kind, src.reporter, stamp(b.created.Add(2*time.Hour)))
		want--
	}
}
