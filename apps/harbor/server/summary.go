package main

import "regexp"

// The log keeps a summary as one English sentence, and the pages of a record and the audit log show
// it. summaryText gives the sentences the application writes itself in both languages; what a person
// wrote (the reason of an action is the summary of its row) is shown as it is, so a sentence about a
// document is known by the document's number after it.

const documentNumber = `([A-Z]{2,5}-\S+)`

var summaryTexts = func() []summaryPattern {
	out := []summaryPattern{
		{regexp.MustCompile(`^Created (.+)$`), "Created $1", "Opprettet $1"},
		{regexp.MustCompile(`^1 prices$`), "1 price", "1 pris"},
		{regexp.MustCompile(`^1 prices adjusted$`), "1 price adjusted", "1 pris justert"},
		{regexp.MustCompile(`^1 lines$`), "1 line", "1 linje"},
		{regexp.MustCompile(`^(\d+) prices$`), "$1 prices", "$1 priser"},
		{regexp.MustCompile(`^(\d+) prices adjusted$`), "$1 prices adjusted", "$1 priser justert"},
		{regexp.MustCompile(`^(\d+) lines$`), "$1 lines", "$1 linjer"},
		{regexp.MustCompile(`^Reorder points$`), "Reorder points", "Bestillingspunkter"},
		{regexp.MustCompile(`^Matching tolerances$`), "Matching tolerances", "Avviksgrenser"},
		{regexp.MustCompile(`^Receivables report, 1 customers$`), "Receivables report, 1 customer", "Rapport over kundefordringer, 1 kunde"},
		{regexp.MustCompile(`^Receivables report, (\d+) customers$`), "Receivables report, $1 customers", "Rapport over kundefordringer, $1 kunder"},
		{regexp.MustCompile(`^(\S+): internal comment$`), "$1: internal comment", "$1: intern kommentar"},
		{regexp.MustCompile(`^(\S+): shared comment$`), "$1: shared comment", "$1: delt kommentar"},
		{regexp.MustCompile(`(?s)^(\d+ × .+) released: (.*)$`), "$1 released: $2", "$1 frigitt: $2"},
		{regexp.MustCompile(`(?s)^(\d+ × .+) moved here from (\S+): (.*)$`), "$1 moved here from $2: $3", "$1 flyttet hit fra $2: $3"},
		{regexp.MustCompile(`(?s)^(\d+ × .+) moved to (\S+): (.*)$`), "$1 moved to $2: $3", "$1 flyttet til $2: $3"},
	}
	for _, x := range [][2]string{
		{"Submitted", "Sendte inn"}, {"Approved", "Godkjente"}, {"Rejected", "Avslo"}, {"Declined", "Avslo"}, {"Sent", "Sendte"}, {"Expired", "Utløpt:"},
		{"Accepted", "Aksepterte"}, {"Confirmed", "Bekreftet"}, {"Closed", "Lukket"}, {"Fulfilment started", "Startet levering av"}, {"Fulfilled", "Fullførte"},
		{"Placed", "Bestilte"}, {"Acknowledged", "Bekreftet"}, {"Received", "Mottok"}, {"Planned", "Planla"}, {"Picking", "Plukker"}, {"Packed", "Pakket"},
		{"Dispatched", "Sendte"}, {"Delivered", "Leverte"}, {"Issued", "Utstedte"}, {"Matched", "Avstemte"}, {"Settled", "Gjorde opp"}, {"Part payment on", "Delbetaling på"},
	} {
		out = append(out, summaryPattern{regexp.MustCompile(`^` + x[0] + ` ` + documentNumber + `$`), x[0] + " $1", x[1] + " $1"})
	}
	return out
}()

type summaryPattern struct {
	is     *regexp.Regexp
	en, nb string
}

var stagedFile = regexp.MustCompile(`^Staged (.+)$`)

// switchedUser is "Sam switched to Ellis (auditor)", with the role as its code.
var switchedUser = regexp.MustCompile(`^(.+) switched to (.+) \((\S+)\)$`)

func summaryText(action, stored string) string {
	if action == "stage-upload" {
		return say(stagedFile.ReplaceAllString(stored, "Uploaded $1"), stagedFile.ReplaceAllString(stored, "Lastet opp $1"))
	}
	if action == "auth.switch" {
		if who := switchedUser.FindStringSubmatch(stored); who != nil {
			return sayf("%s switched to %s (%s)", "%s byttet til %s (%s)", who[1], who[2], codeName(who[3]))
		}
	}
	for _, p := range summaryTexts {
		if p.is.MatchString(stored) {
			return say(p.is.ReplaceAllString(stored, p.en), p.is.ReplaceAllString(stored, p.nb))
		}
	}
	return stored
}
