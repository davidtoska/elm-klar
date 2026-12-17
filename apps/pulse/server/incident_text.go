package main

import (
	"regexp"
	"strings"
)

// Timeline events that the system wrote are stored in English with their data beside them. A person
// who reads in Bokmål gets the same sentence in Bokmål: the stored text is rewritten when it is sent
// (notes and public updates are what people wrote and are never touched).

type eventRule struct {
	re *regexp.Regexp
	to string
}

var eventRulesNB = func() []eventRule {
	pairs := [][2]string{
		{`^(.+) acknowledged the incident$`, `$1 bekreftet hendelsen`},
		{`^Mitigated$`, `Begrenset`},
		{`^Resolved$`, `Løst`},
		{`^Opened from an alert$`, `Åpnet fra et varsel`},
		{`^Opened by alert: (.+) is firing on (.+)$`, `Åpnet av varsel: $1 utløses på $2`},
		{`^Opened by alert: (.+)$`, `Åpnet av varsel: $1`},
		{`^(.+) error rate is above its threshold$`, `Feilraten for $1 er over terskelen`},
		{`^(.+) is firing on (.+)$`, `$1 utløses på $2`},
		{`^(.+) has recovered on (.+)$`, `$1 er friskmeldt på $2`},
		{`^All (\d+) alerts have recovered$`, `Alle $1 varsler er friskmeldt`},
		{`^The alert has recovered$`, `Varselet er friskmeldt`},
		{`^Reopened: the alert fired again$`, `Gjenåpnet: varselet utløstes igjen`},
		{`^Reopened: (.+)$`, `Gjenåpnet: $1`},
		{`^(.+) reopened the incident$`, `$1 gjenåpnet hendelsen`},
		{`^Paged (.+) by push(.*)$`, `Varslet $1 med push$2`},
		{`^Paged (.+) by sms(.*)$`, `Varslet $1 med sms$2`},
		{`^Paged (.+) by phone(.*)$`, `Varslet $1 på telefon$2`},
		{`^Escalated to level (\d+)$`, `Eskalert til nivå $1`},
		{`^Level (\d+) skipped: nobody is on call on (.+)$`, `Nivå $1 hoppet over: ingen har vakt på $2`},
		{`^Level (\d+) skipped: nobody is on call$`, `Nivå $1 hoppet over: ingen har vakt`},
		{`^No level has anyone left to page$`, `Ingen nivåer har flere å varsle`},
		{`^Declared by (.+)$`, `Erklært av $1`},
		{`^Title changed to: (.+)$`, `Tittel endret til: $1`},
		{`^Services: (.+)$`, `Tjenester: $1`},
		{`^Merged into (.+)$`, `Slått sammen med $1`},
		{`^(.+) was merged into this incident$`, `$1 ble slått sammen med denne hendelsen`},
		{`^(.+) is now commander$`, `$1 er nå leder`},
		{`^(.+) is now comms$`, `$1 er nå kommunikasjonsansvarlig`},
		{`^Cleared the commander$`, `Leder er fjernet`},
		{`^Cleared the comms$`, `Kommunikasjonsansvarlig er fjernet`},
		{`^Rolled back (.+) of (.+)$`, `Rullet tilbake $1 av $2`},
	}
	out := make([]eventRule, len(pairs))
	for i, p := range pairs {
		out[i] = eventRule{regexp.MustCompile(p[0]), p[1]}
	}
	return out
}()

var severityChange = regexp.MustCompile(`^Severity changed from (\w+) to (\w+)$`)

// eventText is the body of a timeline event in the reader's language.
func eventText(nb bool, kind, body string) string {
	if !nb || kind == "note" || kind == "update" {
		return body
	}
	if m := severityChange.FindStringSubmatch(body); m != nil {
		return "Alvorlighet endret fra " + strings.ToUpper(m[1]) + " til " + strings.ToUpper(m[2])
	}
	for _, r := range eventRulesNB {
		if r.re.MatchString(body) {
			return r.re.ReplaceAllString(body, r.to)
		}
	}
	return body
}

// localEvent rewrites a system event's body for the request's language.
func (c *Ctx) localEvent(e eventOut) eventOut {
	e.Body = eventText(c.Say("en", "nb") == "nb", e.Kind, e.Body)
	return e
}
