package main

import (
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// The supplier's portal (H40).

func after(day string, days int) string {
	at, _ := time.Parse("2006-01-02", day)
	return at.AddDate(0, 0, days).Format("2006-01-02")
}

func TestSupplierPortalScope(t *testing.T) {
	s, _ := testStore(t)
	asked := newRfq(t, s, "notes", "Deliver on pallets")
	answers(t, s, "lin", asked, "harbor-supplier-east", "130000", "NOK", deadline(0))
	answers(t, s, "casey", asked, "", "125000", "NOK", deadline(0))
	hidden := newRfq(t, s, "suppliers", "harbor-supplier-east,harbor-supplier-west")
	placed := placedPurchase(t, s, approvedOrder(t, s))
	var foreign string
	if e := s.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind='purchases' AND status IN ('placed','acknowledged','received') AND supplier!='harbor-supplier-north' LIMIT 1`).Scan(&foreign); e != nil {
		t.Fatal(e)
	}
	app := httptest.NewServer(newServer(s, "../public", true))
	defer app.Close()
	casey := clientFor(t, app.URL, "casey", "harbor")
	base := app.URL + "/api/v1/scope/harbor/casey/"
	names := []string{"Supplier East", "Supplier West", "harbor-supplier-east", "harbor-supplier-west", "harbor-supplier-003", "Beacon", str(placed.Data, "requestedBy") + `"`}
	portal := func(path string) (out Object) {
		t.Helper()
		if status := getJSON(t, casey, base+path, &out); status != 200 {
			t.Fatalf("%s: %d", path, status)
		}
		walkKeys(t, path, map[string]any(out))
		text := bodyText(t, httpCall(t, casey, "GET", base+path, nil))
		for _, name := range names {
			if strings.Contains(text, name) {
				t.Errorf("%s names %q", path, name)
			}
		}
		return out
	}
	kinds := map[string]int{}
	home := portal("portal")
	if home["customerName"] != "Supplier North" {
		t.Fatalf("home of %v", home["customerName"])
	}
	for _, card := range home["cards"].([]any) {
		c := card.(map[string]any)
		kinds[c["kind"].(string)]++
		if c["id"] == hidden.ID || c["id"] == foreign {
			t.Fatalf("another supplier's record: %v", c)
		}
		if strings.Contains("request answered", c["kind"].(string)) {
			portal("portal-request/" + c["id"].(string))
		} else {
			portal("portal-purchase/" + c["id"].(string))
		}
	}
	if kinds["request"] == 0 || kinds["answered"] == 0 || kinds["confirm"] == 0 {
		t.Fatalf("cards %v", kinds)
	}
	request := portal("portal-request/" + asked.ID)
	if len(request["offers"].([]any)) != 1 || request["message"] != "Deliver on pallets" || request["status"] != "answered" || request["number"] == "" {
		t.Fatalf("request %v", request)
	}
	purchase := portal("portal-purchase/" + placed.ID)
	if len(purchase["lines"].([]any)) == 0 || len(purchase["actions"].([]any)) != 2 || purchase["number"] == "" {
		t.Fatalf("purchase %v", purchase)
	}
	// The staff route gives the supplier the same facts and not how the purchase was decided.
	var detail struct {
		Record Record
		View   Object
	}
	getJSON(t, casey, base+"purchases/"+placed.ID, &detail)
	if detail.Record.Parent != "" || detail.Record.Data["approvedBy"] != nil || detail.View["approval"] != nil || str(detail.View, "requestedBy") != "" {
		t.Fatalf("staff facts reach the supplier: %+v", detail)
	}
	for _, path := range []string{"portal-request/" + hidden.ID, "portal-purchase/" + foreign, "portal-purchase/" + asked.ID, "portal-request/" + placed.ID} {
		if status := getJSON(t, casey, base+path, nil); status != 404 {
			t.Errorf("%s: %d", path, status)
		}
	}
	for _, who := range []string{"riley", "lin", "taylor", "ellis", "drew"} {
		client := clientFor(t, app.URL, who, "harbor")
		for _, path := range []string{"portal-request/" + asked.ID, "portal-purchase/" + placed.ID} {
			if status := getJSON(t, client, app.URL+"/api/v1/scope/harbor/"+who+"/"+path, nil); status != 403 {
				t.Errorf("%s %s: %d", who, path, status)
			}
		}
	}
	// The end of a request says nothing about the others.
	command(t, s, "lin", record(t, s, asked.ID), "close", fields("reason", "Bought elsewhere"))
	if request = portal("portal-request/" + asked.ID); request["status"] != "closed" || len(request["actions"].([]any)) != 0 {
		t.Fatalf("closed: %v", request)
	}
}

func TestDelayRaisesOrderException(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	purchase := placedPurchase(t, s, order)
	promised := firstString(purchase.Data, "revisedDue", "acknowledgedDue", "due")
	later := func(days int) map[string]string {
		return fields("due", after(promised, days), "reason", "The factory is short of parts")
	}
	for _, who := range []string{"lin", "morgan", "sam", "alex", "taylor", "priya", "ellis", "drew", "riley"} {
		if e := tryCommand(s, who, purchase, "report-delay", later(3)); e == nil {
			t.Fatalf("%s is not the supplier", who)
		}
	}
	fieldProblem(t, tryCommand(s, "casey", purchase, "report-delay", later(0)), "due")
	fieldProblem(t, tryCommand(s, "casey", purchase, "report-delay", fields("due", after(promised, 2), "reason", "")), "reason")
	purchase = command(t, s, "casey", purchase, "acknowledge", fields("due", promised))
	purchase = command(t, s, "casey", purchase, "report-delay", later(3))
	if purchase.Status != "delayed" || str(purchase.Data, "revisedDue") != after(promised, 3) || str(purchase.Data, "acknowledgedDue") != promised {
		t.Fatalf("%s %v", purchase.Status, purchase.Data)
	}
	if x := str(record(t, s, order.ID).Data, "exception"); x != "supplier delay" {
		t.Fatalf("exception %q", x)
	}
	purchase = command(t, s, "casey", purchase, "report-delay", later(8)) // later still: the same task
	app := httptest.NewServer(newServer(s, "../public", true))
	defer app.Close()
	var queue struct{ Items []workItem }
	getJSON(t, clientFor(t, app.URL, "lin", "harbor"), app.URL+"/api/v1/scope/harbor/lin/work", &queue)
	tasks := 0
	for _, item := range queue.Items {
		if item.Kind == "work-items" && strings.HasPrefix(item.Title, "Supplier delay") {
			tasks++
			task := record(t, s, item.ID)
			if str(task.Data, "purchase") != purchase.ID || !strings.Contains(str(task.Data, "notes"), after(promised, 8)) {
				t.Fatalf("task %v", task.Data)
			}
			task = command(t, s, "lin", task, "start", nil)
			command(t, s, "lin", task, "complete", fields("reason", "Bought the rest from Supplier East"))
		}
	}
	if tasks != 1 || len(objects(purchase.Data, "delays")) != 2 {
		t.Fatalf("%d tasks, delays %v", tasks, purchase.Data["delays"])
	}
	// A purchase for the store has no order to flag, and an order on hold keeps its own reason.
	var loose string
	if e := s.db.QueryRow(`SELECT id FROM records WHERE org='harbor' AND kind='purchases' AND status='placed' AND parent='' LIMIT 1`).Scan(&loose); e != nil {
		t.Fatal(e)
	}
	r := record(t, s, loose)
	r, e := Operation{s.db, Actor{ID: "casey", Role: "supplier", Org: "harbor", Scope: r.Supplier}, Command{ID: newID("test"), Action: "report-delay", Fields: fields("due", after(max(todayString(), firstString(r.Data, "revisedDue", "acknowledgedDue", "due")), 5), "reason", "Late boat")}, map[pair]bool{}}.reportDelay(r)
	if e != nil || r.Status != "delayed" {
		t.Fatalf("%s %v", r.Status, e)
	}
	held := record(t, s, order.ID)
	held.Status, held.Data["exception"] = "on hold", "credit"
	if e := saveRecord(s.db, &held); e != nil {
		t.Fatal(e)
	}
	command(t, s, "casey", record(t, s, purchase.ID), "report-delay", later(12))
	if x := str(record(t, s, order.ID).Data, "exception"); x != "credit" {
		t.Fatalf("a held order says %q", x)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatal(broken)
	}
}
