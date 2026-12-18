package klar

import (
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestNotificationsInboxAndTenantIsolation(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	if err := app.EnableNotifications(); err != nil {
		t.Fatal(err)
	}

	// Route that notifies a target user (rolls back when fail=true).
	app.Route("POST /api/trigger-notify", SignedIn, func(c *Ctx[*person]) (any, error) {
		var in struct {
			UserID int64  `json:"userId"`
			Title  string `json:"title"`
			Kind   string `json:"kind"`
			Fail   bool   `json:"fail"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		id, err := c.Notify(in.UserID, NotificationInput{
			Kind:     in.Kind,
			Title:    in.Title,
			Body:     "Details for " + in.Title,
			Entity:   "thing",
			EntityID: "42",
		})
		if err != nil {
			return nil, err
		}
		if in.Fail {
			return nil, c.Invalid("title", "Rolled back.", "Rullet tilbake.")
		}
		c.Status = http.StatusCreated
		return map[string]int64{"id": id}, c.Audit("notify.test", "notification", id, "Sent", nil)
	})

	// Kari (user 2, tenant 1) sends notifications to Emma (user 3, tenant 1).
	h.signIn("kari@example.com")
	// Rolled-back change leaves no notification.
	h.call("POST", "/api/trigger-notify", `{"userId":3,"title":"Ghost","fail":true}`, "Idempotency-Key", "n-fail").expect(t, 422, "validation")
	if n := h.count(`SELECT count(*) FROM klar_notifications`); n != 0 {
		t.Fatalf("rolled-back notification persisted: %d", n)
	}

	r1 := h.call("POST", "/api/trigger-notify", `{"userId":3,"title":"First"}`, "Idempotency-Key", "n-1")
	r1.expect(t, 201, "")
	id1 := int64(r1.json["id"].(float64))
	r2 := h.call("POST", "/api/trigger-notify", `{"userId":3,"title":"Second","kind":"warning"}`, "Idempotency-Key", "n-2")
	r2.expect(t, 201, "")
	id2 := int64(r2.json["id"].(float64))
	r3 := h.call("POST", "/api/trigger-notify", `{"userId":3,"title":"Third","kind":"success"}`, "Idempotency-Key", "n-3")
	r3.expect(t, 201, "")

	// Also create a notification via App.Run in tenant 2 for Vera (user 4).
	if err := app.Run(Job{Actor: "System", Tenant: 2}, func(c *Ctx[*person]) (any, error) {
		_, err := c.Notify(4, NotificationInput{Title: "Tenant 2 alert"})
		return nil, err
	}); err != nil {
		t.Fatal(err)
	}

	// Kari has 0 notifications and cannot read/dismiss Emma's (404).
	kList := h.call("GET", "/api/notifications", "")
	kList.expect(t, 200, "")
	if kList.json["unreadCount"] != float64(0) || len(kList.json["items"].([]any)) != 0 {
		t.Fatalf("kari got notifications: %s", kList.body)
	}
	h.call("POST", fmt.Sprintf("/api/notifications/%d/read", id1), `{}`, "Idempotency-Key", "k-read").expect(t, 404, "notFound")
	h.call("POST", fmt.Sprintf("/api/notifications/%d/dismiss", id1), `{}`, "Idempotency-Key", "k-dis").expect(t, 404, "notFound")

	// Emma sees her 3 notifications in tenant 1 (newest first).
	h.signIn("emma@example.com")
	// Bad query params return 422.
	h.call("GET", "/api/notifications?limit=999&unreadOnly=maybe", "").expect(t, 422, "validation")

	eList := h.call("GET", "/api/notifications?limit=2", "")
	eList.expect(t, 200, "")
	if eList.json["unreadCount"] != float64(3) || len(eList.json["items"].([]any)) != 2 {
		t.Fatalf("emma list limit=2: %s", eList.body)
	}
	firstItem := eList.json["items"].([]any)[0].(map[string]any)
	if firstItem["title"] != "Third" || firstItem["read"] != false {
		t.Fatalf("expected newest first: %v", firstItem)
	}

	// Mark id1 read -> unreadCount becomes 2, unreadOnly=true returns 2 items.
	readResp := h.call("POST", fmt.Sprintf("/api/notifications/%d/read", id1), `{}`, "Idempotency-Key", "e-read1")
	readResp.expect(t, 200, "")
	if readResp.json["read"] != true || readResp.json["readAt"] == "" {
		t.Fatalf("unexpected read response: %s", readResp.body)
	}
	unreadOnly := h.call("GET", "/api/notifications?unreadOnly=true", "")
	unreadOnly.expect(t, 200, "")
	if unreadOnly.json["unreadCount"] != float64(2) || len(unreadOnly.json["items"].([]any)) != 2 {
		t.Fatalf("unreadOnly list: %s", unreadOnly.body)
	}

	// Dismiss id2 -> 204, unreadCount drops to 1, total non-dismissed is 2.
	h.call("POST", fmt.Sprintf("/api/notifications/%d/dismiss", id2), `{}`, "Idempotency-Key", "e-dis2").expect(t, 204, "")
	h.call("POST", fmt.Sprintf("/api/notifications/%d/dismiss", id2), `{}`, "Idempotency-Key", "e-dis2-again").expect(t, 404, "notFound")
	afterDis := h.call("GET", "/api/notifications", "")
	afterDis.expect(t, 200, "")
	if afterDis.json["unreadCount"] != float64(1) || len(afterDis.json["items"].([]any)) != 2 {
		t.Fatalf("after dismiss: %s", afterDis.body)
	}

	// Read-all marks remaining unread in Emma's inbox without touching Vera's tenant 2 notification.
	ra := h.call("POST", "/api/notifications/read-all", `{}`, "Idempotency-Key", "e-ra")
	ra.expect(t, 200, "")
	if ra.json["updated"] != float64(1) || ra.json["unreadCount"] != float64(0) {
		t.Fatalf("read-all: %s", ra.body)
	}

	// Vera still has 1 unread notification in tenant 2.
	h.signIn("vera@example.com")
	vList := h.call("GET", "/api/notifications", "")
	vList.expect(t, 200, "")
	if vList.json["unreadCount"] != float64(1) || len(vList.json["items"].([]any)) != 1 {
		t.Fatalf("vera list: %s", vList.body)
	}
	// Vera cannot access Emma's notification in tenant 1.
	h.call("POST", fmt.Sprintf("/api/notifications/%d/read", id1), `{}`, "Idempotency-Key", "v-cross").expect(t, 404, "notFound")
}

func TestChangesFeedPollingFilteringAndIsolation(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	if err := app.EnableChanges(); err != nil {
		t.Fatal(err)
	}

	app.Route("POST /api/emit-test", SignedIn, func(c *Ctx[*person]) (any, error) {
		var in struct {
			Entity  string `json:"entity"`
			ID      string `json:"id"`
			Action  string `json:"action"`
			Summary string `json:"summary"`
			Fail    bool   `json:"fail"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		seq, err := c.EmitChange(in.Entity, in.ID, in.Action, in.Summary)
		if err != nil {
			return nil, err
		}
		if in.Fail {
			return nil, c.Invalid("action", "Abort.", "Avbryt.")
		}
		return map[string]int64{"seq": seq}, c.Audit("change.test", in.Entity, 0, in.Summary, nil)
	})

	// Kari (tenant 1) emits 3 changes + 1 rolled back.
	h.signIn("kari@example.com")
	h.call("POST", "/api/emit-test", `{"entity":"order","id":"10","action":"created","summary":"Order 10"}`, "Idempotency-Key", "c-1").expect(t, 200, "")
	h.call("POST", "/api/emit-test", `{"entity":"order","id":"99","action":"ghost","summary":"Nope","fail":true}`, "Idempotency-Key", "c-fail").expect(t, 422, "validation")
	h.now = h.now.Add(time.Minute)
	h.call("POST", "/api/emit-test", `{"entity":"invoice","id":"INV-1","action":"sent","summary":"Invoice 1"}`, "Idempotency-Key", "c-2").expect(t, 200, "")
	h.now = h.now.Add(time.Minute)
	h.call("POST", "/api/emit-test", `{"entity":"order","id":"10","action":"approved","summary":"Approved"}`, "Idempotency-Key", "c-3").expect(t, 200, "")

	// System emits a change in tenant 2.
	if err := app.Run(Job{Actor: "job:sync", Tenant: 2}, func(c *Ctx[*person]) (any, error) {
		_, err := c.EmitChange("order", 55, "synced", "Tenant 2 order")
		return nil, err
	}); err != nil {
		t.Fatal(err)
	}

	// Validation on bad since / limit.
	h.call("GET", "/api/changes?since=-1&limit=501", "").expect(t, 422, "validation")

	// Page 1 with limit=2 in tenant 1.
	p1 := h.call("GET", "/api/changes?since=0&limit=2", "")
	p1.expect(t, 200, "")
	items1 := p1.json["items"].([]any)
	if len(items1) != 2 || p1.json["hasMore"] != true {
		t.Fatalf("page 1: %s", p1.body)
	}
	if items1[0].(map[string]any)["actor"] != "Kari" {
		t.Fatalf("expected actor Kari: %v", items1[0])
	}
	cursor1 := int64(p1.json["cursor"].(float64))

	// Page 2 picks up right after cursor1, sees 1 more item, never sees tenant 2!
	p2 := h.call("GET", fmt.Sprintf("/api/changes?since=%d&limit=2", cursor1), "")
	p2.expect(t, 200, "")
	items2 := p2.json["items"].([]any)
	if len(items2) != 1 || p2.json["hasMore"] != false {
		t.Fatalf("page 2: %s", p2.body)
	}
	cursor2 := int64(p2.json["cursor"].(float64))

	// Polling at latest cursor returns empty items and preserves cursor.
	p3 := h.call("GET", fmt.Sprintf("/api/changes?since=%d", cursor2), "")
	p3.expect(t, 200, "")
	if len(p3.json["items"].([]any)) != 0 || int64(p3.json["cursor"].(float64)) != cursor2 || p3.json["hasMore"] != false {
		t.Fatalf("page 3: %s", p3.body)
	}

	// Entity CSV filter returns only matching entities.
	filtered := h.call("GET", "/api/changes?entity=invoice", "")
	filtered.expect(t, 200, "")
	fItems := filtered.json["items"].([]any)
	if len(fItems) != 1 || fItems[0].(map[string]any)["entity"] != "invoice" || fItems[0].(map[string]any)["entityId"] != "INV-1" {
		t.Fatalf("filtered: %s", filtered.body)
	}

	// Vera (tenant 2) sees ONLY tenant 2's system change.
	h.signIn("vera@example.com")
	vChanges := h.call("GET", "/api/changes", "")
	vChanges.expect(t, 200, "")
	vItems := vChanges.json["items"].([]any)
	if len(vItems) != 1 || vItems[0].(map[string]any)["entityId"] != "55" || vItems[0].(map[string]any)["actor"] != "job:sync" {
		t.Fatalf("vera changes: %s", vChanges.body)
	}
}

func TestChangesGuardedPermissionsAndEntityCap(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])

	if err := app.EnableChangesGuarded(nil); err == nil {
		t.Fatal("expected error for nil canRead predicate")
	}

	// "order" requires thing.read (Emma & Kari); "payroll" requires thing.write (Kari only).
	if err := app.EnableChangesGuarded(func(c *Ctx[*person], entity string) bool {
		switch entity {
		case "order":
			return c.User.Can("thing.read")
		case "payroll":
			return c.User.Can("thing.write")
		default:
			return false
		}
	}); err != nil {
		t.Fatal(err)
	}

	// Seed interleaved changes in tenant 1: order(1), payroll(2), payroll(3), order(4), payroll(5), order(6), secret(7).
	events := []struct {
		entity string
		id     string
	}{
		{"order", "O-1"},
		{"payroll", "P-1"},
		{"payroll", "P-2"},
		{"order", "O-2"},
		{"payroll", "P-3"},
		{"order", "O-3"},
		{"secret", "S-1"},
	}
	if err := app.Run(Job{Actor: "seed", Tenant: 1}, func(c *Ctx[*person]) (any, error) {
		for _, ev := range events {
			if _, err := c.EmitChange(ev.entity, ev.id, "created", ev.entity+" "+ev.id); err != nil {
				return nil, err
			}
		}
		return nil, nil
	}); err != nil {
		t.Fatal(err)
	}

	// Emma (reader: thing.read only) sees ONLY order events across pages, never payroll or secret.
	h.signIn("emma@example.com")
	p1 := h.call("GET", "/api/changes?since=0&limit=2", "")
	p1.expect(t, 200, "")
	items1 := p1.json["items"].([]any)
	if len(items1) != 2 || p1.json["hasMore"] != true {
		t.Fatalf("emma page 1: %s", p1.body)
	}
	if items1[0].(map[string]any)["entityId"] != "O-1" || items1[1].(map[string]any)["entityId"] != "O-2" {
		t.Fatalf("emma page 1 items: %v", items1)
	}
	cur1 := int64(p1.json["cursor"].(float64))

	p2 := h.call("GET", fmt.Sprintf("/api/changes?since=%d&limit=2", cur1), "")
	p2.expect(t, 200, "")
	items2 := p2.json["items"].([]any)
	if len(items2) != 1 || p2.json["hasMore"] != false {
		t.Fatalf("emma page 2: %s", p2.body)
	}
	if items2[0].(map[string]any)["entityId"] != "O-3" {
		t.Fatalf("emma page 2 item: %v", items2[0])
	}
	cur2 := int64(p2.json["cursor"].(float64))
	// Polling after cursor returns empty and does not leak secret(7).
	p3 := h.call("GET", fmt.Sprintf("/api/changes?since=%d", cur2), "")
	p3.expect(t, 200, "")
	if len(p3.json["items"].([]any)) != 0 || p3.json["hasMore"] != false {
		t.Fatalf("emma page 3: %s", p3.body)
	}

	// Filtering strictly on an unauthorized entity returns empty (never falls back to unfiltered).
	unauthOnly := h.call("GET", "/api/changes?entity=payroll", "")
	unauthOnly.expect(t, 200, "")
	if len(unauthOnly.json["items"].([]any)) != 0 || unauthOnly.json["hasMore"] != false {
		t.Fatalf("emma saw payroll via entity filter: %s", unauthOnly.body)
	}

	// Mixed entity filter returns only authorized subset.
	mixed := h.call("GET", "/api/changes?entity=payroll,order", "")
	mixed.expect(t, 200, "")
	mItems := mixed.json["items"].([]any)
	if len(mItems) != 3 {
		t.Fatalf("expected 3 order items for emma, got %s", mixed.body)
	}
	for _, it := range mItems {
		if it.(map[string]any)["entity"] != "order" {
			t.Fatalf("unexpected non-order item for emma: %v", it)
		}
	}

	// Requesting > 50 entities is rejected with 422.
	var many []string
	for i := 0; i < 51; i++ {
		many = append(many, fmt.Sprintf("e%d", i))
	}
	tooMany := h.call("GET", "/api/changes?entity="+strings.Join(many, ","), "")
	tooMany.expect(t, 422, "validation")

	// Kari (owner: thing.read + thing.write) sees order and payroll, but NOT secret.
	h.signIn("kari@example.com")
	kAll := h.call("GET", "/api/changes?since=0&limit=20", "")
	kAll.expect(t, 200, "")
	kItems := kAll.json["items"].([]any)
	if len(kItems) != 6 {
		t.Fatalf("expected 6 items (3 order + 3 payroll) for kari, got %d: %s", len(kItems), kAll.body)
	}
	for _, it := range kItems {
		if it.(map[string]any)["entity"] == "secret" {
			t.Fatalf("secret entity leaked to kari: %v", it)
		}
	}
}
