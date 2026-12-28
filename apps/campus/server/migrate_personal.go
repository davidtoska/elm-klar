package main

import (
	"encoding/json"
	"regexp"
	"strconv"
	"strings"
)

// personalSQL is migration 19: the preferences, the saved views and the bell move to klar-go's tables. A row
// left out is one that no client could read. The ids are kept: a row was always written at the moment it
// happened, so they are in the order of time, which is the order of the inbox.
const personalSQL = `
INSERT INTO klar_preferences(user_id,json) SELECT user_id,json FROM preferences
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='object' AND json<>'{}' ELSE 0 END;
DROP TABLE preferences;
INSERT INTO klar_saved_views(user_id,list,views) SELECT user_id,list,json_extract(json,'$.views') FROM saved_views
  WHERE CASE WHEN json_valid(json) THEN json_type(json,'$.views')='array' ELSE 0 END;
DROP TABLE saved_views;
INSERT INTO klar_notifications(id,user_id,at,kind,params,read_at,dismissed_at)
  SELECT id,user_id,at,kind,json_object('title',title,'body',body,'link',link),read_at,dismissed_at FROM notifications;
DROP TABLE notifications;
`

// oldNotice is a row of the bell as it was before migration 19: English sentences and an address.
type oldNotice struct{ Title, Body, Link string }

// The sentences as they were written until migration 19. They are frozen here: no change of the wording
// anywhere else may change what this migration recognises.
var (
	oldRegisterBody = regexp.MustCompile(`^The register of (.*) on (\d{4}-\d\d-\d\d) has not been taken\.$`)
	oldCoverBody    = regexp.MustCompile(`^You cover (.*) on (\d{4}-\d\d-\d\d)\.$`)
	oldPaymentBody  = regexp.MustCompile(`^Payment of (-?\d+\.\d\d [A-Z]{3}) on (.*)$`)
)

// reworded reads the parts of the sentence and the record out of an old row; ok is false for a row that is
// not written as the kind was.
func (n oldNotice) reworded(kind string) (params map[string]string, entity string, id int64, ok bool) {
	of := func(prefix string) (string, bool) {
		name, found := strings.CutPrefix(n.Title, prefix)
		return name, found && name != ""
	}
	record := func(prefix string) bool {
		number, found := strings.CutPrefix(n.Link, prefix)
		var err error
		id, err = strconv.ParseInt(number, 10, 64)
		return found && err == nil && id > 0
	}
	switch kind {
	case "waitingListPromotion":
		student, titled := of("Promoted: ")
		section, moved := strings.CutPrefix(n.Body, student+" moved from the waiting list of ")
		section, ended := strings.CutSuffix(section, ".")
		return map[string]string{"student": student, "section": section}, "section", id, titled && moved && ended && record("/sections/")
	case "gradesSubmitted":
		section, titled := of("Grades submitted: ")
		return map[string]string{"section": section}, "gradeApprovals", 0, titled && n.Body == section+" is waiting for approval." && n.Link == "/grades/approvals"
	case "gradesReturned":
		section, titled := of("Grades returned: ")
		return map[string]string{"section": section, "note": n.Body}, "gradebook", id, titled && record("/gradebook/")
	case "registerMissing":
		section, titled := of("Register missing: ")
		found := oldRegisterBody.FindStringSubmatch(n.Body)
		if !titled || found == nil || found[1] != section || !record("/attendance/lessons/") {
			return nil, "", 0, false
		}
		return map[string]string{"section": section, "date": found[2]}, "lesson", id, true
	case "coverAssigned":
		section, titled := of("Cover: ")
		found := oldCoverBody.FindStringSubmatch(n.Body)
		if !titled || found == nil || found[1] != section || !record("/attendance/lessons/") {
			return nil, "", 0, false
		}
		return map[string]string{"section": section, "date": found[2]}, "lesson", id, true
	case "paymentReceived":
		number, titled := of("Payment received: ")
		found := oldPaymentBody.FindStringSubmatch(n.Body)
		if !titled || found == nil || found[2] != number || !record("/fees/invoices/") {
			return nil, "", 0, false
		}
		return map[string]string{"number": number, "sum": found[1]}, "invoice", id, true
	}
	return nil, "", 0, false
}

// rewordNotifications is the second half of migration 19: each row gets the parts of its sentence and the
// record it is about. A row that is not recognised keeps its title, body and link, and the client shows them.
func rewordNotifications(db DB) error {
	rows, err := db.Query(`SELECT id,kind,params FROM klar_notifications ORDER BY id`)
	if err != nil {
		return err
	}
	type row struct {
		id           int64
		kind, params string
	}
	var all []row
	for rows.Next() {
		var r row
		if err = rows.Scan(&r.id, &r.kind, &r.params); err != nil {
			break
		}
		all = append(all, r)
	}
	rows.Close()
	if err == nil {
		err = rows.Err()
	}
	if err != nil {
		return err
	}
	for _, r := range all {
		var old oldNotice
		if err = json.Unmarshal([]byte(r.params), &old); err != nil {
			return err
		}
		params, entity, id, ok := old.reworded(r.kind)
		if !ok {
			continue
		}
		text, err := json.Marshal(params)
		if err != nil {
			return err
		}
		if _, err = db.Exec(`UPDATE klar_notifications SET params=?,entity=?,entity_id=? WHERE id=?`, string(text), entity, id, r.id); err != nil {
			return err
		}
	}
	return nil
}
