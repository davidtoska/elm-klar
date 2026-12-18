package klar

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"strings"
	"sync"
	"time"
)

const jobsSchema = `
CREATE TABLE IF NOT EXISTS klar_jobs(
  id INTEGER PRIMARY KEY,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  kind TEXT NOT NULL,
  payload TEXT NOT NULL DEFAULT '{}',
  status TEXT NOT NULL DEFAULT 'pending',
  run_at TEXT NOT NULL,
  locked_until TEXT,
  attempts INTEGER NOT NULL DEFAULT 0,
  max_attempts INTEGER NOT NULL DEFAULT 5,
  last_error TEXT NOT NULL DEFAULT '',
  dedup_key TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS klar_jobs_due ON klar_jobs(status, run_at, id);
CREATE INDEX IF NOT EXISTS klar_jobs_tenant ON klar_jobs(tenant_id, status, id);
CREATE UNIQUE INDEX IF NOT EXISTS klar_jobs_dedup ON klar_jobs(tenant_id, kind, dedup_key)
  WHERE dedup_key != '' AND status IN ('pending', 'running');
`

const jobLeaseDuration = 5 * time.Minute

// JobOption configures a job enqueued with JobQueue.Enqueue.
type JobOption func(*jobConfig)

type jobConfig struct {
	runAt       time.Time
	hasRunAt    bool
	maxAttempts int
	dedupKey    string
}

// RunAt schedules the job to run no earlier than t.
func RunAt(t time.Time) JobOption {
	return func(c *jobConfig) {
		c.runAt = t
		c.hasRunAt = true
	}
}

// MaxAttempts sets the maximum number of attempts before the job moves to "dead".
// Values below 1 are rejected by Enqueue.
func MaxAttempts(n int) JobOption {
	return func(c *jobConfig) {
		c.maxAttempts = n
	}
}

// DedupKey prevents duplicate active (pending or running) jobs with the same
// (tenant, kind, dedupKey). Enqueueing while an active duplicate exists returns the
// existing job's id without creating a new row.
func DedupKey(key string) JobOption {
	return func(c *jobConfig) {
		c.dedupKey = strings.TrimSpace(key)
	}
}

// JobRecord is one row from klar_jobs returned by the admin inspection API.
type JobRecord struct {
	ID          int64           `json:"id"`
	TenantID    int64           `json:"tenantId"`
	Kind        string          `json:"kind"`
	Payload     json.RawMessage `json:"payload"`
	Status      string          `json:"status"`
	RunAt       string          `json:"runAt"`
	LockedUntil string          `json:"lockedUntil,omitempty"`
	Attempts    int             `json:"attempts"`
	MaxAttempts int             `json:"maxAttempts"`
	LastError   string          `json:"lastError"`
	DedupKey    string          `json:"dedupKey,omitempty"`
	CreatedAt   string          `json:"createdAt"`
	UpdatedAt   string          `json:"updatedAt"`
}

// JobQueue is a durable SQLite-backed job queue and scheduler bound to an App.
type JobQueue[U Account] struct {
	app      *App[U]
	mu       sync.RWMutex
	handlers map[string]func(c *Ctx[U], payload json.RawMessage) error
	// OnError is called when StartWorker catches an error or panic. When nil, errors
	// are logged with log.Printf.
	OnError func(error)
}

// EnableJobs creates the klar_jobs table and returns a JobQueue bound to the App.
func (a *App[U]) EnableJobs() (*JobQueue[U], error) {
	if _, err := a.db.Exec(jobsSchema); err != nil {
		return nil, err
	}
	return &JobQueue[U]{
		app:      a,
		handlers: map[string]func(c *Ctx[U], payload json.RawMessage) error{},
	}, nil
}

// Handle registers the handler for jobs of the given kind.
func (q *JobQueue[U]) Handle(kind string, fn func(c *Ctx[U], payload json.RawMessage) error) {
	q.mu.Lock()
	q.handlers[kind] = fn
	q.mu.Unlock()
}

// Enqueue inserts a durable job into klar_jobs using db (pass Ctx.DB to enqueue
// transactionally inside a request or App.Run). When DedupKey is set and an active
// (pending or running) job with the same (tenant, kind, dedupKey) already exists, Enqueue
// returns that existing job's id without creating a duplicate.
func (q *JobQueue[U]) Enqueue(db DB, tenantID int64, kind string, payload any, opts ...JobOption) (int64, error) {
	if db == nil {
		return 0, errors.New("klar: Enqueue db is nil")
	}
	if tenantID < 0 {
		return 0, fmt.Errorf("klar: Enqueue tenantID must be >= 0, got %d", tenantID)
	}
	kind = strings.TrimSpace(kind)
	if len(kind) < 1 || len(kind) > 80 {
		return 0, fmt.Errorf("klar: Enqueue kind must be 1 to 80 characters, got %q", kind)
	}
	cfg := jobConfig{maxAttempts: 5}
	for _, opt := range opts {
		if opt != nil {
			opt(&cfg)
		}
	}
	if cfg.maxAttempts < 1 {
		return 0, fmt.Errorf("klar: Enqueue maxAttempts must be >= 1, got %d", cfg.maxAttempts)
	}
	if len(cfg.dedupKey) > 120 {
		return 0, fmt.Errorf("klar: Enqueue dedupKey must be at most 120 characters")
	}
	rawPayload, err := marshalJSONPayload(payload)
	if err != nil {
		return 0, err
	}
	now := q.app.cfg.Now()
	runAt := now
	if cfg.hasRunAt {
		runAt = cfg.runAt
	}
	nowStr := stamp(now)
	runAtStr := stamp(runAt)

	if cfg.dedupKey != "" {
		res, err := db.Exec(`
			INSERT OR IGNORE INTO klar_jobs(tenant_id, kind, payload, status, run_at, max_attempts, dedup_key, created_at, updated_at)
			VALUES(?, ?, ?, 'pending', ?, ?, ?, ?, ?)`,
			tenantID, kind, rawPayload, runAtStr, cfg.maxAttempts, cfg.dedupKey, nowStr, nowStr,
		)
		if err != nil {
			return 0, err
		}
		n, err := res.RowsAffected()
		if err != nil {
			return 0, err
		}
		if n == 0 {
			var existingID int64
			err = db.QueryRow(`
				SELECT id FROM klar_jobs
				WHERE tenant_id = ? AND kind = ? AND dedup_key = ? AND status IN ('pending', 'running')`,
				tenantID, kind, cfg.dedupKey,
			).Scan(&existingID)
			if err != nil {
				return 0, err
			}
			return existingID, nil
		}
		return res.LastInsertId()
	}

	res, err := db.Exec(`
		INSERT INTO klar_jobs(tenant_id, kind, payload, status, run_at, max_attempts, dedup_key, created_at, updated_at)
		VALUES(?, ?, ?, 'pending', ?, ?, '', ?, ?)`,
		tenantID, kind, rawPayload, runAtStr, cfg.maxAttempts, nowStr, nowStr,
	)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

type claimedJob struct {
	id          int64
	tenantID    int64
	kind        string
	payload     string
	attempts    int
	maxAttempts int
	lockedUntil string
}

// RunOnce claims and executes all currently due pending jobs (and jobs whose running lease
// has expired) until none remain or ctx is cancelled. Each job runs inside App.Run with
// Actor "job:" + kind and its Tenant. Failures retry with exponential backoff
// (30s * 2^(attempts-1)) until attempts >= max_attempts, when the job moves to "dead".
func (q *JobQueue[U]) RunOnce(ctx context.Context) (int, error) {
	processed := 0
	for {
		if err := ctx.Err(); err != nil {
			return processed, err
		}
		job, ok, err := q.claimNext()
		if err != nil {
			return processed, err
		}
		if !ok {
			return processed, nil
		}
		processed++
		if err := q.executeClaimed(ctx, job); err != nil {
			return processed, err
		}
	}
}

func (q *JobQueue[U]) claimNext() (claimedJob, bool, error) {
	now := q.app.cfg.Now()
	nowStr := stamp(now)
	leaseStr := stamp(now.Add(jobLeaseDuration))
	var j claimedJob
	err := q.app.db.QueryRow(`
		UPDATE klar_jobs
		SET status = 'running',
		    locked_until = ?,
		    attempts = attempts + 1,
		    updated_at = ?
		WHERE id = (
			SELECT id FROM klar_jobs
			WHERE (status = 'pending' AND run_at <= ?)
			   OR (status = 'running' AND locked_until IS NOT NULL AND locked_until <= ?)
			ORDER BY run_at ASC, id ASC
			LIMIT 1
		)
		RETURNING id, tenant_id, kind, payload, attempts, max_attempts`,
		leaseStr, nowStr, nowStr, nowStr,
	).Scan(&j.id, &j.tenantID, &j.kind, &j.payload, &j.attempts, &j.maxAttempts)
	if errors.Is(err, sql.ErrNoRows) {
		return claimedJob{}, false, nil
	}
	if err != nil {
		return claimedJob{}, false, err
	}
	j.lockedUntil = leaseStr
	return j, true, nil
}

func (q *JobQueue[U]) executeClaimed(ctx context.Context, j claimedJob) error {
	q.mu.RLock()
	fn := q.handlers[j.kind]
	q.mu.RUnlock()

	var runErr error
	if fn == nil {
		runErr = fmt.Errorf("klar: no handler registered for job kind %q", j.kind)
	} else {
		runErr = q.app.RunContext(ctx, Job{Actor: "job:" + j.kind, Tenant: j.tenantID}, func(c *Ctx[U]) (any, error) {
			return nil, fn(c, json.RawMessage(j.payload))
		})
	}

	doneNow := q.app.cfg.Now()
	doneStr := stamp(doneNow)
	if runErr == nil {
		_, err := q.app.db.Exec(`
			UPDATE klar_jobs
			SET status = 'done', locked_until = NULL, last_error = '', updated_at = ?
			WHERE id = ? AND status = 'running' AND locked_until = ?`,
			doneStr, j.id, j.lockedUntil,
		)
		return err
	}

	errMsg := runErr.Error()
	if j.attempts >= j.maxAttempts {
		_, err := q.app.db.Exec(`
			UPDATE klar_jobs
			SET status = 'dead', locked_until = NULL, last_error = ?, updated_at = ?
			WHERE id = ? AND status = 'running' AND locked_until = ?`,
			errMsg, doneStr, j.id, j.lockedUntil,
		)
		return err
	}

	shift := j.attempts - 1
	if shift < 0 {
		shift = 0
	}
	if shift > 16 {
		shift = 16
	}
	backoff := 30 * time.Second * time.Duration(1<<shift)
	nextRun := stamp(doneNow.Add(backoff))
	_, err := q.app.db.Exec(`
		UPDATE klar_jobs
		SET status = 'pending', run_at = ?, locked_until = NULL, last_error = ?, updated_at = ?
		WHERE id = ? AND status = 'running' AND locked_until = ?`,
		nextRun, errMsg, doneStr, j.id, j.lockedUntil,
	)
	return err
}

// StartWorker runs RunOnce periodically in a background goroutine until ctx is cancelled
// or the returned stop function is called. stop waits for the worker goroutine to exit.
func (q *JobQueue[U]) StartWorker(ctx context.Context, interval time.Duration) (stop func()) {
	if interval <= 0 {
		interval = time.Second
	}
	reportErr := func(err error) {
		if err == nil || errors.Is(err, context.Canceled) {
			return
		}
		if q.OnError != nil {
			q.OnError(err)
			return
		}
		log.Printf("%s: job worker error: %v", q.app.cfg.Name, err)
	}
	runSafe := func(wctx context.Context) {
		defer func() {
			if p := recover(); p != nil {
				reportErr(fmt.Errorf("klar: job worker panic: %v", p))
			}
		}()
		if _, err := q.RunOnce(wctx); err != nil {
			reportErr(err)
		}
	}
	wctx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		runSafe(wctx)
		ticker := time.NewTicker(interval)
		defer ticker.Stop()
		for {
			select {
			case <-wctx.Done():
				return
			case <-ticker.C:
				runSafe(wctx)
			}
		}
	}()
	var once sync.Once
	return func() {
		once.Do(func() {
			cancel()
			<-done
		})
	}
}

// EnableJobsAdmin registers admin inspection and retry routes for klar_jobs guarded by
// permission:
//   - GET /api/jobs (paged list filtered by status and kind, tenant-scoped)
//   - POST /api/jobs/{id}/retry (re-queues a dead or failed job)
func (q *JobQueue[U]) EnableJobsAdmin(permission string) {
	q.app.EnableJobsAdmin(permission)
}

// EnableJobsAdmin registers admin inspection and retry routes for klar_jobs guarded by
// permission. Call EnableJobs first to ensure the table exists.
func (a *App[U]) EnableJobsAdmin(permission string) {
	a.Route("GET /api/jobs", permission, a.listJobs)
	a.Route("POST /api/jobs/{id}/retry", permission, a.retryJob)
}

func (a *App[U]) listJobs(c *Ctx[U]) (any, error) {
	statuses, err1 := c.Values("status", "pending", "running", "done", "dead")
	kinds, err2 := c.Values("kind")
	if err := errors.Join(err1, err2); err != nil {
		return nil, err
	}
	l := List{
		Columns: `id, tenant_id, kind, payload, status, run_at, COALESCE(locked_until, ''), attempts, max_attempts, last_error, dedup_key, created_at, updated_at`,
		From:    "klar_jobs",
		Sorts: map[string]string{
			"id":        "id",
			"runAt":     "run_at",
			"createdAt": "created_at",
			"updatedAt": "updated_at",
			"status":    "status",
			"kind":      "kind",
		},
		Sort: "id",
		Desc: true,
		Key:  "id",
	}
	if a.cfg.Tenant != nil {
		l.Tenant = "tenant_id"
	} else {
		l.Where("tenant_id = ?", c.Tenant())
	}
	In(&l, "status", statuses)
	In(&l, "kind", kinds)
	return c.Page(&l, scanJobRecord)
}

func (a *App[U]) retryJob(c *Ctx[U]) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	query := `SELECT id, tenant_id, kind, payload, status, run_at, COALESCE(locked_until, ''), attempts, max_attempts, last_error, dedup_key, created_at, updated_at FROM klar_jobs WHERE id = ?`
	args := []any{id}
	if a.cfg.Tenant == nil || c.Tenant() != 0 {
		query += ` AND tenant_id = ?`
		args = append(args, c.Tenant())
	}
	var j JobRecord
	var payload string
	err = c.DB.QueryRow(query, args...).Scan(
		&j.ID, &j.TenantID, &j.Kind, &payload, &j.Status, &j.RunAt, &j.LockedUntil,
		&j.Attempts, &j.MaxAttempts, &j.LastError, &j.DedupKey, &j.CreatedAt, &j.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	j.Payload = json.RawMessage(payload)

	retryable := j.Status == "dead" || (j.Status == "pending" && j.Attempts > 0)
	if !retryable {
		return nil, c.Fail(409, "jobNotRetryable",
			"Only dead or failed jobs can be retried.",
			"Bare feilede jobber kan kjøres på nytt.")
	}
	if j.DedupKey != "" && j.Status == "dead" {
		var active int
		if err := c.DB.QueryRow(`
			SELECT count(*) FROM klar_jobs
			WHERE tenant_id = ? AND kind = ? AND dedup_key = ? AND status IN ('pending', 'running') AND id != ?`,
			j.TenantID, j.Kind, j.DedupKey, j.ID,
		).Scan(&active); err != nil {
			return nil, err
		}
		if active > 0 {
			return nil, c.Fail(409, "conflict",
				"An active job with the same deduplication key already exists.",
				"En aktiv jobb med samme dedupliseringsnøkkel finnes allerede.")
		}
	}
	nowStr := stamp(c.Now())
	if _, err := c.DB.Exec(`
		UPDATE klar_jobs
		SET status = 'pending', run_at = ?, locked_until = NULL, attempts = 0, last_error = '', updated_at = ?
		WHERE id = ?`,
		nowStr, nowStr, j.ID,
	); err != nil {
		return nil, err
	}
	j.Status = "pending"
	j.RunAt = nowStr
	j.LockedUntil = ""
	j.Attempts = 0
	j.LastError = ""
	j.UpdatedAt = nowStr
	if err := c.Audit("job.retry", "job", j.ID, "Job "+j.Kind+" re-queued", map[string]any{"kind": j.Kind}); err != nil {
		return nil, err
	}
	return j, nil
}

func scanJobRecord(rows *sql.Rows) (any, error) {
	var j JobRecord
	var payload string
	if err := rows.Scan(
		&j.ID, &j.TenantID, &j.Kind, &payload, &j.Status, &j.RunAt, &j.LockedUntil,
		&j.Attempts, &j.MaxAttempts, &j.LastError, &j.DedupKey, &j.CreatedAt, &j.UpdatedAt,
	); err != nil {
		return nil, err
	}
	j.Payload = json.RawMessage(payload)
	return j, nil
}

func marshalJSONPayload(payload any) (string, error) {
	if payload == nil {
		return "{}", nil
	}
	if raw, ok := payload.(json.RawMessage); ok {
		trimmed := bytes.TrimSpace(raw)
		if len(trimmed) == 0 {
			return "{}", nil
		}
		if !json.Valid(trimmed) {
			return "", errors.New("klar: payload is not valid JSON")
		}
		var buf bytes.Buffer
		if err := json.Compact(&buf, trimmed); err != nil {
			return "", err
		}
		return buf.String(), nil
	}
	b, err := json.Marshal(payload)
	if err != nil {
		return "", err
	}
	return string(b), nil
}
