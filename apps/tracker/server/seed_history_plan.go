package main

import (
	"time"
)

// planSprints decides for every issue of a sprint project which sprint it joins and when; the
// replay's sprint closes carry the open ones on. Done issues join the sprint of their closing day,
// a fifth of them one sprint earlier (and are carried), 15 % after the start; open ones the active
// sprint, a quarter of the rest a planned one. API is between sprints (the demo fixture).
func (s *seeder) planSprints() {
	for _, p := range s.projects {
		if !p.sprinted() {
			continue
		}
		if p.key == "API" {
			s.planAPI(p)
		}
		active := p.active()
		var planned []*seedSprint
		for _, sp := range p.sprints {
			if sp.state == "planned" {
				planned = append(planned, sp)
			}
		}
		for _, is := range s.issues {
			if is.p != p || is.typ == "epic" || is.untriaged || is.bare || is.noSprint || is.joinSp != nil {
				continue
			}
			if is.activeSprint {
				if active != nil {
					s.joinAtStart(is, active)
				}
				continue
			}
			if is.fixture {
				continue
			}
			if p.category(is.status) == "done" {
				s.planDone(is)
				continue
			}
			if p.key == "API" {
				continue
			}
			work := is.created.AddDate(0, 0, s.rng.IntN(10))
			switch {
			case active != nil && !work.Before(active.from):
				prev := p.before(active)
				if prev != nil && is.created.Before(prev.startAt) && s.rng.IntN(100) < 25 {
					s.joinAtStart(is, prev)
				} else {
					s.joinAtStart(is, active)
				}
			case len(planned) > 0 && s.rng.IntN(100) < 25:
				s.joinPlanned(is, planned[s.rng.IntN(len(planned))])
			}
		}
	}
}

func (p *seedProject) before(sp *seedSprint) *seedSprint {
	for k, x := range p.sprints {
		if x == sp && k > 0 {
			return p.sprints[k-1]
		}
	}
	return nil
}

// joinAtStart: in the sprint from its planning on the first morning, or from creation when later.
func (s *seeder) joinAtStart(is *seedIssue, sp *seedSprint) {
	is.joinSp, is.joinAt = sp, at(sp.start, 8, 0)
	if is.created.After(is.joinAt) {
		is.joinAt = is.created
	}
}

func (s *seeder) joinPlanned(is *seedIssue, sp *seedSprint) {
	is.joinSp, is.joinAt = sp, at(s.lastWorkingDay(), 14, 0)
	if is.created.After(is.joinAt) {
		is.joinAt = is.created
	}
}

func (s *seeder) planDone(is *seedIssue) {
	p := is.p
	var w *seedSprint
	for _, sp := range p.sprints {
		if sp.state != "planned" && !is.closed.Before(sp.from) && is.closed.Before(sp.until) {
			w = sp
		}
	}
	if w == nil {
		return
	}
	r := s.rng.IntN(100)
	prev := p.before(w)
	switch {
	case r < 15 && is.created.Before(w.startAt) && is.closed.After(w.startAt.Add(2*time.Hour)):
		// Scope added after the start.
		span := is.closed.Sub(w.startAt)
		is.joinSp, is.joinAt = w, workTime(w.startAt.Add(time.Duration(s.rng.Int64N(int64(span/2)))))
		if !is.joinAt.Before(is.closed) {
			s.joinAtStart(is, w)
		}
	case r < 35 && prev != nil && is.created.Before(prev.startAt):
		s.joinAtStart(is, prev)
	default:
		s.joinAtStart(is, w)
	}
}

// planAPI: API Sprint n closed on the last working day with scope added after its start and three
// issues carried over; API Sprint n+1 is planned, starts today and holds 14 issues, two of them
// without an estimate; one person is over capacity in it.
func (s *seeder) planAPI(p *seedProject) {
	var last, next *seedSprint
	for _, sp := range p.sprints {
		if sp.state == "closed" {
			last = sp
		}
		if sp.state == "planned" && next == nil {
			next = sp
		}
	}
	if last == nil || next == nil {
		return
	}
	var open []*seedIssue
	for _, is := range s.issues {
		if is.p == p && is.typ != "epic" && !is.untriaged && !is.bare && p.category(is.status) != "done" && is.created.Before(last.closeAt.Add(-24*time.Hour)) {
			open = append(open, is)
		}
	}
	for k, is := range open {
		switch {
		case k < 2:
			s.joinAtStart(is, last)
			s.estimated(is)
		case k == 2:
			s.estimated(is)
			is.joinSp, is.joinAt = last, at(last.start.AddDate(0, 0, 1), 10, 0)
			if is.created.After(is.joinAt) {
				is.joinAt = is.created.Add(time.Minute)
			}
		case k < 14:
			s.joinPlanned(is, next)
			if k >= 12 {
				is.estimate, is.hasEst = 0, false
			} else if !is.hasEst {
				is.estimate, is.hasEst = 2, true
			}
		default:
			is.noSprint = true
		}
	}
}
