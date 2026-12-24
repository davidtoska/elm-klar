package main

import (
	"context"
	"encoding/json"
	"math/rand/v2"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

var wednesday = time.Date(2027, 3, 10, 8, 0, 0, 0, time.UTC).UnixMilli() // 09:00 in Oslo

func visitor(startMs int64, extra object) object {
	body := object{"startMs": startMs, "name": "Kari Nordmann", "email": "kari@example.net", "note": "Hello", "zone": "Europe/London"}
	for k, v := range extra {
		body[k] = v
	}
	return body
}

const bookPath = "/api/public/booking/olga-intro/book"

func (p viewPeople) book(startMs int64, extra object) object {
	p.h.t.Helper()
	return obj(p.write("POST", bookPath, "", visitor(startMs, extra), 201)["item"])
}

func TestPublicSlotsNeedNoSession(t *testing.T) {
	p := bookingHost(t)
	page := p.bookingPage(p.olga, object{"description": "A talk", "location": "Phone"})
	got, _ := p.h.call("GET", "/api/public/booking/olga-intro", "", nil, 200)
	item := obj(got["item"])
	check(t, item["title"] == "Intro talk" && item["ownerName"] == "olga@example.org" && item["place"] == "Phone" && item["lastDate"] == "2027-03-22", "what the page says")
	text := mustJSON(got)
	for _, secret := range []string{"ownerEmail", "bufferBefore", "windows", str(page["id"]), "dailyCap"} {
		check(t, !strings.Contains(text, secret), "and nothing of how it is set up: "+secret)
	}
	check(t, p.clocks("olga-intro", "2027-03-10") != "", "the times, without a session")
	p.h.call("GET", "/api/public/booking/nobody", "", nil, 404)
	closed := func(why string) {
		t.Helper()
		p.h.call("GET", "/api/public/booking/olga-intro", "", nil, 404)
		p.h.call("GET", "/api/public/booking/olga-intro/slots?from=2027-03-10&to=2027-03-10", "", nil, 404)
		p.write("POST", bookPath, "", visitor(wednesday, nil), 404)
	}
	p.write("PATCH", "/api/booking-pages/"+str(page["id"]), p.olga, object{"active": false, "version": 1}, 200)
	closed("a closed page")
	p.write("PATCH", "/api/booking-pages/"+str(page["id"]), p.olga, object{"active": true, "version": 2}, 200)
	p.exec(t, "UPDATE work_employees SET active=0 WHERE email='olga@example.org'")
	closed("its owner has left")
	p.exec(t, "UPDATE work_employees SET active=1,role='auditor' WHERE email='olga@example.org'")
	closed("its owner may not have one any more")
}

func TestBookTwiceSecondIsSlotTaken(t *testing.T) {
	p := bookingHost(t)
	p.bookingPage(p.olga, object{"roomId": roomA})
	raw, _ := json.Marshal(visitor(wednesday, nil))
	var wait sync.WaitGroup
	var mu sync.Mutex
	statuses := map[int]int{}
	for i := 0; i < 4; i++ {
		wait.Add(1)
		go func() {
			defer wait.Done()
			request, _ := http.NewRequest("POST", p.h.server.URL+bookPath, strings.NewReader(string(raw)))
			request.Header.Set("Content-Type", "application/json")
			request.Header.Set("Idempotency-Key", "race-"+strconv.Itoa(i))
			response, err := http.DefaultClient.Do(request)
			if err != nil {
				t.Error(err)
				return
			}
			response.Body.Close()
			mu.Lock()
			statuses[response.StatusCode]++
			mu.Unlock()
		}()
	}
	wait.Wait()
	check(t, statuses[201] == 1 && statuses[409] == 3, "one of four gets the time")
	bad := p.write("POST", bookPath, "", visitor(wednesday, nil), 409)
	check(t, bad["code"] == "slotTaken" && obj(bad["fields"])["startMs"] != nil && bad["current"] == nil, "and is told so, without what stands there")
	p.write("POST", bookPath, "", visitor(wednesday+60_000, nil), 409)
	p.write("POST", bookPath, "", visitor(wednesday+3*7*86400_000, nil), 409)
	fields := obj(p.write("POST", bookPath, "", object{"name": "", "email": "kari", "note": strings.Repeat("x", 501), "zone": "Mars"}, 422)["fields"])
	for _, key := range []string{"name", "email", "note", "zone", "startMs"} {
		check(t, fields[key] != nil, "the field is named: "+key)
	}
	fields = obj(p.write("POST", bookPath, "", visitor(wednesday, object{"email": "Olga@example.org"}), 422)["fields"])
	check(t, fields["email"] != nil, "nobody books themselves")
	// What is in the owner's calendar, and in the log.
	items := p.occurrences(p.olga, "from=2027-03-10&to=2027-03-10&zone=Europe/Oslo")
	check(t, len(items) == 1 && items[0]["title"] == "Intro talk: Kari Nordmann", "the talk is in the week")
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE email='kari@example.net' AND response='accepted' AND external=1") == 1, "with a guest from outside who has said yes")
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE email=? AND response='accepted'", roomA) == 1, "and the room")
	check(t, p.h.count("SELECT COUNT(*) FROM audit_log WHERE user_id='visitor' AND user_name='Visitor' AND entity IN ('event','booking')") == 2, "written down as a visitor's")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='olga@example.org' AND code='booking.created'") == 1, "she is told")
}

func TestBookingOfAColleagueAsksThem(t *testing.T) {
	p := bookingHost(t)
	p.bookingPage(p.olga, nil)
	p.book(wednesday, object{"email": "gus@example.org"})
	check(t, p.h.count("SELECT COUNT(*) FROM event_attendees WHERE email='gus@example.org' AND response='needsAction' AND external=0") == 1, "an address of the company is only claimed: Gus is asked")
	check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='gus@example.org' AND code='event.invited'") == 1, "and hears of it")
}

func TestReplayHasNoToken(t *testing.T) {
	p := bookingHost(t)
	p.bookingPage(p.olga, nil)
	raw, _ := json.Marshal(visitor(wednesday, nil))
	status, first, _ := p.h.send("POST", bookPath, "", jsonKey("same"), string(raw))
	token := str(obj(first["item"])["token"])
	check(t, status == 201 && len(token) == 48, "the secret is given once")
	status, again, response := p.h.send("POST", bookPath, "", jsonKey("same"), string(raw))
	check(t, status == 201 && response.Header.Get("Idempotent-Replay") == "true" && obj(again["item"])["token"] == nil && obj(again["item"])["startMs"] == float64(wednesday), "the same request again: the booking without it")
	check(t, p.h.count("SELECT COUNT(*) FROM bookings") == 1, "one booking")
	check(t, p.h.count("SELECT COUNT(*) FROM bookings WHERE token_hash=?", token) == 0 && p.h.count("SELECT COUNT(*) FROM bookings WHERE token_hash=?", sessionKey(token)) == 1, "the database holds its hash")
	changed, _ := json.Marshal(visitor(wednesday+1800_000, nil))
	status, _, _ = p.h.send("POST", bookPath, "", jsonKey("same"), string(changed))
	check(t, status == 422, "the key belongs to that request")
	status, _, _ = p.h.send("POST", bookPath, "", map[string]string{"Content-Type": "application/json"}, string(changed))
	check(t, status == 400, "and is needed")
	status, _, _ = p.h.send("POST", bookPath, "", jsonKey("big"), `{"note":"`+strings.Repeat("x", 20000)+`"}`)
	check(t, status == 413, "a visitor sends little")
}

func TestManageTokenCancelAndMove(t *testing.T) {
	p := bookingHost(t)
	page := p.bookingPage(p.olga, object{"roomId": roomA, "dailyCap": 1})
	booked := p.book(wednesday, nil)
	path := "/api/public/bookings/" + str(booked["token"])
	p.h.call("GET", "/api/public/bookings/"+strings.Repeat("a", 48), "", nil, 404)
	got, _ := p.h.call("GET", path, "", nil, 200)
	check(t, obj(got["item"])["status"] == "booked" && obj(got["item"])["canMove"] == true && obj(got["item"])["token"] == nil && obj(got["item"])["zone"] == "Europe/London", "the visitor's page")
	slots, _ := p.h.call("GET", path+"/slots?from=2027-03-10&to=2027-03-10&zone=Europe/Oslo", "", nil, 200)
	check(t, clockText(slots) == "09:00 09:30 10:00 10:30" && p.clocks("olga-intro", "2027-03-10") == "", "the own booking does not stand in the way of a move")
	moved := obj(p.write("POST", path+"/move", "", object{"startMs": wednesday + 3600_000}, 200)["item"])
	check(t, moved["startMs"] == float64(wednesday+3600_000) && moved["status"] == "booked", "an hour later")
	p.write("POST", path+"/move", "", object{"startMs": wednesday + 3600_000}, 200)
	p.write("POST", path+"/move", "", object{"startMs": wednesday + 60_000}, 409)
	items := p.occurrences(p.olga, "from=2027-03-10&to=2027-03-10&zone=Europe/Oslo")
	check(t, len(items) == 1 && items[0]["startMs"] == float64(wednesday+3600_000), "one talk, at its new time")
	p.write("POST", "/api/events", p.gus, inRoom(roomA, "Theirs", object{"start": "2027-03-10T09:00", "end": "2027-03-10T09:30"}), 201)
	list, _ := p.h.call("GET", "/api/booking-pages/"+str(page["id"])+"/bookings?status=booked", p.olga, nil, 200)
	check(t, list["total"] == float64(1) && objects(list["items"])[0]["startMs"] == float64(wednesday+3600_000), "the owner's list follows")
	// Closing the page keeps what is booked; it can be cancelled, not moved.
	p.write("PATCH", "/api/booking-pages/"+str(page["id"]), p.olga, object{"active": false, "version": 1}, 200)
	got, _ = p.h.call("GET", path, "", nil, 200)
	check(t, obj(got["item"])["canMove"] == false && obj(got["item"])["canCancel"] == true, "the page is closed")
	p.write("POST", path+"/move", "", object{"startMs": wednesday + 1800_000}, 409)
	gone := obj(p.write("POST", path+"/cancel", "", object{}, 200)["item"])
	check(t, gone["status"] == "cancelled" && gone["canMove"] == false, "cancelled")
	p.write("POST", path+"/cancel", "", object{}, 200)
	p.write("POST", path+"/move", "", object{"startMs": wednesday}, 409)
	for _, code := range []string{"booking.created", "booking.moved", "booking.cancelled"} {
		check(t, p.h.count("SELECT COUNT(*) FROM notifications WHERE recipient='olga@example.org' AND code=?", code) == 1, "she is told once: "+code)
	}
	one, _ := p.h.call("GET", "/api/booking-pages/"+str(page["id"]), p.olga, nil, 200)
	history := objects(one["history"])
	check(t, len(history) == 5 && history[0]["action"] == "booking.cancel" && history[0]["guest"] == "Kari Nordmann" && obj(one["numbers"])["cancelled"] == float64(1), "the page's history")
	p.write("DELETE", "/api/booking-pages/"+str(page["id"]), p.olga, object{}, 204)
	p.h.call("GET", path, "", nil, 404)
}

func TestWhatTheOwnerDoesHoldsForTheVisitor(t *testing.T) {
	p := bookingHost(t)
	page := p.bookingPage(p.olga, nil)
	path := "/api/public/bookings/" + str(p.book(wednesday, nil)["token"])
	var id string
	if err := p.h.app.store.db.QueryRow("SELECT event_id FROM bookings").Scan(&id); err != nil {
		t.Fatal(err)
	}
	p.write("DELETE", "/api/booking-pages/"+str(page["id"]), p.olga, object{}, 409)
	// Her manager takes over when she leaves; the visitor's link still finds the talk.
	p.exec(t, "UPDATE work_employees SET manager_email='eve@example.org' WHERE email='olga@example.org'")
	p.exec(t, "UPDATE work_employees SET role='admin' WHERE email='eve@example.org'")
	p.write("POST", "/api/people/olga@example.org/offboard", p.eve, object{"meetings": "transfer", "version": p.versionOf("olga@example.org")}, 200)
	got, _ := p.h.call("GET", path, "", nil, 200)
	check(t, obj(got["item"])["status"] == "booked" && obj(got["item"])["canMove"] == false, "the talk stands, with her manager")
	p.write("DELETE", "/api/events/eve@example.org/"+id, p.eve, object{}, 200)
	got, _ = p.h.call("GET", path, "", nil, 200)
	check(t, obj(got["item"])["status"] == "cancelled", "and is off when the calendar says so")
	p.h.setClock(time.Date(2027, 3, 12, 8, 0, 0, 0, time.UTC))
	p.exec(t, "UPDATE events SET status='confirmed' WHERE id=?", id)
	bad := p.write("POST", path+"/cancel", "", object{}, 409)
	check(t, bad["code"] == "bookingClosed", "what is over stays")
}

func TestPublicThrottlePerAddress(t *testing.T) {
	p := bookingHost(t)
	p.bookingPage(p.olga, nil)
	p.bookingPage(p.gus, object{"slug": "gus-intro"})
	for i := 0; i < visitsPerCaller; i++ {
		p.write("POST", bookPath, "", object{}, 422)
	}
	status, body, response := p.h.send("POST", bookPath, "", jsonKey("one-more"), "{}")
	check(t, status == 429 && body["code"] == "rateLimited" && response.Header.Get("Retry-After") != "", "ten writes a minute")
	p.write("POST", "/api/public/booking/gus-intro/book", "", object{}, 422)
	p.h.call("GET", "/api/public/booking/olga-intro", "", nil, 200)
	now := p.h.app.clock()
	p.h.app.now = func() time.Time { return now.Add(61 * time.Second) }
	p.write("POST", bookPath, "", object{}, 422)
	var throttle visitorThrottle
	let := 0
	for i := 0; i < 100; i++ {
		if throttle.take("a-page", "10.0.0."+strconv.Itoa(i), now) == 0 {
			let++
		}
	}
	check(t, let == visitsPerPage, "sixty a minute from everywhere")
	throttle.take("other", "10.0.0.1", now.Add(2*time.Minute))
	check(t, len(throttle.hits) == 2, "and old counts are forgotten")
}

func TestTickerVisitorBooks(t *testing.T) {
	_, h, at := tickerHost(t)
	h.app.now = func() time.Time { return at }
	before := h.count("SELECT COUNT(*) FROM bookings")
	rng := rand.New(rand.NewPCG(3, 3))
	for i := 0; i < 5; i++ {
		tx, err := h.app.store.db.BeginTx(context.Background(), nil)
		if err != nil {
			t.Fatal(err)
		}
		s := &simulated{a: h.app, tx: tx, now: at, rng: rng}
		if err = s.visit(); err != nil && err != errNothing {
			t.Fatal(err)
		}
		if err = tx.Commit(); err != nil {
			t.Fatal(err)
		}
	}
	check(t, h.count("SELECT COUNT(*) FROM bookings") == before+5, "a visitor books")
	check(t, h.count("SELECT COUNT(*) FROM audit_log WHERE action='booking.create' AND user_id<>'system'") == 0, "and the log names System")
}
