package main

// Masking of events for the new API (rule R10, N6b). An event leaves the server through
// viewOccurrence: private events show time and "Private" to everyone below writer, and a
// free/busy calendar shows grey "Busy" blocks. The legacy viewEvent of model.go keeps its
// own shape for the Google-compatible routes (DEVIATION: the plan names the new function
// viewEvent too; the name was taken).

import (
	"strconv"
	"strings"
)

// Masking levels of an occurrence.
const (
	maskNone    = "none"
	maskPrivate = "private"
	maskBusy    = "busy"
)

// maskLevelOf decides how much of an event the viewer may see. An invited attendee reads
// the event whatever its visibility; everyone else below writer reads "Private" for a
// private event, and a free/busy reader reads only that the time is taken.
func maskLevelOf(role, visibility string) string {
	switch {
	case role == "freeBusyReader":
		return maskBusy
	case role == "attendee" || roleRank[role] >= roleRank["writer"]:
		return maskNone
	case visibility == "private":
		return maskPrivate
	}
	return maskNone
}

// occurrenceFacts is what viewOccurrence needs of one stored occurrence.
type occurrenceFacts struct {
	calendarID, eventID string
	startUTC, endUTC    int64
	allDay              bool
	invited             bool
	ownResponse         string
}

// viewOccurrence is the JSON of one occurrence for a viewer with the given role. say gives
// the words "Private" and "Busy" in the viewer's language.
func viewOccurrence(c *calendar, ev object, f occurrenceFacts, role string, say func(string) string) object {
	col := columnsOf(c, ev)
	level := maskLevelOf(role, col.visibility)
	item := object{
		"calendarId": f.calendarID, "eventId": f.eventID,
		"startMs": f.startUTC * 1000, "endMs": f.endUTC * 1000,
		"allDay": f.allDay, "zone": col.zone,
		"role": role, "invited": f.invited, "response": f.ownResponse, "masked": level,
		"title": "", "location": "", "organizer": "", "attendeeCount": 0,
		"status": "confirmed", "tentative": false, "transparent": col.transparent,
		"eventType": "default", "recurring": false, "moved": false, "hasRoom": false,
	}
	if f.allDay {
		item["from"] = isoOfDay(int(f.startUTC / 86400))
		item["to"] = isoOfDay(int(f.endUTC/86400) - 1)
	}
	switch level {
	case maskBusy:
		item["title"] = say("busy")
		item["response"] = ""
		return item
	case maskPrivate:
		item["title"] = say("private")
		item["response"] = ""
		return item
	}
	item["title"] = col.summary
	if code := str(ev["code"]); code != "" && strings.HasPrefix(c.ID, holidayCalendarPrefix) {
		item["holiday"] = code // the client writes the name in the reader's language
	}
	item["location"] = col.location
	if !f.invited {
		item["colorId"] = str(ev["colorId"]) // a guest sees it in the colour of the own calendar
	}
	item["organizer"] = col.organizer
	item["status"] = col.status
	item["tentative"] = col.status == "tentative"
	item["eventType"] = col.eventType
	item["recurring"] = col.rrule != "" || col.seriesID != ""
	item["moved"] = col.seriesID != ""
	item["seriesId"] = col.seriesID
	// N10: a changed occurrence says where it was ("moved from Tue 09:00"); a rule the
	// expander does not read makes the series read-only, with the raw rule to show.
	if col.seriesID != "" && col.originalStart != 0 && col.originalStart != col.start {
		item["originalStartMs"] = col.originalStart * 1000
	}
	if col.rrule != "" {
		if _, _, err := eventRule(stringsOf(ev["recurrence"]), seriesStartDay(col)); err != nil {
			item["unsupported"] = true
			item["rule"] = col.rrule
		}
	}
	people := 0 // a room is no guest: a move must not ask "1 guest will be asked to reply again"
	for _, p := range objects(ev["attendees"]) {
		if p["resource"] == true {
			item["hasRoom"] = true
		} else {
			people++
		}
	}
	item["attendeeCount"] = people
	return item
}

// applyColor gives an event its own colour, one of Google's eleven, or with an empty id the colour
// of its calendar again. A body without the field leaves it as it is.
func applyColor(ev object, id *string) {
	switch {
	case id == nil:
	case *id == "":
		delete(ev, "colorId")
	default:
		ev["colorId"] = *id
	}
}

func knownColor(id string) bool {
	n, err := strconv.Atoi(id)
	return id == "" || err == nil && n >= 1 && n <= 11 && strconv.Itoa(n) == id
}
