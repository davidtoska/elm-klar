package main

import (
	"fmt"
	"strings"
	"time"
)

type seedStep struct {
	at       time.Time
	field    string
	old, new string
	actor    int64
}

type seedComment struct {
	at     time.Time
	author int64
	body   string
}

type seedIssue struct {
	id, number                 int64
	p                          *seedProject
	typ, title, desc, status   string
	resolution                 string
	priority, estimate         int
	hasEst                     bool
	assignee, reporter, sprint int64
	parent                     *seedIssue
	start, due                 string
	created, updated           time.Time
	started, closed            time.Time
	triaged                    bool
	labels                     []int64
	steps                      []seedStep
	comments                   []seedComment
	watchers                   []int64
	version                    int
	fixture                    bool   // hand-written: the generator leaves its fields alone
	bare                       bool   // WEB-3: every optional field stays empty
	untriaged                  bool   // waits in the triage queue
	noSteps                    bool   // an untriaged bug written without steps to reproduce
	recent                     int    // created this many days ago (0: drawn)
	parentKey                  string // fixture: key of the epic
	blockedBy                  []string
	activeSprint               bool
	noSprint                   bool // a demo fixture keeps it out of every sprint
	reviewSlot                 int  // 1-5: one of the five that enter "In review" on the last working day
	joinSp                     *seedSprint
	joinAt                     time.Time
	// The replay's state.
	live                        bool
	cur                         string
	curSp                       *seedSprint
	ver                         int
	commentN                    int // a fixture with a long thread: generated comments
	labelNames                  []string
	extra                       []fixtureComment
	dueDays                     *int
	forceParent                 *seedIssue
	key                         string // fixture: wanted key, "" for generated issues
	reporterEmail, assigneeMail string
}

type fixtureComment struct{ author, body string }

func days(n int) *int { return &n }

func repeatLines(n int, f func(i int) string) string {
	var b strings.Builder
	for i := 0; i < n; i++ {
		b.WriteString(f(i))
		b.WriteString("\n")
	}
	return b.String()
}

// fixtures is the hand-written core: the edge cases of COMMON 1.4 under their keys, an issue
// blocked by three open ones, three epics with their first children, and twelve requests of
// the three guests. Their order inside a project is their number, so the list is in key order.
func (s *seeder) fixtures() []*seedIssue {
	title120 := ("Order summary shows the wrong total when a coupon, a gift card and a partial refund are combined on a split shipment order in the checkout flow for large customer accounts")[:120]
	long80 := "## Background\n\n" + repeatLines(78, func(i int) string {
		return fmt.Sprintf("%d. Line %d of a long description that exists to test scrolling, wrapping and the Show more control on the issue page.", i+1, i+1)
	})
	code40 := "Here is the full log from the failing run, with the stack at the end:\n\n```go\n" + repeatLines(36, func(i int) string {
		return fmt.Sprintf("2026-12-0%d 08:%02d:00 worker-%d retry=%d status=timeout upstream=billing", 1+i%6, i, i%4, i%5)
	}) + "```\n\nCan someone confirm that this is the same as WEB-8?"
	var list []*seedIssue
	add := func(key, typ, title, desc, status string, prio, est int, assignee string, f func(*seedIssue)) *seedIssue {
		is := &seedIssue{key: key, p: s.byKey[strings.Split(key, "-")[0]], typ: typ, title: title, desc: desc, status: status, priority: prio, estimate: max(est, 0), hasEst: est >= 0,
			reporterEmail: "ivar@northwind.test", assigneeMail: assignee, fixture: true}
		if f != nil {
			f(is)
		}
		if is.p != nil {
			list = append(list, is)
		}
		return is
	}
	add("WEB-1", "bug", title120, "The title of this issue has exactly 120 characters; lists must cut it and the page must wrap it.", "todo", 2, 3, "mia@northwind.test", nil)
	add("WEB-2", "bug", "Search for 'blåbærsyltetøy' finds nothing for æøå in names", "Reported by Ola: typing æ, ø or å in the search field returns no result, but the same words in Latin letters do.\n\nExpected: *Blåbær* and *Bjørn's* both match.", "backlog", 2, 2, "ola@northwind.test", nil)
	add("WEB-3", "task", "Empty on purpose", "", "backlog", 3, -1, "", func(i *seedIssue) { i.bare = true })
	add("WEB-4", "task", "Rename the legacy cookie banner key", "Takes no time at all: a real zero-point issue, not an unestimated one.", "todo", 3, 0, "mia@northwind.test", nil)
	add("WEB-5", "bug", "Coupon field accepts expired codes", "The due date has passed. The check runs only in the browser.", "in_progress", 1, 2, "mia@northwind.test", func(i *seedIssue) { i.dueDays = days(-1) })
	add("WEB-6", "task", "=SUM(A1:A9) in exported cells must not run as a formula", "A cell that starts with `=`, `+`, `-` or `@` is a formula in a spreadsheet. The CSV export must quote it with a leading apostrophe.", "todo", 2, 2, "ola@northwind.test", nil)
	add("WEB-7", "epic", "Checkout rewrite", "## Goal\n\nOne checkout for all markets, with fewer steps and no page reloads.\n\nThe 220 stories under this epic are the whole plan; WEB-10 is the sibling epic for search.", "in_progress", 2, -1, "ivar@northwind.test", func(i *seedIssue) { i.dueDays = days(-10) })
	add("WEB-8", "story", "Discussion: new layout of the pricing page", "Product, design and support argue about the pricing page. Keep the thread here; decisions go into the description.", "todo", 3, 5, "mia@northwind.test", func(i *seedIssue) { i.commentN = 250 })
	add("WEB-9", "bug", "Retry storm in the billing worker under load", long80, "in_progress", 1, 8, "ola@northwind.test", func(i *seedIssue) {
		i.activeSprint = true
		i.extra = []fixtureComment{{"ola@northwind.test", code40}}
	})
	e10 := add("WEB-10", "epic", "Faster search", "## Goal\n\nSearch answers in under 200 ms for the largest account.\n\nStarts with WEB-11 (measure) and WEB-12 (index).", "in_progress", 2, -1, "ivar@northwind.test", func(i *seedIssue) { i.dueDays = days(30) })
	add("WEB-11", "task", "Measure search latency on the biggest account", "Before we change the index we need numbers. Ola has the export from the staging site.\n\n- [x] Pick the ten slowest queries\n- [ ] Record p50 and p95", "done", 2, 2, "ola@northwind.test", func(i *seedIssue) {
		i.parentKey = "WEB-10"
		i.extra = []fixtureComment{{"ola@northwind.test", "Numbers are in the sheet. p95 is 1.4 s, which is why WEB-12 matters."}, {"mia@northwind.test", "Thanks Ola. I will start WEB-12 once the sprint begins."}}
	})
	add("WEB-12", "story", "Add a search index for issue titles and descriptions", "As a project lead I want to find an issue by a word from its description.\n\n## Acceptance criteria\n\n- [ ] Titles and descriptions are indexed\n- [ ] The index is rebuilt after an import", "in_progress", 2, 8, "mia@northwind.test", func(i *seedIssue) {
		i.parentKey = "WEB-10"
		i.activeSprint = true
		i.extra = []fixtureComment{{"ivar@northwind.test", "Mia, please keep it behind a flag until WEB-11 shows a real gain."}}
	})
	add("WEB-13", "story", "Show the matching words in the search results", "Highlight the words that matched, as the other search engines do.", "backlog", 3, 3, "", func(i *seedIssue) { i.parentKey = "WEB-10" })
	_ = e10
	// The five that enter "In review" on the last working day: WEB's active sprint has exactly these
	// in review at today, at its limit of five.
	for k, r := range []struct{ typ, title, desc, who string }{
		{"story", "Remember the last used payment method", "Returning customers pick the card they used last time by default.", "mia@northwind.test"},
		{"bug", "Basket badge shows 0 after a page reload", "The count comes back only after the next change to the basket.\n\n## Steps to reproduce\n\n1. Add two items\n2. Reload the page", "ola@northwind.test"},
		{"task", "Move the coupon check to the server", "WEB-5 showed that the browser check alone is not enough.", "mia@northwind.test"},
		{"story", "Show delivery dates per item in the order summary", "Split shipments need a date per line, not one for the order.", "ivar@northwind.test"},
		{"task", "Log slow checkout steps", "Anything above 800 ms goes to the performance dashboard.", "ola@northwind.test"},
	} {
		slot := k + 1
		add(fmt.Sprintf("WEB-%d", 14+k), r.typ, r.title, r.desc, "review", 2, []int{3, 2, 2, 5, 1}[k], r.who, func(i *seedIssue) {
			i.activeSprint = true
			i.reviewSlot = slot
		})
	}
	add("API-1", "task", "Rotate partner API keys", "Partners must get new keys without downtime. Blocked until the three issues that block it are done.", "todo", 1, 5, "mia@northwind.test", func(i *seedIssue) { i.blockedBy = []string{"API-2", "API-3", "API-4"} })
	add("API-2", "task", "Let a partner hold two keys at once", "The old key must keep working for 30 days.", "in_progress", 2, 3, "mia@northwind.test", nil)
	add("API-3", "task", "Add a key age column to the partner admin", "", "todo", 3, 1, "ivar@northwind.test", nil)
	add("API-4", "task", "Write the key rotation runbook", "Steps for support: how to rotate, what to tell the partner, how to roll back.", "backlog", 3, 2, "ivar@northwind.test", nil)
	add("API-5", "epic", "Partner API v2", "## Goal\n\nA versioned API with stable pagination and signed webhooks. See API-6 and API-7.", "in_progress", 2, -1, "ivar@northwind.test", func(i *seedIssue) { i.dueDays = days(-20) })
	add("API-6", "story", "Cursor pagination for every list endpoint", "Offsets drift when rows are added. Cursors do not.", "in_progress", 2, 5, "mia@northwind.test", func(i *seedIssue) {
		i.parentKey = "API-5"
		i.activeSprint = true
		i.extra = []fixtureComment{{"mia@northwind.test", "Ada, can you confirm the partners accept a breaking change in the list shape? WEB-12 depends on the same field names."}}
	})
	add("API-7", "story", "Sign every webhook with a timestamp", "Receivers can reject replays older than five minutes.", "todo", 2, 3, "ola@northwind.test", func(i *seedIssue) { i.parentKey = "API-5" })
	add("API-8", "task", "Publish the v2 changelog", "", "backlog", 4, 1, "", func(i *seedIssue) { i.parentKey = "API-5" })
	add("MOB-1", "epic", "Offline mode", "## Goal\n\nThe app opens and shows the last data without a network.", "in_progress", 2, -1, "tora@northwind.test", func(i *seedIssue) { i.dueDays = days(45) })
	add("MOB-2", "story", "Queue edits while offline", "Edits are sent in order when the connection returns.", "in_progress", 2, 8, "ola@northwind.test", func(i *seedIssue) { i.parentKey = "MOB-1"; i.activeSprint = true })
	add("MOB-3", "task", "Decide what to cache", "Tora wants a list of screens first; see MOB-2.", "todo", 3, 2, "tora@northwind.test", func(i *seedIssue) { i.parentKey = "MOB-1" })

	add("LAB-1", "task", "Try voice input for the offline queue", "A private experiment of the mobile team: does voice input make the queue faster to fill? See MOB-2.", "in_progress", 3, 3, "tora@northwind.test", nil)
	add("LAB-2", "story", "Sketch a map view of nearby offices", "Only the lab sees this. Keep it small.", "todo", 4, 2, "tora@northwind.test", nil)

	// The first twelve requests of the three customers: Gus has five open, Hanne four and Liam three
	// (the open ones that wait in the triage queue included).
	reqs := []struct {
		who, title string
		queued     bool
	}{
		{"gus@fjordbank.test", "Invoices cannot be exported to CSV", false}, {"gus@fjordbank.test", "Login code arrives after ten minutes", false},
		{"gus@fjordbank.test", "Our logo is missing in the PDF", false}, {"gus@fjordbank.test", "Can two people share one seat?", true}, {"gus@fjordbank.test", "Dashboard is empty since Monday", true},
		{"hanne@nordkraft.test", "Wrong VAT on the November invoice", false}, {"hanne@nordkraft.test", "Please add a second admin", false},
		{"hanne@nordkraft.test", "Webhook sends the event twice", false}, {"hanne@nordkraft.test", "Is there a Norwegian manual?", true},
		{"liam@bergenmedia.test", "Report scheduler skips Sundays", false}, {"liam@bergenmedia.test", "Cannot change the billing address", false}, {"liam@bergenmedia.test", "Export from yesterday is incomplete", true},
	}
	for i, r := range reqs {
		status := []string{"ready", "doing"}[i%2]
		is := add("SUP-?", "task", r.title, "", status, 2, -1, "", func(i *seedIssue) {})
		is.key = ""
		is.reporterEmail = r.who
		is.recent = 1 + (i*2)%14
		is.untriaged = r.queued
		if r.queued {
			is.status = "ready"
		} else {
			is.assigneeMail = "ivar@northwind.test"
		}
	}
	// Early fixtures are created in list order on the first days of the window.
	n := 0
	for _, is := range list {
		if is.recent == 0 {
			is.created = at(s.start, 8, 0).Add(time.Duration(n) * 11 * time.Minute)
			n++
		}
	}
	return list
}

// reviewLife: one of the five review fixtures is planned soon after it was written, started four
// working days before the last one and sent to review on the last working day.
func (s *seeder) reviewLife(is *seedIssue) {
	p, last := is.p, s.lastWorkingDay()
	actor := is.reporter
	if is.assignee != 0 {
		actor = is.assignee
	}
	planned := workTime(is.created.Add(26 * time.Hour))
	started := workTime(at(last.AddDate(0, 0, -6), 9, 10*is.reviewSlot))
	review := at(last, 10, 20*is.reviewSlot%60).Add(time.Duration(is.reviewSlot/3) * time.Hour)
	is.steps = []seedStep{
		{planned, "status", p.flow[0].key, "todo", actor},
		{started, "status", "todo", "in_progress", actor},
		{review, "status", "in_progress", "review", actor},
	}
	is.status, is.started, is.closed, is.resolution, is.updated = "review", started, time.Time{}, "", review
}

// forceTodo gives an issue the short life of one planned and never started.
func (s *seeder) forceTodo(is *seedIssue) {
	actor := is.reporter
	is.steps = []seedStep{{workTime(is.created.Add(26 * time.Hour)), "status", is.p.initial(), "todo", actor}}
	is.status, is.started, is.closed, is.resolution = "todo", time.Time{}, time.Time{}, ""
	is.due = ""
}

// demoScript shapes the generated issues around the demo fixtures of plan section 3.
func (s *seeder) demoScript(keys map[string]*seedIssue) {
	web := s.byKey["WEB"]
	if web == nil {
		return
	}
	// No generated WEB issue enters "In review" in the last three working days (the replay keeps
	// to that too: step skips such a move).
	from := s.reviewCutoff()
	for _, is := range s.issues {
		if is.p != web || is.fixture {
			continue
		}
		for k := 0; k < len(is.steps); k++ {
			st := is.steps[k]
			if st.field == "status" && st.new == "review" && !st.at.Before(from) && k+1 < len(is.steps) && is.steps[k+1].field == "status" {
				is.steps[k+1].old = st.old
				is.steps = append(is.steps[:k], is.steps[k+1:]...)
				is.version--
			}
		}
	}
	// Mia has six open WEB bugs: three in the active sprint, three with the label customer.
	mia, ola := s.who("mia@northwind.test"), s.who("ola@northwind.test")
	openBug := func(is *seedIssue) bool {
		return is.p == web && is.typ == "bug" && !is.untriaged && !is.bare && web.category(is.status) != "done"
	}
	// WEB-311 (full seed) is one of them, in "To do" with its "Start work" transition; API-87 is open.
	if is := keys["WEB-311"]; is != nil && !is.fixture && !is.untriaged {
		if is.typ == "epic" { // its children lose their epic
			for _, c := range s.issues {
				if c.parent == is {
					c.parent = nil
				}
			}
		}
		is.parent = nil
		is.typ, is.assignee = "bug", mia
		is.watchers = append(is.watchers, mia)
		s.forceTodo(is)
	}
	if is := keys["API-87"]; is != nil && !is.fixture && !is.untriaged && is.p.category(is.status) == "done" {
		s.forceTodo(is)
	}
	var six []*seedIssue
	for _, k := range []string{"WEB-1", "WEB-5", "WEB-311"} {
		if is := keys[k]; is != nil && openBug(is) {
			six = append(six, is)
		}
	}
	inSix := func(x *seedIssue) bool {
		for _, is := range six {
			if is == x {
				return true
			}
		}
		return false
	}
	for _, is := range s.issues {
		if openBug(is) && !is.fixture && is.assignee == mia && !inSix(is) {
			if len(six) < 6 {
				six = append(six, is)
			} else {
				is.assignee = ola
			}
		}
	}
	for _, is := range s.issues {
		if len(six) >= 6 {
			break
		}
		if openBug(is) && !is.fixture && is.assignee != mia && is.reviewSlot == 0 {
			is.assignee = mia
			is.watchers = append(is.watchers, mia)
			six = append(six, is)
		}
	}
	customer := int64(0)
	for k, l := range labelSeeds {
		if l.Name == "customer" {
			customer = web.labels[k]
		}
	}
	for k, is := range six {
		inSprint := k == 1 || k == 2 || k == 3 // WEB-5 and the next two
		is.activeSprint, is.noSprint = inSprint, !inSprint
		var labels []int64
		for _, l := range is.labels {
			if l != customer {
				labels = append(labels, l)
			}
		}
		if k == 0 || k == 4 || k == 5 {
			labels = append(labels, customer)
		}
		is.labels = labels
	}
}

// reviewCutoff is the start of the last three working days.
func (s *seeder) reviewCutoff() time.Time {
	from := s.today
	for n := 0; n < 3; {
		from = from.AddDate(0, 0, -1)
		if from.Weekday() != time.Saturday && from.Weekday() != time.Sunday {
			n++
		}
	}
	return from
}
