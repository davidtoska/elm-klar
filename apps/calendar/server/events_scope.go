package main

// Series scopes and Undo (N10, plan section 5 A and B). PATCH and DELETE of api/events take
// `scope` (all, this, following) and `originalStartMs` (the occurrence's start); PATCH also
// takes `undoOf`, the Idempotency-Key of an earlier write of the same user, accepted for 60
// seconds. Every write here keeps a snapshot of what it changed in its audit detail
// (`before`, `exceptionBefore`, `created`, `responses`), and Undo restores from that.

import (
	"database/sql"
	"encoding/json"
	"errors"
	"strconv"
	"strings"
	"time"
)

// undoWindow is how long a write can be undone.
const undoWindow = 60 * time.Second

// occurrenceAt checks that the series has an occurrence starting at originalStartMs and
// returns its start, its local day number in the event's zone and its length.
func occurrenceAt(c *Ctx, cal *calendar, master object, originalStartMs int64) (start int64, day int, length int64, err error) {
	start = originalStartMs / 1000
	var end int64
	err = c.tx.QueryRow("SELECT end_utc FROM occurrences WHERE calendar_id=? AND event_id=? AND start_utc=?", cal.ID, str(master["id"]), start).Scan(&end)
	col := columnsOf(cal, master)
	if errors.Is(err, sql.ErrNoRows) {
		// an occurrence that is already an exception is still addressed by its original start
		var n int
		err = c.tx.QueryRow("SELECT COUNT(*) FROM events WHERE calendar_id=? AND series_id=? AND original_start_utc=?", cal.ID, str(master["id"]), start).Scan(&n)
		if err == nil && n == 0 {
			return 0, 0, 0, fieldProblem(c, map[string]string{"originalStartMs": c.say("occurrenceUnknown")})
		}
		end = start + col.end - col.start
	}
	if err != nil {
		return 0, 0, 0, err
	}
	if col.allDay {
		return start, int(start / 86400), end - start, nil
	}
	day, _ = localDay(location(col.zone), start)
	return start, day, end - start, nil
}

// seriesStartDay is the local day of a series' first occurrence.
func seriesStartDay(col eventColumns) int {
	if col.allDay {
		return int(col.start / 86400)
	}
	day, _ := localDay(location(col.zone), col.start)
	return day
}

// compactDay is a day number as RRULE/EXDATE date text: 20270310.
func compactDay(day int) string { return strings.ReplaceAll(isoOfDay(day), "-", "") }

// withRuleEnd replaces the COUNT and UNTIL parts of a rule with one end part.
func withRuleEnd(rule, end string) string {
	kept := []string{}
	for _, part := range strings.Split(rule, ";") {
		if part == "" || strings.HasPrefix(part, "COUNT=") || strings.HasPrefix(part, "UNTIL=") {
			continue
		}
		kept = append(kept, part)
	}
	return strings.Join(append(kept, end), ";")
}

// withExdate adds one date to a record's EXDATE lines.
func withExdate(ev object, col eventColumns, day int) {
	lines := stringsOf(ev["recurrence"])
	if col.allDay {
		lines = append(lines, "EXDATE;VALUE=DATE:"+compactDay(day))
	} else {
		_, second := localDay(location(col.zone), col.start)
		at := time.Unix(wallInstant(location(col.zone), day, second), 0).In(location(col.zone))
		lines = append(lines, "EXDATE;TZID="+col.zone+":"+at.Format("20060102T150405"))
	}
	ev["recurrence"] = lines
}

// bump marks a record as a new version.
func bump(c *Ctx, ev object) {
	ev["sequence"] = number(ev["sequence"]) + 1
	ev["updated"] = c.now().UTC().Format("2006-01-02T15:04:05.000Z")
	ev["etag"] = etag()
}

// responsesAt are the per-occurrence replies of a series at one start (for the Undo snapshot).
func responsesAt(c *Ctx, calID, eventID string, start int64) ([]object, error) {
	rows, err := c.tx.Query("SELECT email,response,comment FROM occurrence_responses WHERE calendar_id=? AND event_id=? AND original_start_utc=?", calID, eventID, start)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	found := []object{}
	for rows.Next() {
		var email, response, comment string
		if err = rows.Scan(&email, &response, &comment); err != nil {
			return nil, err
		}
		found = append(found, object{"eventId": eventID, "start": strconv.FormatInt(start, 10), "email": email, "response": response, "comment": comment})
	}
	return found, rows.Err()
}

// exceptionOf is the stored exception of a series at one original start, or nil.
func exceptionOf(c *Ctx, calID, masterID string, start int64) (object, error) {
	var id string
	err := c.tx.QueryRow("SELECT id FROM events WHERE calendar_id=? AND series_id=? AND original_start_utc=?", calID, masterID, start).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return eventByID(c.tx, calID, id)
}

// notifyGuests tells the other people of an event about a change of time or a cancellation.
func notifyGuests(c *Ctx, cal *calendar, ev object, code string, start int64) error {
	col := columnsOf(cal, ev)
	for _, p := range objects(ev["attendees"]) {
		if p["organizer"] == true || p["resource"] == true || strings.EqualFold(str(p["email"]), col.organizer) {
			continue
		}
		if err := notifyCode(c, str(p["email"]), code, str(ev["id"]), start, object{"title": col.summary, "calendarId": cal.ID, "by": c.user.Name, "reason": c.note}); err != nil {
			return err
		}
	}
	return nil
}

// resetReplies sets every reply but the organiser's to needsAction.
func resetReplies(ev object) {
	people := []object{}
	for _, p := range objects(ev["attendees"]) {
		q := copyObject(p)
		if q["organizer"] != true {
			q["responseStatus"] = "needsAction"
		}
		people = append(people, q)
	}
	if len(people) > 0 {
		ev["attendees"] = people
	}
}

// patchThis changes one occurrence: an exception is stored (or the existing one patched) and
// the master gets an EXDATE for the occurrence's date.
func patchThis(c *Ctx, cal *calendar, master object, in *eventInput) (any, error) {
	occStart, occDay, length, err := occurrenceAt(c, cal, master, in.OriginalStartMs)
	if err != nil {
		return nil, err
	}
	mcol := columnsOf(cal, master)
	in.Rrule = ""
	start, end, startUTC, endUTC, fields := shapeInput(c, in, mcol.zone)
	people, guestFields, err := expandGuests(c, in.Guests, mcol.organizer)
	if err != nil {
		return nil, err
	}
	for k, v := range guestFields {
		fields[k] = v
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	existing, err := exceptionOf(c, cal.ID, str(master["id"]), occStart)
	if err != nil {
		return nil, err
	}
	responses, err := responsesAt(c, cal.ID, str(master["id"]), occStart)
	if err != nil {
		return nil, err
	}
	detail := object{"scope": "this", "before": master, "responses": responses, "originalStart": occStart}
	var ev object
	if existing != nil {
		detail["exceptionBefore"] = existing
		ev = copyObject(existing)
		bump(c, ev)
	} else {
		ev = copyObject(master)
		delete(ev, "recurrence")
		ev["id"] = newID()
		ev["sequence"] = 0
		ev["etag"] = etag()
		ev["recurringEventId"] = str(master["id"])
		ev["originalStartTime"] = object{"dateTime": formatInZone(time.Unix(occStart, 0), mcol.zone), "timeZone": mcol.zone}
		if mcol.allDay {
			ev["originalStartTime"] = object{"date": isoOfDay(occDay)}
		}
		detail["created"] = str(ev["id"])
	}
	replies := map[string]object{}
	for _, p := range objects(ev["attendees"]) {
		replies[strings.ToLower(str(p["email"]))] = p
	}
	for _, r := range responses {
		replies[str(r["email"])] = object{"responseStatus": r["response"], "comment": r["comment"]}
	}
	applyInput(ev, in, start, end, people, mcol.organizer, str(obj(master["organizer"])["displayName"]))
	timeChanged := startUTC != occStart || endUTC-startUTC != length
	for _, p := range objects(ev["attendees"]) {
		if old, ok := replies[strings.ToLower(str(p["email"]))]; ok && p["organizer"] != true && !timeChanged {
			keepReply(p, old)
		}
	}
	if existing == nil {
		m := copyObject(master)
		withExdate(m, mcol, occDay)
		bump(c, m)
		if err = putEvent(c.tx, cal, m); err != nil {
			return nil, err
		}
	}
	if err = putEvent(c.tx, cal, ev); err != nil {
		return nil, err
	}
	if _, err = c.tx.Exec("DELETE FROM occurrence_responses WHERE calendar_id=? AND event_id=? AND original_start_utc=?", cal.ID, str(master["id"]), occStart); err != nil {
		return nil, err
	}
	detail["timeChanged"] = timeChanged
	if err = c.audit("event.update", "event", str(master["id"]), "Changed one occurrence of "+mcol.summary, detail); err != nil {
		return nil, err
	}
	if timeChanged {
		if err = notifyGuests(c, cal, ev, "event.timeChanged", startUTC); err != nil {
			return nil, err
		}
	}
	warnings, err := guestWarnings(c, cal, ev, people, startUTC, endUTC)
	if err != nil {
		return nil, err
	}
	return object{"event": editorView(c, cal, ev), "warnings": warnings}, nil
}

// splitSeries ends a series the day before an occurrence (the "following" step). It answers
// the old rule's spec and how many rule dates came before the occurrence.
func splitSeries(c *Ctx, cal *calendar, master object, occDay int) (*rrSpec, int, error) {
	col := columnsOf(cal, master)
	startDay := seriesStartDay(col)
	spec, err := parseRRule(startDay, col.rrule)
	if err != nil {
		return nil, 0, fieldProblem(c, map[string]string{"scope": c.say("ruleUnreadable")})
	}
	before, _ := spec.between(startDay, startDay, occDay-1)
	m := copyObject(master)
	lines := []string{"RRULE:" + withRuleEnd(col.rrule, "UNTIL="+compactDay(occDay-1))}
	for _, line := range stringsOf(master["recurrence"]) {
		if !strings.HasPrefix(line, "RRULE:") {
			lines = append(lines, line)
		}
	}
	m["recurrence"] = lines
	bump(c, m)
	return spec, len(before), putEvent(c.tx, cal, m)
}

// laterExceptions are the exceptions of a series dated on or after a start.
func laterExceptions(c *Ctx, calID, masterID string, from int64) ([]object, error) {
	records, _, err := scanRecords(c.tx.Query("SELECT calendar_id,record FROM events WHERE calendar_id=? AND series_id=? AND original_start_utc>=? ORDER BY original_start_utc", calID, masterID, from))
	return records, err
}

// patchFollowing splits the series at the occurrence and starts a new series there with the
// change. Exceptions and per-occurrence replies from the split on move to the new series.
func patchFollowing(c *Ctx, cal *calendar, master object, in *eventInput) (any, error) {
	occStart, occDay, _, err := occurrenceAt(c, cal, master, in.OriginalStartMs)
	if err != nil {
		return nil, err
	}
	mcol := columnsOf(cal, master)
	if occDay <= seriesStartDay(mcol) {
		in.Scope = "all"
		return nil, nil // the first occurrence: the caller treats it as "all"
	}
	start, end, startUTC, endUTC, fields := shapeInput(c, in, mcol.zone)
	people, guestFields, err := expandGuests(c, in.Guests, mcol.organizer)
	if err != nil {
		return nil, err
	}
	for k, v := range guestFields {
		fields[k] = v
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	spec, before, err := splitSeries(c, cal, master, occDay)
	if err != nil {
		return nil, err
	}
	if spec.end == rrAfter && in.Rrule == mcol.rrule {
		in.Rrule = withRuleEnd(in.Rrule, "COUNT="+strconv.Itoa(max(spec.count-before, 1)))
	}
	ev := copyObject(master)
	ev["id"] = newID()
	ev["iCalUID"] = str(ev["id"]) + "@calendar.local"
	ev["sequence"] = 0
	ev["etag"] = etag()
	applyInput(ev, in, start, end, people, mcol.organizer, str(obj(master["organizer"])["displayName"]))
	if in.Rrule != "" {
		lines := []string{"RRULE:" + in.Rrule}
		for _, day := range eventExdates(stringsOf(master["recurrence"])) {
			if day >= occDay {
				lines = append(lines, objectWithExdate(mcol, day)...)
			}
		}
		ev["recurrence"] = lines
	}
	timeChanged := startUTC != occStart || in.Rrule != mcol.rrule
	if timeChanged {
		resetReplies(ev)
	}
	if err = putEvent(c.tx, cal, ev); err != nil {
		return nil, err
	}
	moved, err := laterExceptions(c, cal.ID, str(master["id"]), occStart)
	if err != nil {
		return nil, err
	}
	for _, exc := range moved {
		exc["recurringEventId"] = str(ev["id"])
		if err = putEvent(c.tx, cal, exc); err != nil {
			return nil, err
		}
	}
	if _, err = c.tx.Exec("UPDATE occurrence_responses SET event_id=? WHERE calendar_id=? AND event_id=? AND original_start_utc>=?", str(ev["id"]), cal.ID, str(master["id"]), occStart); err != nil {
		return nil, err
	}
	if err = c.audit("event.update", "event", str(master["id"]), "Changed "+mcol.summary+" from "+isoOfDay(occDay), object{"scope": "following", "created": str(ev["id"]), "movedExceptions": len(moved)}); err != nil {
		return nil, err
	}
	if timeChanged {
		if err = notifyGuests(c, cal, ev, "event.timeChanged", startUTC); err != nil {
			return nil, err
		}
	}
	warnings, err := guestWarnings(c, cal, ev, people, startUTC, endUTC)
	if err != nil {
		return nil, err
	}
	return object{"event": editorView(c, cal, ev), "warnings": warnings}, nil
}

// objectWithExdate is the EXDATE line withExdate would add for a day.
func objectWithExdate(col eventColumns, day int) []string {
	ev := object{}
	withExdate(ev, col, day)
	return stringsOf(ev["recurrence"])
}

// patchScoped runs the series scopes of a PATCH before the plain path. It answers nil, nil
// when the plain path applies (after shifting a dragged occurrence of scope "all").
func patchScoped(c *Ctx, cal *calendar, existing object, in *eventInput) (any, error) {
	switch in.Scope {
	case "", "all", "this", "following":
	default:
		return nil, fieldProblem(c, map[string]string{"scope": c.say("fieldInvalid")})
	}
	if err := checkVersion(c, cal, existing, in.Version); err != nil {
		return nil, err
	}
	if columnsOf(cal, existing).rrule == "" || in.OriginalStartMs == 0 {
		return nil, nil // a single event or an exception: scope does not matter
	}
	switch in.Scope {
	case "this":
		return patchThis(c, cal, existing, in)
	case "following":
		answer, err := patchFollowing(c, cal, existing, in)
		if answer != nil || err != nil {
			return answer, err
		}
	}
	return nil, shiftForAll(c, cal, existing, in)
}

// shiftForAll turns a drag of one occurrence with scope "all" into the series' new start: the
// same wall-clock delta is applied to the first occurrence.
func shiftForAll(c *Ctx, cal *calendar, master object, in *eventInput) error {
	occStart, occDay, _, err := occurrenceAt(c, cal, master, in.OriginalStartMs)
	if err != nil {
		return err
	}
	col := columnsOf(cal, master)
	if col.allDay {
		from, ok1 := dayOfISO(in.From)
		to, ok2 := dayOfISO(in.To)
		if ok1 && ok2 {
			first := seriesStartDay(col)
			in.From, in.To = isoOfDay(first+from-occDay), isoOfDay(first+to-occDay)
		}
		return nil
	}
	zone := first(in.Zone, col.zone)
	loc := location(zone)
	s, ok1 := parseWall(in.Start, zone)
	e, ok2 := parseWall(in.End, zone)
	if !ok1 || !ok2 {
		return nil // shapeInput names the fields
	}
	newDay, newSecond := localDay(loc, s.Unix())
	oldDay, oldSecond := localDay(loc, occStart)
	delta := (newDay-oldDay)*86400 + newSecond - oldSecond
	firstDay, firstSecond := localDay(loc, col.start)
	total := firstDay*86400 + firstSecond + delta
	day := floorDiv(total, 86400)
	begin := time.Unix(wallInstant(loc, day, total-day*86400), 0)
	in.Start = begin.In(loc).Format("2006-01-02T15:04")
	in.End = begin.Add(e.Sub(s)).In(loc).Format("2006-01-02T15:04")
	return nil
}

// dropOrphans deletes (and audits) the exceptions of a series whose original date the rule no
// longer produces.
func dropOrphans(c *Ctx, cal *calendar, master object) error {
	col := columnsOf(cal, master)
	if col.rrule == "" {
		return nil
	}
	startDay := seriesStartDay(col)
	spec, err := parseRRule(startDay, col.rrule)
	if err != nil {
		return nil
	}
	exceptions, err := laterExceptions(c, cal.ID, str(master["id"]), -1<<62)
	if err != nil {
		return err
	}
	for _, exc := range exceptions {
		ecol := columnsOf(cal, exc)
		day, _ := localDay(location(col.zone), ecol.originalStart)
		if col.allDay {
			day = int(ecol.originalStart / 86400)
		}
		if produced, _ := spec.between(startDay, day, day); len(produced) > 0 || day == startDay {
			continue
		}
		if err = deleteEvent(c.tx, cal.ID, str(exc["id"])); err != nil {
			return err
		}
		if err = c.audit("event.delete", "event", str(exc["id"]), "Removed an exception the rule no longer produces", object{"series": str(master["id"]), "before": exc}); err != nil {
			return err
		}
	}
	return nil
}

// deleteScoped is DELETE with scope this or following on a series. It answers nil, nil when
// the plain cancel applies (no series, scope all, or the first occurrence with following).
func deleteScoped(c *Ctx, cal *calendar, master object, scope string, originalStartMs int64) (any, error) {
	mcol := columnsOf(cal, master)
	if mcol.rrule == "" || scope == "" || scope == "all" {
		return nil, nil
	}
	occStart, occDay, _, err := occurrenceAt(c, cal, master, originalStartMs)
	if err != nil {
		return nil, err
	}
	detail := object{"scope": scope, "before": master, "originalStart": occStart}
	var cancelled []object
	if scope == "this" {
		m := copyObject(master)
		withExdate(m, mcol, occDay)
		bump(c, m)
		if err = putEvent(c.tx, cal, m); err != nil {
			return nil, err
		}
		exc, err := exceptionOf(c, cal.ID, str(master["id"]), occStart)
		if err != nil {
			return nil, err
		}
		if exc != nil {
			cancelled = append(cancelled, exc)
		}
		master = m
	} else {
		if occDay <= seriesStartDay(mcol) {
			return nil, nil
		}
		if _, _, err = splitSeries(c, cal, master, occDay); err != nil {
			return nil, err
		}
		if cancelled, err = laterExceptions(c, cal.ID, str(master["id"]), occStart); err != nil {
			return nil, err
		}
		if master, err = eventByID(c.tx, cal.ID, str(master["id"])); err != nil {
			return nil, err
		}
	}
	before := []object{}
	for _, exc := range cancelled {
		before = append(before, exc)
		gone := copyObject(exc)
		gone["status"] = "cancelled"
		bump(c, gone)
		if err = putEvent(c.tx, cal, gone); err != nil {
			return nil, err
		}
	}
	detail["exceptionsBefore"] = before
	if c.note != "" {
		detail["note"] = c.note
	}
	if err = c.audit("event.cancel", "event", str(master["id"]), "Cancelled "+mcol.summary+" from "+isoOfDay(occDay)+" ("+scope+")", detail); err != nil {
		return nil, err
	}
	if err = notifyGuests(c, cal, master, "event.cancelled", occStart); err != nil {
		return nil, err
	}
	return object{"event": editorView(c, cal, master), "warnings": []object{}}, nil
}

// undoWrite is PATCH with undoOf: it restores what the write with that Idempotency-Key
// changed, if the same user made it less than 60 seconds ago, and removes the unread
// notifications it caused.
func undoWrite(c *Ctx, cal *calendar, current object, key string) (any, error) {
	var at int64
	var action, raw string
	err := c.tx.QueryRow("SELECT at,action,detail FROM audit_log WHERE idempotency_key=? AND user_id=? AND entity_id=? AND action IN ('event.create','event.update','event.cancel') ORDER BY id DESC LIMIT 1",
		key, c.user.Email, str(current["id"])).Scan(&at, &action, &raw)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, fieldProblem(c, map[string]string{"undoOf": c.say("undoUnknown")})
	}
	if err != nil {
		return nil, err
	}
	if c.now().UnixMilli()-at > undoWindow.Milliseconds() {
		return nil, newProblem(410, "undoExpired", c.say("undoExpired"))
	}
	var detail struct {
		Scope            string   `json:"scope"`
		Before           object   `json:"before"`
		Created          string   `json:"created"`
		ExceptionBefore  object   `json:"exceptionBefore"`
		ExceptionsBefore []object `json:"exceptionsBefore"`
		Responses        []object `json:"responses"`
	}
	if err = json.Unmarshal([]byte(raw), &detail); err != nil {
		return nil, err
	}
	if detail.Scope == "following" {
		return nil, fieldProblem(c, map[string]string{"undoOf": c.say("undoNotOffered")})
	}
	restored := copyObject(current)
	if detail.Before != nil {
		restored = copyObject(detail.Before)
	} else if action == "event.create" {
		restored["status"] = "cancelled"
	}
	restored["sequence"] = number(current["sequence"])
	bump(c, restored)
	if err = putEvent(c.tx, cal, restored); err != nil {
		return nil, err
	}
	if detail.Created != "" {
		if err = deleteEvent(c.tx, cal.ID, detail.Created); err != nil {
			return nil, err
		}
	}
	others := detail.ExceptionsBefore
	if detail.ExceptionBefore != nil {
		others = append(others, detail.ExceptionBefore)
	}
	for _, exc := range others {
		now, err := eventByID(c.tx, cal.ID, str(exc["id"]))
		if err != nil {
			return nil, err
		}
		back := copyObject(exc)
		if now != nil {
			back["sequence"] = number(now["sequence"])
		}
		bump(c, back)
		if err = putEvent(c.tx, cal, back); err != nil {
			return nil, err
		}
	}
	for _, r := range detail.Responses {
		if _, err = c.tx.Exec("INSERT OR REPLACE INTO occurrence_responses(calendar_id,event_id,original_start_utc,email,response,comment) VALUES(?,?,?,?,?,?)",
			cal.ID, str(r["eventId"]), str(r["start"]), str(r["email"]), str(r["response"]), str(r["comment"])); err != nil {
			return nil, err
		}
	}
	if _, err = c.tx.Exec("DELETE FROM notifications WHERE cause=? AND seen=0 AND cause<>''", key); err != nil {
		return nil, err
	}
	if err = c.audit("event.undo", "event", str(current["id"]), "Undid a change of "+columnsOf(cal, restored).summary, object{"undoOf": key}); err != nil {
		return nil, err
	}
	return object{"event": editorView(c, cal, restored), "warnings": []object{}}, nil
}
