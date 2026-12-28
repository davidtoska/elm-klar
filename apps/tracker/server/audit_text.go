package main

import (
	"database/sql/driver"
	"regexp"
	"strings"

	"modernc.org/sqlite"
)

// The audit log keeps one sentence for each change, in English: the row is the record, and it is the
// same for everyone. A Norwegian reader gets the sentence from the rules below, in the list, in its
// search and in the CSV, also for the rows of klar, of the seed and of older versions. A sentence with
// no rule stays as it is, and newApp in harness_test.go fails when a test leaves one behind.

// sentenceRule turns the sentences of one entity that match a pattern into Norwegian. $1 to $5 in nb are
// the groups of the pattern; words holds the group's translation, nil for a name that stays.
type sentenceRule struct {
	pattern *regexp.Regexp
	nb      string
	words   []func(string) string
}

// keyGroup is an issue key such as WEB-12.
const keyGroup = `([A-Z][A-Z0-9]*-\d+)`

func vocabulary(words map[string]string) func(string) string {
	return func(s string) string {
		if nb, ok := words[s]; ok {
			return nb
		}
		return s
	}
}

func count(one, many string) func(string) string {
	return func(n string) string {
		if n == "1" {
			return n + " " + one
		}
		return n + " " + many
	}
}

var (
	issuesNb   = count("sak", "saker")
	rowsNb     = count("rad", "rader")
	roleNb     = vocabulary(map[string]string{"guest": "gjest", "viewer": "leser", "member": "medlem", "lead": "leder", "admin": "administrator"})
	linkNb     = vocabulary(map[string]string{"blocks": "blokkerer", "duplicates": "dupliserer", "relates": "er relatert til"})
	triageNb   = vocabulary(map[string]string{"accept": "godtatt", "duplicate": "lukket som duplikat", "decline": "avvist"})
	priorityNb = map[string]string{"low": "lav", "medium": "middels", "high": "høy", "urgent": "haster", "-": "ingen"}
	valueNb    = vocabulary(map[string]string{"-": "ingen"})
	fieldNb    = vocabulary(map[string]string{"status": "status", "sprint": "sprint", "priority": "prioritet", "assignee": "ansvarlig", "assigneeId": "ansvarlig", "estimate": "estimat", "title": "tittel",
		"description": "beskrivelse", "type": "type", "labels": "etiketter", "release": "utgivelse", "parent": "epic", "startDate": "startdato", "dueDate": "frist"})
)

func rule(pattern, nb string, words ...func(string) string) sentenceRule {
	return sentenceRule{regexp.MustCompile(`(?s)^` + pattern + `$`), nb, words}
}

// sentenceRules holds the rules of each entity; the first that matches decides.
var sentenceRules = map[string][]sentenceRule{
	"user": {
		rule(`(.*) signed in`, "$1 logget inn"),
		rule(`(.*) signed out`, "$1 logget ut"),
		rule(`(.*) switched to (.*)`, "$1 byttet til $2"),
		rule(`Failed sign-in for (.*)`, "Mislykket innlogging for $1"),
		rule(`Created the user (.*) as (\w+)`, "Opprettet brukeren $1 som $2", nil, roleNb),
		rule(`Changed the user (.*)`, "Endret brukeren $1"),
		rule(`Deactivated the user (.*)`, "Deaktiverte brukeren $1"),
		rule(`Reactivated the user (.*)`, "Aktiverte brukeren $1 igjen"),
		rule(`Changed the role of (.*) from (\w+) to (\w+)`, "Endret rollen til $1 fra $2 til $3", nil, roleNb, roleNb),
		rule(`Changed own profile`, "Endret sin egen profil"),
	},
	"preferences": {
		rule(`Preferences changed`, "Endret innstillinger"),
		rule(`Changed preferences`, "Endret innstillinger"), // before klar kept them
	},
	"notification-settings": {rule(`Changed notification settings`, "Endret varslingsinnstillinger")},
	"notification": {
		rule(`Marked notifications read`, "Merket varsler som lest"),
		rule(`Dismissed notifications`, "Fjernet varsler"),
	},
	"issue": {
		rule(`Updated `+keyGroup, "Endret $1"),
		rule(`Created `+keyGroup+` (.*)`, "Opprettet $1 $2"),
		rule(`Moved `+keyGroup+` in the plan`, "Flyttet $1 i planen"),
		rule(`Moved `+keyGroup+` into (.*?) over its WIP limit: (.*)`, "Flyttet $1 til $2 over WIP-grensen: $3"),
		rule(`Moved `+keyGroup+` to (.*)`, "Flyttet $1 til $2"),
		rule(`Triaged `+keyGroup+`: (\w+)`, "Triagerte $1: $2", nil, triageNb),
		rule(`Watches `+keyGroup, "Følger $1"),
		rule(`Stopped watching `+keyGroup, "Sluttet å følge $1"),
		rule(`Undid the change of (\w+) on `+keyGroup, "Angret endringen av $1 på $2", fieldNb),
		rule(`Deleted for good `+keyGroup+` (.*)`, "Slettet $1 $2 for godt"),
		rule(`Deleted `+keyGroup+` (.*)`, "Slettet $1 $2"),
		rule(`Restored `+keyGroup+` (.*)`, "Gjenopprettet $1 $2"),
		rule(`Bulk changed (\d+) issues`, "Masseendret $1", issuesNb),
		rule(`Undid a bulk change of (\d+) issues`, "Angret en masseendring av $1", issuesNb),
		rule(`Exported (\d+) issues as CSV`, "Eksporterte $1 som CSV", issuesNb),
		rule(`Imported (\d+) issues from (.*), `+keyGroup+` to `+keyGroup, "Importerte $1 fra $2, $3 til $4", issuesNb),
		rule(keyGroup+`: priority (\S+) -> (\S+)`, "$1: prioritet $2 -> $3", nil, vocabulary(priorityNb), vocabulary(priorityNb)),
		rule(keyGroup+`: (\w+) (.*) -> (.*)`, "$1: $2 $3 -> $4", nil, fieldNb, valueNb, valueNb),
		rule(keyGroup+` was assigned to (.*)`, "$1 ble tildelt $2"),
		rule(`(.*) commented on `+keyGroup, "$1 kommenterte $2"),
		rule(`(.*) accepted `+keyGroup, "$1 godtok $2"),
		rule(`(.*) moved `+keyGroup+` to (.*)`, "$1 flyttet $2 til $3"),
	},
	"comment": {
		rule(`Commented on `+keyGroup, "Kommenterte $1"),
		rule(`Edited a comment on `+keyGroup, "Redigerte en kommentar på $1"),
		rule(`Deleted a comment on `+keyGroup, "Slettet en kommentar på $1"),
	},
	"attachment": {
		rule(`Attached (.*) to `+keyGroup, "La $1 ved $2"),
		rule(`Deleted (.*) from `+keyGroup, "Slettet $1 fra $2"),
	},
	"link": {
		rule(`Linked `+keyGroup+` (\w+) `+keyGroup, "Koblet $1 $2 $3", nil, linkNb),
		rule(`Removed the link `+keyGroup+` (\w+) `+keyGroup, "Fjernet koblingen $1 $2 $3", nil, linkNb),
	},
	"import": {
		rule(`Read (.*) for (\w+), (\d+) rows`, "Leste $1 for $2, $3", nil, nil, rowsNb),
		rule(`Chose the columns of (.*)`, "Valgte kolonnene i $1"),
	},
	"audit":  {rule(`Exported (\d+) audit rows as CSV`, "Eksporterte $1 av revisjonsloggen som CSV", rowsNb)},
	"report": {rule(`Exported the velocity of (.*) as CSV`, "Eksporterte farten til $1 som CSV")},
	"project": {
		rule(`Created project (.*)`, "Opprettet prosjektet $1"),
		rule(`Updated project (.*)`, "Endret prosjektet $1"),
		rule(`Archived project (.*)`, "Arkiverte prosjektet $1"),
		rule(`Unarchived project (.*)`, "Tok prosjektet $1 ut av arkivet"),
		rule(`WIP limit set: (.*) in (\w+) at (\d+)`, "WIP-grense satt: $1 i $2 til $3"),
	},
	"members": {rule(`Set (\d+) members on (\w+)`, "Satte $1 i $2", count("medlem", "medlemmer"))},
	"label": {
		rule(`Created label (.*)`, "Opprettet etiketten $1"),
		rule(`Renamed label (.*) to (.*)`, "Endret etiketten $1 til $2"),
		rule(`Deleted label (.*)`, "Slettet etiketten $1"),
	},
	"release": {
		rule(`Created release (.*)`, "Opprettet utgivelsen $1"),
		rule(`Updated release (.*)`, "Endret utgivelsen $1"),
		rule(`Released (.*) and moved (\d+) open issue\(s\)`, "Ga ut $1 og flyttet $2", nil, count("åpen sak", "åpne saker")),
	},
	"sprint": {
		rule(`Created sprint (.*)`, "Opprettet sprinten $1"),
		rule(`Updated sprint (.*)`, "Endret sprinten $1"),
		rule(`Set capacity of sprint (.*)`, "Satte kapasiteten i sprinten $1"),
		rule(`Started sprint (.*)`, "Startet sprinten $1"),
		rule(`Closed sprint (.*)`, "Avsluttet sprinten $1"),
		rule(`Started (.*) with (\d+) issues`, "Startet $1 med $2", nil, issuesNb),
		rule(`Closed (.*): (\d+) of (\d+) points, (\d+) issues carried`, "Avsluttet $1: $2 av $3, $4 flyttet videre", nil, nil, count("poeng", "poeng"), issuesNb),
	},
	"saved_view": {
		rule(`Saved view (.*)`, "Lagret visningen $1"),
		rule(`Updated view (.*)`, "Endret visningen $1"),
		rule(`Deleted view (.*)`, "Slettet visningen $1"),
		rule(`Ordered saved views`, "Endret rekkefølgen på lagrede visninger"),
	},
	"workflow": {rule(`Changed the workflow of (\w+) to (\d+) statuses and (\d+) transitions; (\d+) issue\(s\) moved`, "Endret arbeidsflyten til $1 til $2 og $3; $4 flyttet",
		nil, count("status", "statuser"), count("overgang", "overganger"), issuesNb)},
	"workspace": {rule(`Seeded (\d+) issues`, "La inn $1", issuesNb)},
	"system":    {rule(`Changed by (.*)`, "Endret av $1")},
	"request":   {rule(`(.*)`, "$1")},
}

// auditNb is the sentence of an audit row in Norwegian; the answer says whether a rule had it.
func auditNb(entity, summary string) (string, bool) {
	for _, r := range sentenceRules[entity] {
		m := r.pattern.FindStringSubmatch(summary)
		if m == nil {
			continue
		}
		pairs := []string{}
		for i, group := range m[1:] {
			if i < len(r.words) && r.words[i] != nil {
				group = r.words[i](group)
			}
			pairs = append(pairs, "$"+itoa(int64(i+1)), group)
		}
		return strings.NewReplacer(pairs...).Replace(r.nb), true
	}
	return summary, false
}

// The search of the audit list matches the sentence as the reader sees it.
func init() {
	sqlite.MustRegisterDeterministicScalarFunction("audit_nb", 2, func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
		entity, _ := args[0].(string)
		summary, _ := args[1].(string)
		text, _ := auditNb(entity, summary)
		return text, nil
	})
}
