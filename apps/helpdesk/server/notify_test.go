package main

import (
	"testing"
)

// Tests of slice S27: read, dismiss, own rows only, and the kinds a person switches off.

type feed struct {
	Items  []Notification `json:"items"`
	Unread int            `json:"unread"`
}

func (e *env) notifyFor(user int64, kind, title string) int64 {
	e.t.Helper()
	if err := notify(e.store.db, testNow, &user, kind, 1, title, "x"); err != nil {
		e.t.Fatal(err)
	}
	var id int64
	e.store.db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM notifications WHERE user_id=? AND title=?`, user, title).Scan(&id)
	return id
}

func TestNotificationReadAndDismiss(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada := e.agent()
	adaID := e.userID("agent@helpdesk.test")
	a := e.notifyFor(adaID, "assigned", "one")
	b := e.notifyFor(adaID, "customerReply", "two")
	e.notifyFor(adaID, "badRating", "three")
	var list feed
	if ada.get("/api/notifications", &list); list.Unread != 3 {
		t.Fatalf("unread %d", list.Unread)
	}
	status, body := ada.write("POST", "/api/notifications/read", map[string]any{"ids": []int64{a}})
	if status != 200 {
		t.Fatalf("read: %d %s", status, body)
	}
	if ada.get("/api/notifications", &list); list.Unread != 2 {
		t.Errorf("after read: %d", list.Unread)
	}
	reads := 0
	for _, n := range list.Items {
		if n.Read {
			reads++
		}
	}
	if reads != 1 {
		t.Errorf("%d items read", reads)
	}
	// Dismissed: gone from the list and from the unread count.
	if status, _ = ada.write("POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{b}}); status != 200 {
		t.Fatalf("dismiss: %d", status)
	}
	if ada.get("/api/notifications", &list); len(list.Items) != 2 || list.Unread != 1 {
		t.Errorf("after dismiss: %d items, %d unread", len(list.Items), list.Unread)
	}
	// Read all.
	if status, _ = ada.write("POST", "/api/notifications/read", map[string]any{"all": true}); status != 200 {
		t.Fatal(status)
	}
	if ada.get("/api/notifications", &list); list.Unread != 0 || len(list.Items) != 2 {
		t.Errorf("after read all: %+v", list)
	}
	if status, _ = ada.write("POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{}}); status != 422 {
		t.Errorf("empty dismiss: %d", status)
	}
	if status, _ = ada.write("POST", "/api/notifications/dismiss", map[string]any{"all": true}); status != 422 {
		t.Errorf("dismiss all: %d", status)
	}
}

func TestNotificationOwnRowsOnly(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	leadID := e.userID("lead@helpdesk.test")
	mine := e.notifyFor(leadID, "assigned", "lead's own")
	adaID := e.userID("agent@helpdesk.test")
	theirs := e.notifyFor(adaID, "assigned", "ada's")
	if status, _ := lead.write("POST", "/api/notifications/read", map[string]any{"ids": []int64{theirs, mine}}); status != 200 {
		t.Fatal(status)
	}
	if status, _ := lead.write("POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{theirs}}); status != 200 {
		t.Fatal(status)
	}
	if status, _ := lead.write("POST", "/api/notifications/read", map[string]any{"all": true}); status != 200 {
		t.Fatal(status)
	}
	var read, dismissed *string
	e.store.db.QueryRow(`SELECT read_at,dismissed_at FROM notifications WHERE id=?`, theirs).Scan(&read, &dismissed)
	if read != nil || dismissed != nil {
		t.Errorf("the lead changed Ada's row: read %v dismissed %v", read, dismissed)
	}
	e.store.db.QueryRow(`SELECT read_at FROM notifications WHERE id=?`, mine).Scan(&read)
	if read == nil {
		t.Error("own row not read")
	}
	if status, _ := e.observer().write("POST", "/api/notifications/read", map[string]any{"ids": []int64{theirs}}); status != 200 {
		t.Errorf("observer: %d", status)
	}
	e.store.db.QueryRow(`SELECT read_at FROM notifications WHERE id=?`, theirs).Scan(&read)
	if read != nil {
		t.Error("the observer changed Ada's row")
	}
}

func TestNotificationKindSwitchedOff(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada := e.agent()
	adaID := e.userID("agent@helpdesk.test")
	if status, body := ada.write("PUT", "/api/me", map[string]any{"notificationsOff": []string{"assigned", "assigned"}}); status != 200 {
		t.Fatalf("put me: %d %s", status, body)
	}
	e.notifyFor(adaID, "assigned", "silenced")
	e.notifyFor(adaID, "customerReply", "heard")
	var list feed
	ada.get("/api/notifications", &list)
	if len(list.Items) != 1 || list.Items[0].Kind != "customerReply" {
		t.Errorf("list: %+v", list.Items)
	}
	var session struct {
		Profile profile `json:"profile"`
	}
	ada.get("/api/session", &session)
	if len(session.Profile.NotificationsOff) != 1 || session.Profile.NotificationsOff[0] != "assigned" {
		t.Errorf("profile: %+v", session.Profile)
	}
	if status, _ := ada.write("PUT", "/api/me", map[string]any{"notificationsOff": []string{"nonsense"}}); status != 422 {
		t.Errorf("unknown kind: %d", status)
	}
	// Switching it on again, and the other fields stay.
	if status, _ := ada.write("PUT", "/api/me", map[string]any{"notificationsOff": []string{}}); status != 200 {
		t.Fatal(status)
	}
	e.notifyFor(adaID, "assigned", "back")
	ada.get("/api/notifications", &list)
	if len(list.Items) != 2 {
		t.Errorf("after switching on: %d", len(list.Items))
	}
}
