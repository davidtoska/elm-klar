package klar

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func TestVirtualClockConcurrent(t *testing.T) {
	start := time.Date(2026, 12, 15, 10, 0, 0, 0, time.UTC)
	clk := NewClock(start)
	if !clk.Now().Equal(start) {
		t.Fatalf("got %v, want %v", clk.Now(), start)
	}
	clk.Advance(90 * time.Second)
	if !clk.Now().Equal(start.Add(90 * time.Second)) {
		t.Fatalf("after advance: %v", clk.Now())
	}
	next := start.Add(2 * time.Hour)
	clk.Set(next)
	if !clk.Now().Equal(next) {
		t.Fatalf("after set: %v", clk.Now())
	}

	// Race test concurrent reads and advances.
	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(2)
		go func() {
			defer wg.Done()
			for j := 0; j < 50; j++ {
				_ = clk.Now()
			}
		}()
		go func() {
			defer wg.Done()
			for j := 0; j < 50; j++ {
				clk.Advance(time.Second)
			}
		}()
	}
	wg.Wait()
	want := next.Add(8 * 50 * time.Second)
	if !clk.Now().Equal(want) {
		t.Fatalf("after concurrent advances: got %v, want %v", clk.Now(), want)
	}
}

func TestCountersAtomicTenantAndRollback(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	if err := EnsureCounters(app.DB()); err != nil {
		t.Fatal(err)
	}

	// Sequential & formatted numbers per tenant.
	n1, err := NextNumber(app.DB(), 1, "INV-2026", 4)
	if err != nil || n1 != "INV-2026-0001" {
		t.Fatalf("n1=%q err=%v", n1, err)
	}
	n2, err := NextNumber(app.DB(), 1, "INV-2026", 4)
	if err != nil || n2 != "INV-2026-0002" {
		t.Fatalf("n2=%q err=%v", n2, err)
	}
	// Trailing hyphen does not double the hyphen.
	n3, err := NextNumber(app.DB(), 1, "ORD-2026-", 5)
	if err != nil || n3 != "ORD-2026-00001" {
		t.Fatalf("n3=%q err=%v", n3, err)
	}
	// Separate tenant starts at 0001 independently.
	t2n1, err := NextNumber(app.DB(), 2, "INV-2026", 4)
	if err != nil || t2n1 != "INV-2026-0001" {
		t.Fatalf("t2n1=%q err=%v", t2n1, err)
	}

	// Ctx.NextNumber rolls back when the route fails.
	app.Route("POST /api/invoices", "thing.write", func(c *Ctx[*person]) (any, error) {
		var in struct {
			Fail bool `json:"fail"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		num, err := c.NextNumber("INV-2026", 4)
		if err != nil {
			return nil, err
		}
		if in.Fail {
			return nil, c.Invalid("fail", "Aborted.", "Avbrutt.")
		}
		return map[string]string{"number": num}, c.Audit("invoice.create", "invoice", 0, num, nil)
	})
	h.signIn("kari@example.com")
	h.call("POST", "/api/invoices", `{"fail":true}`, "Idempotency-Key", "inv-fail").expect(t, 422, "validation")
	ok := h.call("POST", "/api/invoices", `{"fail":false}`, "Idempotency-Key", "inv-ok")
	ok.expect(t, 200, "")
	if ok.json["number"] != "INV-2026-0003" {
		t.Fatalf("expected INV-2026-0003 after rolled-back 0003, got %s", ok.body)
	}

	// Concurrent increments produce strictly unique values 1..40.
	const workers = 4
	const perWorker = 10
	results := make(chan int64, workers*perWorker)
	var wg sync.WaitGroup
	for w := 0; w < workers; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := 0; i < perWorker; i++ {
				v, err := NextCounter(app.DB(), 1, "concurrent")
				if err != nil {
					t.Errorf("NextCounter: %v", err)
					return
				}
				results <- v
			}
		}()
	}
	wg.Wait()
	close(results)
	seen := map[int64]bool{}
	for v := range results {
		if seen[v] {
			t.Fatalf("duplicate counter value %d", v)
		}
		seen[v] = true
	}
	if len(seen) != workers*perWorker {
		t.Fatalf("expected %d unique values, got %d", workers*perWorker, len(seen))
	}
}

func TestJobsScheduleDedupRetryDeadLetterAndAdmin(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	clk := NewClock(time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC))
	app.cfg.Now = clk.Now

	q, err := app.EnableJobs()
	if err != nil {
		t.Fatal(err)
	}
	q.EnableJobsAdmin("thing.write")

	// Track executions of "greet" and flaky "bill".
	var greeted []string
	var mu sync.Mutex
	q.Handle("greet", func(c *Ctx[*person], payload json.RawMessage) error {
		var p struct {
			Name string `json:"name"`
		}
		if err := json.Unmarshal(payload, &p); err != nil {
			return err
		}
		mu.Lock()
		greeted = append(greeted, fmt.Sprintf("t%d:%s", c.Tenant(), p.Name))
		mu.Unlock()
		return c.Audit("greet.sent", "greeting", 1, "Greeted "+p.Name, nil)
	})

	failCount := 0
	q.Handle("bill", func(c *Ctx[*person], payload json.RawMessage) error {
		failCount++
		return errors.New("gateway timeout")
	})

	// DedupKey prevents duplicate active job in same (tenant, kind).
	id1, err := q.Enqueue(app.DB(), 1, "greet", map[string]string{"name": "Kari"}, DedupKey("welcome-kari"))
	if err != nil {
		t.Fatal(err)
	}
	id1Dup, err := q.Enqueue(app.DB(), 1, "greet", map[string]string{"name": "Kari"}, DedupKey("welcome-kari"))
	if err != nil || id1Dup != id1 {
		t.Fatalf("dedup failed: id1=%d id1Dup=%d err=%v", id1, id1Dup, err)
	}
	// Same dedup key in tenant 2 creates a distinct job.
	id2, err := q.Enqueue(app.DB(), 2, "greet", map[string]string{"name": "Vera"}, DedupKey("welcome-kari"))
	if err != nil || id2 == id1 {
		t.Fatalf("cross-tenant dedup collided: id1=%d id2=%d err=%v", id1, id2, err)
	}

	// Future scheduled job is NOT claimed until clock advances.
	futureID, err := q.Enqueue(app.DB(), 1, "greet", map[string]string{"name": "Future"}, RunAt(clk.Now().Add(10*time.Minute)))
	if err != nil {
		t.Fatal(err)
	}

	// RunOnce executes the 2 due jobs and leaves futureID pending.
	n, err := q.RunOnce(context.Background())
	if err != nil || n != 2 {
		t.Fatalf("RunOnce: n=%d err=%v", n, err)
	}
	if cnt := h.count(`SELECT count(*) FROM klar_jobs WHERE id=? AND status='pending'`, futureID); cnt != 1 {
		t.Fatal("future job ran early")
	}
	// Audit rows carry actor "job:greet" and tenant_id.
	if cnt := h.count(`SELECT count(*) FROM klar_audit WHERE action='greet.sent' AND user_name='job:greet' AND user_id IS NULL AND tenant_id=1`); cnt != 1 {
		t.Fatalf("expected job audit row in tenant 1, got %d", cnt)
	}

	// Once done, the same dedupKey can be enqueued again.
	id1Again, err := q.Enqueue(app.DB(), 1, "greet", map[string]string{"name": "Kari2"}, DedupKey("welcome-kari"))
	if err != nil || id1Again == id1 {
		t.Fatalf("expected new job after done: old=%d new=%d err=%v", id1, id1Again, err)
	}

	// Advance clock by 10m -> both futureID and id1Again run.
	clk.Advance(10 * time.Minute)
	n, err = q.RunOnce(context.Background())
	if err != nil || n != 2 {
		t.Fatalf("RunOnce after advance: n=%d err=%v", n, err)
	}

	// Retry with exponential backoff (30s, 60s) then dead on 3rd attempt.
	billID, err := q.Enqueue(app.DB(), 1, "bill", map[string]int{"invoice": 7}, MaxAttempts(3))
	if err != nil {
		t.Fatal(err)
	}
	// Attempt 1 fails -> backoff 30s.
	if n, err := q.RunOnce(context.Background()); err != nil || n != 1 {
		t.Fatalf("attempt 1: n=%d err=%v", n, err)
	}
	// Immediate RunOnce does nothing (still in backoff).
	if n, err := q.RunOnce(context.Background()); err != nil || n != 0 {
		t.Fatalf("during backoff 1: n=%d err=%v", n, err)
	}
	// Advance 29s -> still not due; +1s -> attempt 2 fails -> backoff 60s.
	clk.Advance(29 * time.Second)
	if n, _ := q.RunOnce(context.Background()); n != 0 {
		t.Fatalf("ran at 29s: %d", n)
	}
	clk.Advance(1 * time.Second)
	if n, err := q.RunOnce(context.Background()); err != nil || n != 1 {
		t.Fatalf("attempt 2: n=%d err=%v", n, err)
	}
	// Advance 59s -> still not due; +1s -> attempt 3 fails -> dead.
	clk.Advance(59 * time.Second)
	if n, _ := q.RunOnce(context.Background()); n != 0 {
		t.Fatalf("ran at 59s: %d", n)
	}
	clk.Advance(1 * time.Second)
	if n, err := q.RunOnce(context.Background()); err != nil || n != 1 {
		t.Fatalf("attempt 3: n=%d err=%v", n, err)
	}
	if failCount != 3 {
		t.Fatalf("failCount=%d, want 3", failCount)
	}
	var status, lastErr string
	if err := app.DB().QueryRow(`SELECT status, last_error FROM klar_jobs WHERE id=?`, billID).Scan(&status, &lastErr); err != nil {
		t.Fatal(err)
	}
	if status != "dead" || lastErr != "gateway timeout" {
		t.Fatalf("expected dead with error, got status=%q err=%q", status, lastErr)
	}

	// Admin routes: Emma (reader) gets 403.
	h.signIn("emma@example.com")
	h.call("GET", "/api/jobs", "").expect(t, 403, "forbidden")
	h.call("POST", fmt.Sprintf("/api/jobs/%d/retry", billID), `{}`, "Idempotency-Key", "j-e1").expect(t, 403, "forbidden")

	// Kari (tenant 1, owner) lists tenant 1 jobs only, filtered by status=dead.
	h.signIn("kari@example.com")
	deadList := h.call("GET", "/api/jobs?status=dead&kind=bill", "")
	deadList.expect(t, 200, "")
	if deadList.json["total"] != float64(1) {
		t.Fatalf("expected 1 dead bill job in tenant 1, got %s", deadList.body)
	}
	// Done job cannot be retried (409).
	h.call("POST", fmt.Sprintf("/api/jobs/%d/retry", id1), `{}`, "Idempotency-Key", "j-done").expect(t, 409, "jobNotRetryable")
	// Cross-tenant job cannot be retried by Kari (404).
	h.call("POST", fmt.Sprintf("/api/jobs/%d/retry", id2), `{}`, "Idempotency-Key", "j-cross").expect(t, 404, "notFound")
	// Dead job in tenant 1 CAN be retried.
	retried := h.call("POST", fmt.Sprintf("/api/jobs/%d/retry", billID), `{}`, "Idempotency-Key", "j-retry")
	retried.expect(t, 200, "")
	if retried.json["status"] != "pending" || retried.json["attempts"] != float64(0) {
		t.Fatalf("unexpected retried job: %s", retried.body)
	}
	if cnt := h.count(`SELECT count(*) FROM klar_audit WHERE action='job.retry' AND tenant_id=1`); cnt != 1 {
		t.Fatalf("expected job.retry audit row, got %d", cnt)
	}

	// Expired lease recovery: simulate a crashed worker holding a running lease.
	leaseID, err := q.Enqueue(app.DB(), 1, "greet", map[string]string{"name": "Recovered"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := app.DB().Exec(`UPDATE klar_jobs SET status='running', locked_until=? WHERE id=?`, stamp(clk.Now().Add(time.Minute)), leaseID); err != nil {
		t.Fatal(err)
	}
	// Lease not yet expired -> not reclaimed.
	clk.Advance(30 * time.Second)
	if cnt := h.count(`SELECT count(*) FROM klar_jobs WHERE id=? AND status='running'`, leaseID); cnt != 1 {
		t.Fatal("expected running before expiry")
	}
	// Advance past lease expiry -> reclaimed and executed.
	q.Handle("bill", func(c *Ctx[*person], payload json.RawMessage) error { return nil }) // let retried bill succeed too
	clk.Advance(31 * time.Second)
	if n, err := q.RunOnce(context.Background()); err != nil || n != 2 {
		t.Fatalf("expected 2 jobs (retried bill + expired lease), got n=%d err=%v", n, err)
	}
	if cnt := h.count(`SELECT count(*) FROM klar_jobs WHERE id=? AND status='done'`, leaseID); cnt != 1 {
		t.Fatal("expired lease job was not recovered")
	}
}

func TestJobsConcurrentWorkersAndStartWorker(t *testing.T) {
	h := newHarness(t)
	q, err := h.app.EnableJobs()
	if err != nil {
		t.Fatal(err)
	}
	var ran atomic.Int64
	var seenMu sync.Mutex
	seen := map[int]int{}
	q.Handle("work", func(c *Ctx[*user], payload json.RawMessage) error {
		var p struct {
			Idx int `json:"idx"`
		}
		if err := json.Unmarshal(payload, &p); err != nil {
			return err
		}
		seenMu.Lock()
		seen[p.Idx]++
		seenMu.Unlock()
		ran.Add(1)
		return nil
	})
	for i := 0; i < 15; i++ {
		if _, err := q.Enqueue(h.app.DB(), 0, "work", map[string]int{"idx": i}); err != nil {
			t.Fatal(err)
		}
	}

	// Run 3 concurrent RunOnce callers under -race: every job runs once and only once.
	var wg sync.WaitGroup
	for w := 0; w < 3; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, _ = q.RunOnce(context.Background())
		}()
	}
	wg.Wait()
	if ran.Load() != 15 {
		t.Fatalf("ran=%d, want 15", ran.Load())
	}
	for i := 0; i < 15; i++ {
		if seen[i] != 1 {
			t.Fatalf("job %d ran %d times", i, seen[i])
		}
	}

	// StartWorker picks up a newly enqueued job and stops cleanly.
	doneCh := make(chan struct{}, 1)
	q.Handle("ping", func(c *Ctx[*user], payload json.RawMessage) error {
		select {
		case doneCh <- struct{}{}:
		default:
		}
		return nil
	})
	stop := q.StartWorker(context.Background(), 15*time.Millisecond)
	defer stop()
	if _, err := q.Enqueue(h.app.DB(), 0, "ping", nil); err != nil {
		t.Fatal(err)
	}
	select {
	case <-doneCh:
	case <-time.After(2 * time.Second):
		t.Fatal("worker did not execute ping job in time")
	}
	stop()
	stop() // idempotent stop
}

func TestOutboxAutonomousDeliveryAndAdmin(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	clk := NewClock(time.Date(2026, 12, 15, 12, 0, 0, 0, time.UTC))
	app.cfg.Now = clk.Now

	outbox, err := app.EnableOutbox("thing.write")
	if err != nil {
		t.Fatal(err)
	}

	// Validation on bad inputs.
	if _, err := outbox.QueueEmail(app.DB(), 1, "not-an-email", "Hi", "Body"); err == nil {
		t.Fatal("expected error for invalid email")
	}
	if _, err := outbox.QueueEmail(app.DB(), 1, "a@b.no", "Bad\nSubject", "Body"); err == nil {
		t.Fatal("expected error for newline in subject")
	}
	if _, err := outbox.QueueWebhook(app.DB(), 1, "ftp://example.com/hook", "order.created", nil); err == nil {
		t.Fatal("expected error for non-http webhook URL")
	}
	if _, err := outbox.QueueWebhook(app.DB(), 1, "https://example.com/hook", "", nil); err == nil {
		t.Fatal("expected error for empty event")
	}

	// Queue email + webhook in tenant 1, and email in tenant 2.
	emailID, err := outbox.QueueEmail(app.DB(), 1, "kari@example.com", "Welcome", "Hello Kari")
	if err != nil {
		t.Fatal(err)
	}
	hookID, err := outbox.QueueWebhook(app.DB(), 1, "https://hooks.example.test/orders", "order.created", map[string]any{"id": 9})
	if err != nil {
		t.Fatal(err)
	}
	t2ID, err := outbox.QueueEmail(app.DB(), 2, "vera@example.com", "Tenant 2", "Hi Vera")
	if err != nil {
		t.Fatal(err)
	}

	// Autonomous default: DeliverPending with no sender leaves everything pending.
	sent, failed, err := outbox.DeliverPending(context.Background(), 10)
	if err != nil || sent != 0 || failed != 0 {
		t.Fatalf("autonomous DeliverPending: sent=%d failed=%d err=%v", sent, failed, err)
	}
	if cnt := h.count(`SELECT count(*) FROM klar_outbox WHERE status='pending'`); cnt != 3 {
		t.Fatalf("expected 3 pending items, got %d", cnt)
	}

	// Inspection routes: reader gets 403; Kari sees only tenant 1 items.
	h.signIn("emma@example.com")
	h.call("GET", "/api/outbox", "").expect(t, 403, "forbidden")

	h.signIn("kari@example.com")
	allT1 := h.call("GET", "/api/outbox", "")
	allT1.expect(t, 200, "")
	if allT1.json["total"] != float64(2) {
		t.Fatalf("expected 2 outbox items in tenant 1, got %s", allT1.body)
	}
	hooksOnly := h.call("GET", "/api/outbox?channel=webhook&status=pending", "")
	hooksOnly.expect(t, 200, "")
	if hooksOnly.json["total"] != float64(1) {
		t.Fatalf("expected 1 webhook in tenant 1, got %s", hooksOnly.body)
	}

	// Install custom sender: email succeeds, webhook fails on first attempt.
	var delivered []int64
	var mu sync.Mutex
	failWebhook := true
	outbox.SetSender(func(item OutboxItem) error {
		mu.Lock()
		defer mu.Unlock()
		if item.Channel == "webhook" && failWebhook {
			return errors.New("connection refused")
		}
		delivered = append(delivered, item.ID)
		return nil
	})

	sent, failed, err = outbox.DeliverPending(context.Background(), 10)
	if err != nil || sent != 2 || failed != 1 {
		t.Fatalf("DeliverPending: sent=%d failed=%d err=%v", sent, failed, err)
	}
	if cnt := h.count(`SELECT count(*) FROM klar_outbox WHERE id=? AND status='sent' AND sent_at IS NOT NULL`, emailID); cnt != 1 {
		t.Fatal("email not marked sent")
	}
	if cnt := h.count(`SELECT count(*) FROM klar_outbox WHERE id=? AND status='failed' AND last_error='connection refused'`, hookID); cnt != 1 {
		t.Fatal("webhook not marked failed")
	}

	// Retrying a sent item returns 409; retrying tenant 2's item returns 404.
	h.call("POST", fmt.Sprintf("/api/outbox/%d/retry", emailID), `{}`, "Idempotency-Key", "ob-sent").expect(t, 409, "outboxNotRetryable")
	h.call("POST", fmt.Sprintf("/api/outbox/%d/retry", t2ID), `{}`, "Idempotency-Key", "ob-t2").expect(t, 404, "notFound")

	// Retry failed webhook -> back to pending, audited outbox.retry.
	retried := h.call("POST", fmt.Sprintf("/api/outbox/%d/retry", hookID), `{}`, "Idempotency-Key", "ob-retry")
	retried.expect(t, 200, "")
	if retried.json["status"] != "pending" || retried.json["lastError"] != "" {
		t.Fatalf("unexpected retry response: %s", retried.body)
	}
	if cnt := h.count(`SELECT count(*) FROM klar_audit WHERE action='outbox.retry' AND tenant_id=1`); cnt != 1 {
		t.Fatalf("expected outbox.retry audit row, got %d", cnt)
	}

	// Now webhook succeeds on delivery.
	mu.Lock()
	failWebhook = false
	mu.Unlock()
	sent, failed, err = outbox.DeliverPending(context.Background(), 10)
	if err != nil || sent != 1 || failed != 0 {
		t.Fatalf("second DeliverPending: sent=%d failed=%d err=%v", sent, failed, err)
	}
	if cnt := h.count(`SELECT count(*) FROM klar_outbox WHERE id=? AND status='sent' AND attempts=2`, hookID); cnt != 1 {
		t.Fatal("retried webhook not marked sent with attempts=2")
	}
}

func TestNonTenantedJobsAndOutboxConcurrencyAndRollback(t *testing.T) {
	h := newHarness(t)
	q, err := h.app.EnableJobs()
	if err != nil {
		t.Fatal(err)
	}
	q.EnableJobsAdmin("order.write")

	outbox, err := h.app.EnableOutbox("order.write")
	if err != nil {
		t.Fatal(err)
	}

	// Transactional enqueue + outbox rollback when route fails.
	h.app.Route("POST /api/dispatch", "order.write", func(c *Ctx[*user]) (any, error) {
		var in struct {
			Fail bool `json:"fail"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		if _, err := q.Enqueue(c.DB, c.Tenant(), "notify", map[string]int{"x": 1}); err != nil {
			return nil, err
		}
		if _, err := outbox.QueueEmail(c.DB, c.Tenant(), "ada@example.com", "Dispatched", "Done"); err != nil {
			return nil, err
		}
		if in.Fail {
			return nil, c.Invalid("fail", "Rollback.", "Tilbakerulling.")
		}
		return map[string]bool{"ok": true}, c.Audit("dispatch.ok", "order", 1, "Dispatched", nil)
	})

	h.signIn("ada@example.com")
	h.call("POST", "/api/dispatch", `{"fail":true}`, "Idempotency-Key", "d-fail").expect(t, 422, "validation")
	if h.count(`SELECT count(*) FROM klar_jobs`) != 0 || h.count(`SELECT count(*) FROM klar_outbox`) != 0 {
		t.Fatal("failed route left job or outbox row behind")
	}
	h.call("POST", "/api/dispatch", `{"fail":false}`, "Idempotency-Key", "d-ok").expect(t, 200, "")

	// Non-tenanted GET /api/jobs and GET /api/outbox work cleanly (no Config.Tenant required).
	jl := h.call("GET", "/api/jobs", "")
	jl.expect(t, 200, "")
	if jl.json["total"] != float64(1) {
		t.Fatalf("non-tenanted jobs: %s", jl.body)
	}
	ol := h.call("GET", "/api/outbox", "")
	ol.expect(t, 200, "")
	if ol.json["total"] != float64(1) {
		t.Fatalf("non-tenanted outbox: %s", ol.body)
	}

	// Queue 9 more emails and deliver concurrently across 3 goroutines (1 panics -> marked failed, others sent once).
	for i := 0; i < 9; i++ {
		if _, err := outbox.QueueEmail(h.app.DB(), 0, fmt.Sprintf("u%d@example.com", i), "Batch", "Hello"); err != nil {
			t.Fatal(err)
		}
	}
	var seenMu sync.Mutex
	seen := map[int64]int{}
	outbox.SetSender(func(item OutboxItem) error {
		seenMu.Lock()
		seen[item.ID]++
		seenMu.Unlock()
		if item.Recipient == "u0@example.com" {
			panic("boom")
		}
		return nil
	})
	var wg sync.WaitGroup
	for w := 0; w < 3; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, _, _ = outbox.DeliverPending(context.Background(), 10)
		}()
	}
	wg.Wait()
	if len(seen) != 10 {
		t.Fatalf("expected 10 delivered attempts, got %d", len(seen))
	}
	for id, count := range seen {
		if count != 1 {
			t.Fatalf("outbox item %d delivered %d times", id, count)
		}
	}
	if h.count(`SELECT count(*) FROM klar_outbox WHERE status='sent'`) != 9 {
		t.Fatalf("expected 9 sent items, got %d", h.count(`SELECT count(*) FROM klar_outbox WHERE status='sent'`))
	}
	if h.count(`SELECT count(*) FROM klar_outbox WHERE status='failed' AND last_error LIKE '%panic: boom%'`) != 1 {
		t.Fatal("panicking sender did not mark item failed cleanly")
	}
}

func TestOutboxLeaseRecoveryAndLeaseGuard(t *testing.T) {
	h := newHarness(t)
	clk := NewClock(time.Date(2026, 12, 18, 10, 0, 0, 0, time.UTC))
	h.app.cfg.Now = clk.Now

	// Simulate a legacy klar_outbox table created before locked_until existed.
	if _, err := h.app.DB().Exec(`
		CREATE TABLE klar_outbox(
			id INTEGER PRIMARY KEY,
			tenant_id INTEGER NOT NULL DEFAULT 0,
			channel TEXT NOT NULL,
			recipient TEXT NOT NULL,
			subject TEXT NOT NULL DEFAULT '',
			payload TEXT NOT NULL DEFAULT '{}',
			status TEXT NOT NULL DEFAULT 'pending',
			attempts INTEGER NOT NULL DEFAULT 0,
			last_error TEXT NOT NULL DEFAULT '',
			created_at TEXT NOT NULL,
			sent_at TEXT,
			updated_at TEXT NOT NULL
		)`); err != nil {
		t.Fatal(err)
	}

	outbox, err := h.app.EnableOutbox("order.write")
	if err != nil {
		t.Fatalf("EnableOutbox migration on legacy table: %v", err)
	}

	id, err := outbox.QueueEmail(h.app.DB(), 0, "ada@example.com", "Lease Test", "Body")
	if err != nil {
		t.Fatal(err)
	}

	// Worker 1 claims the item; status becomes 'sending' with a 5m lease.
	item1, lease1, ok, err := outbox.claimPending()
	if err != nil || !ok || item1.ID != id || lease1 == "" {
		t.Fatalf("claim 1: item=%+v lease=%q ok=%v err=%v", item1, lease1, ok, err)
	}

	// Before lease expires (+4m), another worker cannot reclaim it.
	clk.Advance(4 * time.Minute)
	if _, _, ok2, err := outbox.claimPending(); err != nil || ok2 {
		t.Fatalf("expected no claim before expiry: ok=%v err=%v", ok2, err)
	}

	// Advance past lease expiry (+2m, total 6m): worker 2 reclaims the stuck 'sending' item!
	clk.Advance(2 * time.Minute)
	item2, lease2, ok2, err := outbox.claimPending()
	if err != nil || !ok2 || item2.ID != id || item2.Attempts != 2 || lease2 == lease1 {
		t.Fatalf("reclaim failed: item=%+v lease2=%q lease1=%q ok=%v err=%v", item2, lease2, lease1, ok2, err)
	}

	// Stale worker 1 tries to markSent or markFailed with its expired lease1 -> must NOT overwrite worker 2!
	nowStr := stamp(clk.Now())
	if updated, err := outbox.markSent(id, lease1, nowStr); err != nil || updated {
		t.Fatalf("stale markSent should not update row: updated=%v err=%v", updated, err)
	}
	if updated, err := outbox.markFailed(id, lease1, "stale error", nowStr); err != nil || updated {
		t.Fatalf("stale markFailed should not update row: updated=%v err=%v", updated, err)
	}
	var status, lockedUntil string
	if err := h.app.DB().QueryRow(`SELECT status, COALESCE(locked_until, '') FROM klar_outbox WHERE id = ?`, id).Scan(&status, &lockedUntil); err != nil {
		t.Fatal(err)
	}
	if status != "sending" || lockedUntil != lease2 {
		t.Fatalf("row corrupted by stale lease: status=%q locked_until=%q want sending/%q", status, lockedUntil, lease2)
	}

	// Worker 2 completes with its active lease2 -> succeeds!
	if updated, err := outbox.markSent(id, lease2, nowStr); err != nil || !updated {
		t.Fatalf("active markSent failed: updated=%v err=%v", updated, err)
	}
	if h.count(`SELECT count(*) FROM klar_outbox WHERE id = ? AND status = 'sent' AND locked_until IS NULL`, id) != 1 {
		t.Fatal("expected outbox item to be sent with cleared locked_until")
	}
}

func TestJobsLeaseGuardedCompletion(t *testing.T) {
	h := newHarness(t)
	clk := NewClock(time.Date(2026, 12, 18, 11, 0, 0, 0, time.UTC))
	h.app.cfg.Now = clk.Now

	q, err := h.app.EnableJobs()
	if err != nil {
		t.Fatal(err)
	}

	// Test both stale-success and stale-failure against an active reclaimed lease.
	for _, tc := range []struct {
		name      string
		staleErr  error
		maxAtt    int
		wantFinal string
	}{
		{"stale-success-does-not-clobber", nil, 3, "done"},
		{"stale-retry-does-not-clobber", errors.New("slow timeout"), 3, "done"},
		{"stale-dead-does-not-clobber", errors.New("slow fatal"), 1, "done"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var returnErr error
			q.Handle("slow", func(c *Ctx[*user], payload json.RawMessage) error {
				return returnErr
			})
			id, err := q.Enqueue(h.app.DB(), 0, "slow", nil, MaxAttempts(tc.maxAtt))
			if err != nil {
				t.Fatal(err)
			}

			// Worker 1 claims the job.
			j1, ok, err := q.claimNext()
			if err != nil || !ok || j1.id != id {
				t.Fatalf("claim 1 failed: j=%+v ok=%v err=%v", j1, ok, err)
			}

			// Clock advances past 5m lease; worker 2 reclaims the job.
			clk.Advance(6 * time.Minute)
			j2, ok, err := q.claimNext()
			if err != nil || !ok || j2.id != id || j2.lockedUntil == j1.lockedUntil {
				t.Fatalf("claim 2 failed: j2=%+v j1=%+v ok=%v err=%v", j2, j1, ok, err)
			}

			// Slow worker 1 finishes with its stale lease -> must NOT overwrite worker 2's running state!
			returnErr = tc.staleErr
			if err := q.executeClaimed(context.Background(), j1); err != nil {
				t.Fatalf("executeClaimed(j1): %v", err)
			}
			var status, lockedUntil string
			if err := h.app.DB().QueryRow(`SELECT status, COALESCE(locked_until, '') FROM klar_jobs WHERE id = ?`, id).Scan(&status, &lockedUntil); err != nil {
				t.Fatal(err)
			}
			if status != "running" || lockedUntil != j2.lockedUntil {
				t.Fatalf("stale worker overwrote reclaimed job: status=%q locked_until=%q want running/%q", status, lockedUntil, j2.lockedUntil)
			}

			// Active worker 2 finishes cleanly -> marks job done.
			returnErr = nil
			if err := q.executeClaimed(context.Background(), j2); err != nil {
				t.Fatalf("executeClaimed(j2): %v", err)
			}
			if err := h.app.DB().QueryRow(`SELECT status, COALESCE(locked_until, '') FROM klar_jobs WHERE id = ?`, id).Scan(&status, &lockedUntil); err != nil {
				t.Fatal(err)
			}
			if status != tc.wantFinal || lockedUntil != "" {
				t.Fatalf("final state: status=%q locked_until=%q want %q/''", status, lockedUntil, tc.wantFinal)
			}
		})
	}
}
