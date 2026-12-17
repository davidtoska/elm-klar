package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log"
	mrand "math/rand/v2"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"time"
)

// Simulated activity (COMMON 1.17, plan 6): with --simulate one event a company would
// have happens every interval. A step does not write rows by hand: it makes the request
// a person would make, in the process, through the same routes and handlers, so every rule
// holds (the leave rules, the approval chain, the ledger, the notifications). It acts
// through the HR account's short session; the audit rows of the step are then renamed to
// the user "System", so the trail does not say that Kari Moen did them.
//
// The ticker never deletes, and never touches a request that was changed in the last
// 10 minutes.

const recentlyChanged = 10 * time.Minute

type simKind struct {
	name   string
	weight int
	run    func(s *Server, r *mrand.Rand) error
}

// simKinds are the events whose tables exist. Left for the slices that build them: a review
// form submitted (S19), a hire in 2 to 6 weeks (S18a) and a resignation.
var simKinds = []simKind{
	{"vacation", 40, (*Server).simVacation},
	{"decision", 25, (*Server).simDecision},
	{"sick", 15, (*Server).simSick},
	{"task", 12, (*Server).simTask},
}

var simCounter atomic.Int64

// simulateStep makes one event, chosen by weight; an event that finds nothing to do
// (nobody to decide for) is a quiet tick, not an error.
func (s *Server) simulateStep(r *mrand.Rand) error {
	total := 0
	for _, k := range simKinds {
		total += k.weight
	}
	n := r.IntN(total)
	for _, k := range simKinds {
		if n < k.weight {
			return k.run(s, r)
		}
		n -= k.weight
	}
	return nil
}

// startTicker runs simulateStep every interval until the context ends.
func (s *Server) startTicker(ctx context.Context, interval time.Duration) {
	r := mrand.New(mrand.NewPCG(uint64(s.now().Unix()), 17))
	go func() {
		tick := time.NewTicker(interval)
		defer tick.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-tick.C:
				if err := s.simulateStep(r); err != nil {
					log.Println("simulate:", err)
				}
			}
		}
	}()
}

// act makes one request as the HR account and answers its status and JSON body. The
// session lives only for the call.
func (s *Server) act(method, path string, body any) (int, map[string]any, error) {
	var user int64
	if err := s.db.QueryRow(`SELECT id FROM users WHERE role='hr' AND active=1 ORDER BY id LIMIT 1`).Scan(&user); err != nil {
		return 0, nil, nil // a database without an HR account has nobody to act
	}
	raw := make([]byte, 16)
	if _, err := rand.Read(raw); err != nil {
		return 0, nil, err
	}
	token := hex.EncodeToString(raw)
	sum := sha256.Sum256([]byte(token))
	now := s.now().UTC()
	if _, err := s.db.Exec(`INSERT INTO klar_sessions(token_hash,user_id,created_at,expires_at) VALUES(?,?,?,?)`,
		hex.EncodeToString(sum[:]), user, now.Format(time.RFC3339), now.Add(time.Minute).Format(time.RFC3339)); err != nil {
		return 0, nil, err
	}
	hash := hex.EncodeToString(sum[:])
	defer s.db.Exec(`DELETE FROM klar_sessions WHERE token_hash=?`, hash)
	var reader *bytes.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		reader = bytes.NewReader(b)
	} else {
		reader = bytes.NewReader(nil)
	}
	key := fmt.Sprintf("sim-%d-%d", now.UnixNano(), simCounter.Add(1))
	r := httptest.NewRequest(method, path, reader)
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Idempotency-Key", key)
	r.AddCookie(&http.Cookie{Name: "people_session", Value: token})
	w := httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if _, err := s.db.Exec(`UPDATE klar_audit SET user_id=NULL,user_name='System' WHERE idempotency_key=?`, key); err != nil {
		return 0, nil, err
	}
	var out map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out, nil
}

// employeeAt picks the n-th person who works today, in id order.
func (s *Server) simPerson(r *mrand.Rand) int64 {
	today := s.today()
	n := count(s.db, `SELECT COUNT(*) FROM employees WHERE status<>'terminated' AND termination_date='' AND hire_date<?`, today)
	if n == 0 {
		return 0
	}
	var id int64
	_ = s.db.QueryRow(`SELECT id FROM employees WHERE status<>'terminated' AND termination_date='' AND hire_date<? ORDER BY id LIMIT 1 OFFSET ?`, today, r.IntN(n)).Scan(&id)
	return id
}

// weekday moves a date forward to a Monday-to-Friday.
func weekdayOnOrAfter(d time.Time) time.Time {
	for d.Weekday() == time.Saturday || d.Weekday() == time.Sunday {
		d = d.AddDate(0, 0, 1)
	}
	return d
}

// simVacation: a person asks for 1 to 5 working days of vacation in the next 90 days.
func (s *Server) simVacation(r *mrand.Rand) error {
	today, _ := parseDate(s.today())
	for try := 0; try < 6; try++ {
		id := s.simPerson(r)
		if id == 0 {
			return nil
		}
		start := weekdayOnOrAfter(today.AddDate(0, 0, 7+r.IntN(84)))
		end := start.AddDate(0, 0, r.IntN(5))
		code, _, err := s.act("POST", "/api/leave/requests", map[string]any{"employeeId": id, "type": "vacation",
			"startDate": start.Format("2006-01-02"), "endDate": end.Format("2006-01-02"), "reason": ""})
		if err != nil || code == 201 {
			return err
		}
	}
	return nil
}

// simSick: someone registers a sick day, today or the next working day.
func (s *Server) simSick(r *mrand.Rand) error {
	today, _ := parseDate(s.today())
	for try := 0; try < 6; try++ {
		id := s.simPerson(r)
		if id == 0 {
			return nil
		}
		day := weekdayOnOrAfter(today).Format("2006-01-02")
		code, _, err := s.act("POST", "/api/leave/requests", map[string]any{"employeeId": id, "type": "sick",
			"startDate": day, "endDate": day, "reason": ""})
		if err != nil || code == 201 {
			return err
		}
	}
	return nil
}

// simDecision: a request that has waited for more than a day is decided, approved in
// nine cases of ten. A request someone touched in the last 10 minutes is left alone.
func (s *Server) simDecision(r *mrand.Rand) error {
	now := s.now().UTC()
	old := now.Add(-24 * time.Hour).Format(time.RFC3339)
	recent := now.Add(-recentlyChanged).Format(time.RFC3339)
	n := count(s.db, `SELECT COUNT(*) FROM leave_requests WHERE status='pending' AND created_at<? AND updated_at<?`, old, recent)
	if n == 0 {
		return nil
	}
	if n > 20 {
		n = 20
	}
	var id int64
	if err := s.db.QueryRow(`SELECT id FROM leave_requests WHERE status='pending' AND created_at<? AND updated_at<? ORDER BY id LIMIT 1 OFFSET ?`, old, recent, r.IntN(n)).Scan(&id); err != nil {
		return nil
	}
	approve := r.IntN(10) < 9
	comment := ""
	if !approve {
		comment = "The team cannot manage without you in that period."
	}
	_, _, err := s.act("POST", fmt.Sprintf("/api/leave/requests/%d/decision", id), map[string]any{"approve": approve, "comment": comment})
	return err
}

// simTask: an open checklist task of a person is done, by the person it is assigned to.
func (s *Server) simTask(r *mrand.Rand) error {
	n := count(s.db, `SELECT COUNT(*) FROM checklist_tasks t JOIN checklist_runs c ON c.id=t.run_id WHERE t.status='open' AND t.kind='tick' AND c.status='running'`)
	if n == 0 {
		return nil
	}
	var id int64
	if err := s.db.QueryRow(`SELECT t.id FROM checklist_tasks t JOIN checklist_runs c ON c.id=t.run_id WHERE t.status='open' AND t.kind='tick' AND c.status='running' ORDER BY t.id LIMIT 1 OFFSET ?`, r.IntN(n)).Scan(&id); err != nil {
		return nil
	}
	_, _, err := s.act("POST", fmt.Sprintf("/api/checklist-tasks/%d/done", id), map[string]any{})
	return err
}
