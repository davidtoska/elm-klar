package main

import (
	"encoding/json"
	"strings"
)

// The three seeded checklist templates (plan 3.1, 3.2). A definition is the app's own
// JSON: nodes {id, kind, title_en, title_nb} and edges {from, to, label, maxVisits}.

type defNode struct {
	ID    string `json:"id"`
	Kind  string `json:"kind"` // input, task, wait, decision, output
	TitEN string `json:"title_en"`
	TitNB string `json:"title_nb"`
}

type defEdge struct {
	From      string `json:"from"`
	To        string `json:"to"`
	Label     string `json:"label"`
	MaxVisits *int   `json:"maxVisits"`
}

type definition struct {
	Nodes []defNode `json:"nodes"`
	Edges []defEdge `json:"edges"`
}

// item is one piece of work of a stage; it becomes a task when the stage opens.
type item struct {
	ID    string `json:"id"`
	TitEN string `json:"title_en"`
	TitNB string `json:"title_nb"`
	Owner string `json:"owner"` // hr, it, manager, employee, payroll
	Due   int    `json:"dueOffsetDays"`
	Kind  string `json:"kind"` // tick, document, details, acknowledge
	Param string `json:"param"`
}

type templateSeed struct {
	kind, name, country string
	def                 definition
	items               map[string][]item
}

func one(n int) *int { return &n }

func onboardingDef() definition {
	return definition{
		Nodes: []defNode{
			{"start", "input", "Hired", "Ansatt"},
			{"before", "task", "Before the first day", "Før første dag"},
			{"wait", "wait", "Until the start date", "Til startdatoen"},
			{"day1", "task", "First day", "Første dag"},
			{"week1", "task", "First week", "Første uke"},
			{"month1", "task", "First month", "Første måned"},
			{"probation", "decision", "Probation", "Prøvetid"},
			{"done", "output", "Done", "Ferdig"},
		},
		Edges: []defEdge{
			{"start", "before", "", nil}, {"before", "wait", "", nil}, {"wait", "day1", "", nil},
			{"day1", "week1", "", nil}, {"week1", "month1", "", nil}, {"month1", "probation", "", nil},
			{"probation", "done", "Confirmed", nil},
			{"probation", "month1", "Extended", one(1)},
			{"probation", "done", "Ended", nil},
		},
	}
}

// paramNB is the text of an acknowledge task in Norwegian. The templates and the runs in the
// database hold one text (migration 9), so it is found by the English one; a parameter that is
// no text for people (the field of a details task) stays as it is.
func paramNB(param string) string {
	if param == "I have read the employee handbook and accept it." {
		return "Jeg har lest personalhåndboken og godtar den."
	}
	return param
}

func onboardingItems(extra bool) map[string][]item {
	before := []item{
		{"contract", "Sign the employment contract", "Signer arbeidsavtalen", "employee", -7, "tick", ""},
		{"bank", "Fill in bank details", "Fyll inn bankkonto", "employee", -3, "details", "bankAccount"},
		{"handbook", "Read and accept the employee handbook", "Les og godta personalhåndboken", "employee", -1, "acknowledge", "I have read the employee handbook and accept it."},
		{"laptop", "Order laptop and accounts", "Bestill pc og tilganger", "it", -5, "tick", ""},
	}
	if extra {
		before = append(before, item{"rtw", "Check the right to work", "Kontroller arbeidstillatelse", "hr", -3, "tick", ""})
	}
	return map[string][]item{
		"before": before,
		"day1": {
			{"welcome", "Welcome the new colleague", "Ønsk velkommen", "manager", 0, "tick", ""},
			{"desk", "Hand over laptop and access cards", "Utlever pc og adgangskort", "it", 0, "tick", ""},
		},
		"week1": {
			{"team", "Introduce the team", "Presenter teamet", "manager", 4, "tick", ""},
			{"security", "Complete security training", "Fullfør sikkerhetsopplæring", "employee", 5, "tick", ""},
			{"payroll", "Register for payroll", "Registrer i lønn", "payroll", 4, "tick", ""},
		},
		"month1": {
			{"goals", "Agree goals for the first 90 days", "Avtal mål for de første 90 dagene", "manager", 21, "tick", ""},
			{"benefits", "Review benefits and pension", "Gå gjennom fordeler og pensjon", "employee", 28, "tick", ""},
		},
	}
}

func offboardingDef() definition {
	return definition{
		Nodes: []defNode{
			{"start", "input", "Notice given", "Oppsigelse"},
			{"notice", "task", "Notice period", "Oppsigelsestid"},
			{"before", "task", "Before the last day", "Før siste dag"},
			{"wait", "wait", "Until the last day", "Til siste dag"},
			{"after", "task", "After the last day", "Etter siste dag"},
			{"done", "output", "Done", "Ferdig"},
		},
		Edges: []defEdge{
			{"start", "notice", "", nil}, {"notice", "before", "", nil}, {"before", "wait", "", nil},
			{"wait", "after", "", nil}, {"after", "done", "", nil},
		},
	}
}

func offboardingItems() map[string][]item {
	return map[string][]item{
		"notice": {
			{"handover", "Plan the handover of work", "Planlegg overlevering av arbeid", "manager", -14, "tick", ""},
			{"exit", "Hold the exit conversation", "Gjennomfør sluttsamtale", "hr", -10, "tick", ""},
		},
		"before": {
			{"return", "Return laptop and access cards", "Lever tilbake pc og adgangskort", "employee", -1, "tick", ""},
			{"address", "Confirm a forwarding address", "Bekreft ny postadresse", "employee", -3, "details", "address"},
		},
		"after": {
			{"accounts", "Close accounts and access", "Steng kontoer og tilganger", "it", 1, "tick", ""},
			{"final", "Run the final payroll", "Kjør sluttoppgjør", "payroll", 5, "tick", ""},
		},
	}
}

func templateSeeds() []templateSeed {
	return []templateSeed{
		{"onboarding", "Onboarding", "", onboardingDef(), onboardingItems(false)},
		{"onboarding", "Onboarding, United Kingdom", "GB", onboardingDef(), onboardingItems(true)},
		{"offboarding", "Offboarding", "", offboardingDef(), offboardingItems()},
	}
}

// migration9 is S17: checklist templates, runs, steps and tasks; the old single
// onboarding tasks (seed content) are dropped.
func migration9() string {
	var b strings.Builder
	b.WriteString(`
DROP TABLE onboarding_tasks;
CREATE TABLE checklist_templates(
	id INTEGER PRIMARY KEY,
	kind TEXT NOT NULL CHECK(kind IN ('onboarding','offboarding')),
	name TEXT NOT NULL,
	country TEXT NOT NULL DEFAULT '',
	definition TEXT NOT NULL,
	items TEXT NOT NULL,
	active INTEGER NOT NULL DEFAULT 1,
	version INTEGER NOT NULL DEFAULT 1,
	updated_at TEXT NOT NULL);
CREATE TABLE checklist_runs(
	id INTEGER PRIMARY KEY,
	template_id INTEGER NOT NULL REFERENCES checklist_templates(id),
	template_version INTEGER NOT NULL,
	definition TEXT NOT NULL,
	items TEXT NOT NULL,
	employee_id INTEGER NOT NULL REFERENCES employees(id),
	kind TEXT NOT NULL,
	anchor_date TEXT NOT NULL,
	status TEXT NOT NULL CHECK(status IN ('running','done','cancelled')),
	active_node TEXT NOT NULL,
	version INTEGER NOT NULL DEFAULT 1,
	started_at TEXT NOT NULL,
	finished_at TEXT NOT NULL DEFAULT '');
CREATE INDEX checklist_runs_status ON checklist_runs(status, anchor_date);
CREATE INDEX checklist_runs_employee ON checklist_runs(employee_id);
CREATE TABLE checklist_steps(
	run_id INTEGER NOT NULL REFERENCES checklist_runs(id),
	seq INTEGER NOT NULL,
	node_id TEXT NOT NULL,
	outcome TEXT NOT NULL,
	label TEXT NOT NULL DEFAULT '',
	by_id INTEGER NOT NULL DEFAULT 0,
	at TEXT NOT NULL,
	PRIMARY KEY(run_id, seq));
CREATE TABLE checklist_tasks(
	id INTEGER PRIMARY KEY,
	run_id INTEGER NOT NULL REFERENCES checklist_runs(id),
	node_id TEXT NOT NULL,
	item_id TEXT NOT NULL,
	title_en TEXT NOT NULL,
	title_nb TEXT NOT NULL,
	owner TEXT NOT NULL,
	assignee_id INTEGER,
	due_date TEXT NOT NULL,
	kind TEXT NOT NULL,
	param TEXT NOT NULL DEFAULT '',
	status TEXT NOT NULL CHECK(status IN ('open','done','skipped')),
	done_by INTEGER NOT NULL DEFAULT 0,
	done_at TEXT NOT NULL DEFAULT '',
	note TEXT NOT NULL DEFAULT '',
	version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX checklist_tasks_assignee ON checklist_tasks(assignee_id, status, due_date);
CREATE INDEX checklist_tasks_node ON checklist_tasks(run_id, node_id);
`)
	for _, t := range templateSeeds() {
		def, _ := json.Marshal(t.def)
		its, _ := json.Marshal(t.items)
		b.WriteString("INSERT INTO checklist_templates(kind,name,country,definition,items,updated_at) VALUES('" + t.kind + "','" + quote(t.name) + "','" + t.country + "','" + quote(string(def)) + "','" + quote(string(its)) + "','2026-12-01T00:00:00Z');\n")
	}
	return b.String()
}

func quote(s string) string { return strings.ReplaceAll(s, "'", "''") }
