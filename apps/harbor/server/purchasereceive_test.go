package main

import "testing"

// harbor-g2-2. What the page of a purchase offers for the receipt can be carried out.

// Every open purchase of the seed: the form when there is one line, the receiving desk when there are several.
func TestTheReceiptThatIsOfferedCanBePosted(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	open, e := recordsWhere(s.db, `org='harbor' AND kind='purchases' AND status IN (`+openPurchaseStates+`) ORDER BY id`)
	if e != nil {
		t.Fatal(e)
	}
	one, several := 0, 0
	for _, purchase := range open {
		lines := purchaseLinesWithIDs(purchase)
		for _, who := range []string{"sam", "ingrid", "taylor"} {
			_, answer := get(who, "purchases/"+purchase.ID, 200)
			if offeredAction(answer, "receive-lines") != nil && str(purchase.Data, "warehouse") == "" {
				t.Fatalf("%s: the desk has no warehouse to receive into", purchase.ID)
			}
			form := offeredAction(answer, "receive")
			if form == nil {
				continue
			}
			if len(lines) > 1 {
				t.Fatalf("%s: %s is offered a form that cannot say which line", purchase.ID, who)
			}
			left := num(lines[0], "quantity") - num(lines[0], "received")
			if value := str(fieldNamed(form, "quantity"), "value"); value != describeInt(left) {
				t.Fatalf("%s starts with %q, and %d is left", purchase.ID, value, left)
			}
			one++
			got := command(t, s, who, record(t, s, purchase.ID), "receive", fields("quantity", "1", "warehouse", str(fieldNamed(form, "warehouse"), "value"), "reason", "Counted"))
			line := purchaseLinesWithIDs(got)[0]
			if num(line, "received") != num(lines[0], "received")+1 || num(got.Data, "received") != num(line, "received") {
				t.Fatalf("%s: line %v and purchase %d", purchase.ID, line, num(got.Data, "received"))
			}
			var product string
			if e := s.db.QueryRow(`SELECT coalesce(json_extract(data,'$.product'),'') FROM records WHERE org='harbor' AND kind='stock' AND json_extract(data,'$.purchase')=? ORDER BY rowid DESC LIMIT 1`, purchase.ID).Scan(&product); e != nil || product != str(line, "product") {
				t.Fatalf("%s: the batch holds %q %v", purchase.ID, product, e)
			}
			break
		}
		if len(lines) > 1 {
			several++
		}
	}
	if one == 0 || several == 0 {
		t.Fatalf("the seed has %d purchases with one line and %d with several", one, several)
	}
}

// The desk shows two weeks. A purchase that is asked for by name is there also when it comes later.
func TestTheDeskShowsThePurchaseThatIsAskedFor(t *testing.T) {
	s, _ := testStore(t)
	get := reader(t, s)
	purchase := placedPurchase(t, s, approvedOrder(t, s))
	purchase.Data["warehouse"], purchase.Data["due"] = "harbor-warehouse-0", deadline(60)
	delete(purchase.Data, "acknowledgedDue")
	delete(purchase.Data, "revisedDue")
	if e := saveRecord(s.db, &purchase); e != nil {
		t.Fatal(e)
	}
	bucket := func(who, path string) string {
		_, answer := get(who, path, 200)
		for _, item := range objects(answer, "items") {
			if str(item, "id") == purchase.ID {
				return str(item, "bucket")
			}
		}
		return ""
	}
	if got := bucket("sam", "receiving"); got != "" {
		t.Fatalf("two weeks ahead has a purchase of day 60: %q", got)
	}
	if got := bucket("sam", "receiving?chosen="+purchase.ID); got != "week" {
		t.Fatalf("asked for by name: %q", got)
	}
	if got := bucket("ingrid", "receiving?chosen="+purchase.ID); got != "" {
		t.Fatalf("another warehouse sees it: %q", got)
	}
}

// What is cancelled is what the lines are short of, also when the purchase has several.
func TestTheRemainderOfAPurchaseIsCountedOnItsLines(t *testing.T) {
	s, _ := testStore(t)
	open, e := recordsWhere(s.db, `org='harbor' AND kind='purchases' AND status='placed' ORDER BY id`)
	if e != nil {
		t.Fatal(e)
	}
	for _, purchase := range open {
		if len(objects(purchase.Data, "lines")) < 2 {
			continue
		}
		var want int64
		for _, l := range objects(purchase.Data, "lines") {
			want += num(l, "quantity") - num(l, "received")
		}
		got := command(t, s, "lin", purchase, "cancel-remainder", fields("reason", "No longer needed"))
		if num(got.Data, "cancelledQuantity") != want || want == 0 {
			t.Fatalf("cancelled %d of %d", num(got.Data, "cancelledQuantity"), want)
		}
		return
	}
	t.Fatal("no purchase with several lines")
}
