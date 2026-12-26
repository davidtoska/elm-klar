package main

// The words of the CSV files: what a page says instead of an internal code, in the reader's language.
// TestFilesSayTheWordsOfThePage reads the client's texts and fails when the two differ.

import "strings"

type wordList map[string][2]string

var (
	featureWords = wordList{
		"video": {"Video", "Video"}, "screen": {"Screen", "Skjerm"}, "whiteboard": {"Whiteboard", "Tavle"},
		"phone": {"Phone", "Telefon"}, "accessible": {"Step-free", "Trinnfri"},
	}
	policyWords = wordList{
		"open": {"Everybody", "Alle"}, "approval": {"Needs approval", "Krever godkjenning"}, "restricted": {"Some departments", "Noen avdelinger"},
	}
	replyWords = wordList{
		"needsAction": {"Not answered", "Ikke besvart"}, "accepted": {"Yes", "Ja"}, "tentative": {"Maybe", "Kanskje"}, "declined": {"No", "Nei"},
	}
	entityWords = wordList{
		"event": {"Event", "Hendelse"}, "person": {"Person", "Person"}, "room": {"Room", "Rom"}, "booking": {"Booking page", "Bestillingsside"},
		"site": {"Site", "Sted"}, "organisation": {"Organisation", "Organisasjon"}, "calendar": {"Calendar", "Kalender"}, "task": {"Task", "Oppgave"},
		"user": {"Own settings", "Egne innstillinger"}, "savedViews": {"Saved views", "Lagrede visninger"}, "request": {"Request", "Forespørsel"},
	}
	actionWords = wordList{
		"room.create":         {"Added a room", "La til et rom"},
		"room.update":         {"Changed a room", "Endret et rom"},
		"booking.create":      {"Booked a time", "Bestilte en tid"},
		"booking.move":        {"Moved a booking", "Flyttet en bestilling"},
		"booking.cancel":      {"Cancelled a booking", "Avlyste en bestilling"},
		"booking.page.create": {"Made a booking page", "Laget en bestillingsside"},
		"booking.page.update": {"Changed a booking page", "Endret en bestillingsside"},
		"booking.page.open":   {"Opened a booking page", "Åpnet en bestillingsside"},
		"booking.page.close":  {"Closed a booking page", "Stengte en bestillingsside"},
		"booking.page.delete": {"Deleted a booking page", "Slettet en bestillingsside"},
		"feed.create":         {"Gave a calendar an address", "Ga en kalender en adresse"},
		"feed.remove":         {"Took away an address", "Fjernet en adresse"},
		"delegate.add":        {"Named a delegate", "Valgte en stedfortreder"},
		"delegate.remove":     {"Ended a delegation", "Avsluttet et stedfortrederskap"},
		"event.create":        {"Created an event", "Opprettet en hendelse"},
		"event.update":        {"Changed an event", "Endret en hendelse"},
		"event.cancel":        {"Cancelled an event", "Avlyste en hendelse"},
		"event.delete":        {"Cancelled a date", "Avlyste en dato"},
		"event.respond":       {"Replied to an invitation", "Svarte på en invitasjon"},
		"event.undo":          {"Undid a change", "Angret en endring"},
		"room.accepted":       {"Approved a room request", "Godkjente en romforespørsel"},
		"room.declined":       {"Declined a room request", "Avslo en romforespørsel"},
		"room.checkIn":        {"Checked in at a room", "Sjekket inn på et rom"},
		"room.released":       {"Gave a room back", "Frigjorde et rom"},
		"person.create":       {"Added a person", "La til en person"},
		"person.update":       {"Changed a person", "Endret en person"},
		"person.offboard":     {"Deactivated a person", "Deaktiverte en person"},
		"person.workingHours": {"Changed working hours", "Endret arbeidstid"},
		"site.create":         {"Added a site", "La til et sted"},
		"site.update":         {"Changed a site", "Endret et sted"},
		"organisation.update": {"Changed the organisation", "Endret organisasjonen"},
		"settings.update":     {"Changed own settings", "Endret egne innstillinger"},
		"preferences.update":  {"Changed own display", "Endret egen visning"},
		"savedViews.update":   {"Changed saved views", "Endret lagrede visninger"},
		"legacy.post":         {"Created in a calendar", "Opprettet i en kalender"},
		"legacy.delete":       {"Deleted in a calendar", "Slettet i en kalender"},
		"legacy.patch":        {"Changed a calendar", "Endret en kalender"},
		"legacy.put":          {"Changed a calendar", "Endret en kalender"},
		"work.":               {"Changed a task", "Endret en oppgave"},
	}
)

// word is the text of a code; a code without one is written as it is, as the page does.
func (c *Ctx) word(words wordList, code string) string {
	texts, ok := words[code]
	if !ok {
		return code
	}
	if c.lang == "nb" {
		return texts[1]
	}
	return texts[0]
}

func (c *Ctx) wordsOf(words wordList, codes []string) string {
	out := make([]string, 0, len(codes))
	for _, code := range codes {
		out = append(out, c.word(words, code))
	}
	return strings.Join(out, ", ")
}

// actionWord: every write of the workplace changes a task.
func (c *Ctx) actionWord(action string) string {
	if strings.HasPrefix(action, "work.") {
		action = "work."
	}
	return c.word(actionWords, action)
}
