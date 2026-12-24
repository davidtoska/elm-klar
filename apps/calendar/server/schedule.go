package main

// N14a: who can meet when. Pure functions: the busy union and its gaps, working hours in each
// person's own zone, public holidays, and the ranking of proposed times (plan section 5 C).

import (
	"sort"
	"time"
)

const (
	candidateStep  = 15 * 60
	maxSuggestions = 10
	coreFrom       = 9 * 60 // outside 09:00-15:00 of the person's own day costs a little
	coreTo         = 15 * 60
)

// defaultWeek is used for a person without registered hours: 08:00-16:00, Monday to Friday.
var defaultWeek = map[string][][2]int{"1": {{480, 960}}, "2": {{480, 960}}, "3": {{480, 960}}, "4": {{480, 960}}, "5": {{480, 960}}}

var weekdayKeys = []string{"1", "2", "3", "4", "5", "6", "7"}

// schedulePerson is one person with the time that is taken, as sorted unions.
type schedulePerson struct {
	Email, Name, Zone, Country, Site string
	Loc                              *time.Location
	Hours                            map[string][][2]int
	HasCalendar, Optional, Self      bool
	Busy, Tentative, Focus           []interval
}

type scheduleRoom struct {
	Room roomRow
	Busy []interval
}

type suggestion struct {
	From, To int64
	Score    int
	Cannot   []string // optional people who cannot, by address
	Focus    bool     // the organiser gives up an own focus block
	Rooms    []string
}

type excludedDay struct{ Date, Code, Site string }

type suggestInput struct {
	People   []schedulePerson
	Rooms    []scheduleRoom
	NeedRoom bool
	From, To int64
	Length   int64 // seconds
	Viewer   *time.Location
}

type suggestResult struct {
	Items       []suggestion
	PerDay      map[string]int
	Excluded    []excludedDay
	Blocker     string // the address that alone closes most days, when nothing fits
	BlockedDays int
}

// unionOf sorts the intervals and joins those that overlap or touch.
func unionOf(list []interval) []interval {
	sorted := append([]interval{}, list...)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i].from < sorted[j].from })
	out := []interval{}
	for _, iv := range sorted {
		if iv.to <= iv.from {
			continue
		}
		if n := len(out); n > 0 && iv.from <= out[n-1].to {
			out[n-1].to = max(out[n-1].to, iv.to)
			continue
		}
		out = append(out, iv)
	}
	return out
}

// gapsOf is what a union leaves open inside [from, to).
func gapsOf(union []interval, from, to int64) []interval {
	out := []interval{}
	at := from
	for _, iv := range union {
		if iv.to <= at {
			continue
		}
		if iv.from >= to {
			break
		}
		if iv.from > at {
			out = append(out, interval{at, iv.from})
		}
		at = iv.to
	}
	if at < to {
		out = append(out, interval{at, to})
	}
	return out
}

func takenIn(union []interval, from, to int64) bool {
	i := sort.Search(len(union), func(i int) bool { return union[i].to > from })
	return i < len(union) && union[i].from < to
}

// besides reports an interval that ends or starts within five minutes of [from, to).
func besides(union []interval, from, to int64) bool {
	for _, iv := range union {
		if (iv.to <= from && from-iv.to <= 300) || (iv.from >= to && iv.from-to <= 300) {
			return true
		}
	}
	return false
}

func (p schedulePerson) week() map[string][][2]int {
	if len(p.Hours) == 0 {
		return defaultWeek
	}
	return p.Hours
}

func (p schedulePerson) hoursOn(day int) [][2]int { return p.week()[weekdayKeys[weekdayOfDay(day)-1]] }

// works: the whole of [from, to) is inside one stretch of the person's hours, in their zone.
func (p schedulePerson) works(from, to int64) bool {
	day, second := localDay(p.Loc, from)
	endDay, endSecond := localDay(p.Loc, to)
	endSecond += (endDay - day) * 86400
	for _, h := range p.hoursOn(day) {
		if second >= h[0]*60 && endSecond <= h[1]*60 {
			return true
		}
	}
	return false
}

// workingIn is when the person works inside [from, to): their hours in their own zone, without
// public holidays.
func (p schedulePerson) workingIn(from, to int64) []interval {
	out := []interval{}
	first, _ := localDay(p.Loc, from)
	last, _ := localDay(p.Loc, to-1)
	for day := first; day <= last; day++ {
		if holidayCode(p.Country, isoOfDay(day)) != "" {
			continue
		}
		for _, h := range p.hoursOn(day) {
			iv := interval{max(from, wallInstant(p.Loc, day, h[0]*60)), min(to, wallInstant(p.Loc, day, h[1]*60))}
			if iv.from < iv.to {
				out = append(out, iv)
			}
		}
	}
	return out
}

func (p schedulePerson) onHoliday(at int64) bool {
	day, _ := localDay(p.Loc, at)
	return holidayCode(p.Country, isoOfDay(day)) != ""
}

// hard is the time a proposal may not use. A focus block binds everybody but its owner when
// the owner asks.
func (p schedulePerson) hard() []interval {
	if p.Self {
		return p.Busy
	}
	return unionOf(append(append([]interval{}, p.Busy...), p.Focus...))
}

// canMeet: a person whose calendar is unknown stops nothing.
func (p schedulePerson) canMeet(hard []interval, from, to int64) bool {
	return !p.HasCalendar || (p.works(from, to) && !p.onHoliday(from) && !takenIn(hard, from, to))
}

// penalty is what a time costs a person who can come.
func (p schedulePerson) penalty(from, to int64) (points int, focus bool) {
	if p.Self && takenIn(p.Focus, from, to) {
		points, focus = points+15, true
	}
	if takenIn(p.Tentative, from, to) {
		points += 10
	}
	day, second := localDay(p.Loc, from)
	endDay, endSecond := localDay(p.Loc, to)
	if second < coreFrom*60 || endSecond+(endDay-day)*86400 > coreTo*60 {
		points += 5
	}
	if besides(p.Busy, from, to) {
		points += 3
	}
	return
}

// suggest ranks the times when every required person can meet, best first. Of proposals that
// overlap only the best is kept, so ten answers are ten different times.
func suggest(in suggestInput) suggestResult {
	out := suggestResult{PerDay: map[string]int{}, Excluded: excludedDays(in)}
	hard := make([][]interval, len(in.People))
	taken := []interval{}
	for i, p := range in.People {
		hard[i] = p.hard()
		if !p.Optional && p.HasCalendar {
			taken = append(taken, hard[i]...)
		}
	}
	firstDay, _ := localDay(in.Viewer, in.From)
	var found []suggestion
	for _, gap := range gapsOf(unionOf(taken), in.From, in.To) {
	times:
		for at := (gap.from + candidateStep - 1) / candidateStep * candidateStep; at+in.Length <= gap.to; at += candidateStep {
			s := suggestion{From: at, To: at + in.Length, Score: 100}
			for i, p := range in.People {
				if !p.canMeet(hard[i], s.From, s.To) {
					if !p.Optional {
						continue times
					}
					s.Cannot = append(s.Cannot, p.Email)
					s.Score -= 20
					continue
				}
				if p.HasCalendar {
					points, focus := p.penalty(s.From, s.To)
					s.Score -= points
					s.Focus = s.Focus || focus
				}
			}
			for _, r := range in.Rooms {
				if !takenIn(r.Busy, s.From, s.To) {
					s.Rooms = append(s.Rooms, r.Room.ID)
				}
			}
			if in.NeedRoom && len(s.Rooms) == 0 {
				continue
			}
			day, _ := localDay(in.Viewer, at)
			s.Score -= day - firstDay
			if len(s.Cannot) == 0 {
				out.PerDay[isoOfDay(day)]++
			}
			found = append(found, s)
		}
	}
	sort.SliceStable(found, func(i, j int) bool { return found[i].Score > found[j].Score })
	for _, s := range found {
		if len(out.Items) == maxSuggestions {
			break
		}
		apart := true
		for _, kept := range out.Items {
			apart = apart && (s.To <= kept.From || s.From >= kept.To)
		}
		if apart {
			out.Items = append(out.Items, s)
		}
	}
	if len(found) == 0 {
		out.Blocker, out.BlockedDays = blockerOf(in, hard)
	}
	return out
}

// excludedDays are the days a required person would work, but for a public holiday at their site.
func excludedDays(in suggestInput) []excludedDay {
	out := []excludedDay{}
	first, _ := localDay(in.Viewer, in.From)
	last, _ := localDay(in.Viewer, in.To-1)
	for day := first; day <= last; day++ {
		seen := map[string]bool{}
		for _, p := range in.People {
			if p.Optional || !p.HasCalendar || len(p.hoursOn(day)) == 0 || seen[p.Site] {
				continue
			}
			if code := holidayCode(p.Country, isoOfDay(day)); code != "" {
				seen[p.Site] = true
				out = append(out, excludedDay{isoOfDay(day), code, p.Site})
			}
		}
	}
	return out
}

// blockerOf is the required person who alone leaves no time on the most days.
func blockerOf(in suggestInput, hard [][]interval) (string, int) {
	who, most := "", 0
	for i, p := range in.People {
		if p.Optional || !p.HasCalendar {
			continue
		}
		open, days := map[int]bool{}, map[int]bool{}
		for at := (in.From + candidateStep - 1) / candidateStep * candidateStep; at+in.Length <= in.To; at += candidateStep {
			day, _ := localDay(in.Viewer, at)
			days[day] = true
			if !open[day] && p.canMeet(hard[i], at, at+in.Length) {
				open[day] = true
			}
		}
		if blocked := len(days) - len(open); blocked > most {
			who, most = p.Email, blocked
		}
	}
	return who, most
}
