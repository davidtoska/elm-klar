package klar

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"net/url"
	"strings"
	"sync"
	"time"
)

const outboxSchema = `
CREATE TABLE IF NOT EXISTS klar_outbox(
  id INTEGER PRIMARY KEY,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  channel TEXT NOT NULL,
  recipient TEXT NOT NULL,
  subject TEXT NOT NULL DEFAULT '',
  payload TEXT NOT NULL DEFAULT '{}',
  status TEXT NOT NULL DEFAULT 'pending',
  locked_until TEXT,
  attempts INTEGER NOT NULL DEFAULT 0,
  last_error TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL,
  sent_at TEXT,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS klar_outbox_status ON klar_outbox(status, id);
CREATE INDEX IF NOT EXISTS klar_outbox_tenant ON klar_outbox(tenant_id, channel, status, id);
`

const outboxLeaseDuration = 5 * time.Minute

// OutboxItem is one email or webhook row stored in klar_outbox.
type OutboxItem struct {
	ID        int64           `json:"id"`
	TenantID  int64           `json:"tenantId"`
	Channel   string          `json:"channel"`
	Recipient string          `json:"recipient"`
	Subject   string          `json:"subject"`
	Payload   json.RawMessage `json:"payload"`
	Status    string          `json:"status"`
	Attempts  int             `json:"attempts"`
	LastError string          `json:"lastError"`
	CreatedAt string          `json:"createdAt"`
	SentAt    string          `json:"sentAt,omitempty"`
	UpdatedAt string          `json:"updatedAt"`
}

// Outbox stores outgoing emails and webhooks transactionally in SQLite without making
// external network calls by default. Applications inspect items through the admin routes
// and may optionally attach a custom sender via SetSender or SetSenderContext for DeliverPending.
type Outbox[U Account] struct {
	app       *App[U]
	mu        sync.RWMutex
	sender    func(item OutboxItem) error
	senderCtx func(ctx context.Context, item OutboxItem) error

	// AllowPrivateWebhooks allows loopback/private/link-local webhook URLs (default false).
	AllowPrivateWebhooks bool
	// MaxAttempts configures automatic exponential backoff retries before marking an item
	// "failed". Default <= 1 marks an item "failed" immediately on first delivery error.
	MaxAttempts int
	// OnError is called when StartWorker encounters a delivery error or panic.
	OnError func(error)
}

// EnableOutbox creates the klar_outbox table, registers admin inspection routes guarded
// by adminPermission (GET /api/outbox and POST /api/outbox/{id}/retry), and returns the
// Outbox service.
func (a *App[U]) EnableOutbox(adminPermission string) (*Outbox[U], error) {
	if adminPermission == "" {
		return nil, errors.New("klar: EnableOutbox requires a permission (use klar.SignedIn or an application permission)")
	}
	if _, err := a.db.Exec(outboxSchema); err != nil {
		return nil, err
	}
	if err := ensureOutboxLockedUntil(a.db); err != nil {
		return nil, err
	}
	o := &Outbox[U]{app: a}
	a.Route("GET /api/outbox", adminPermission, o.listOutbox)
	a.Route("POST /api/outbox/{id}/retry", adminPermission, o.retryOutbox)
	return o, nil
}

// QueueEmail stores an outgoing email row in klar_outbox using db (pass Ctx.DB to queue
// inside the active transaction). It never performs network I/O.
func (o *Outbox[U]) QueueEmail(db DB, tenantID int64, to, subject, body string) (int64, error) {
	if db == nil {
		return 0, errors.New("klar: QueueEmail db is nil")
	}
	if tenantID < 0 {
		return 0, fmt.Errorf("klar: QueueEmail tenantID must be >= 0, got %d", tenantID)
	}
	to = strings.TrimSpace(to)
	subject = strings.TrimSpace(subject)
	if to == "" || !strings.Contains(to, "@") || strings.ContainsAny(to, " \t\r\n") {
		return 0, fmt.Errorf("klar: QueueEmail invalid recipient %q", to)
	}
	if subject == "" || strings.ContainsAny(subject, "\r\n") {
		return 0, errors.New("klar: QueueEmail subject is required and may not contain newlines")
	}
	raw, err := json.Marshal(map[string]string{"body": body})
	if err != nil {
		return 0, err
	}
	now := stamp(o.app.cfg.Now())
	res, err := db.Exec(`
		INSERT INTO klar_outbox(tenant_id, channel, recipient, subject, payload, status, created_at, updated_at)
		VALUES(?, 'email', ?, ?, ?, 'pending', ?, ?)`,
		tenantID, to, subject, string(raw), now, now,
	)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

// QueueWebhook stores an outgoing webhook row in klar_outbox using db (pass Ctx.DB to
// queue inside the active transaction). It never performs network I/O.
func (o *Outbox[U]) QueueWebhook(db DB, tenantID int64, targetURL, event string, payload any) (int64, error) {
	if db == nil {
		return 0, errors.New("klar: QueueWebhook db is nil")
	}
	if tenantID < 0 {
		return 0, fmt.Errorf("klar: QueueWebhook tenantID must be >= 0, got %d", tenantID)
	}
	targetURL = strings.TrimSpace(targetURL)
	if err := validateWebhookURL(targetURL, o.AllowPrivateWebhooks); err != nil {
		return 0, err
	}
	event = strings.TrimSpace(event)
	if event == "" || len(event) > 120 || strings.ContainsAny(event, " \t\r\n") {
		return 0, fmt.Errorf("klar: QueueWebhook invalid event %q", event)
	}
	if payload == nil {
		payload = map[string]any{}
	}
	raw, err := json.Marshal(map[string]any{
		"event":   event,
		"payload": payload,
	})
	if err != nil {
		return 0, err
	}
	now := stamp(o.app.cfg.Now())
	res, err := db.Exec(`
		INSERT INTO klar_outbox(tenant_id, channel, recipient, subject, payload, status, created_at, updated_at)
		VALUES(?, 'webhook', ?, ?, ?, 'pending', ?, ?)`,
		tenantID, targetURL, event, string(raw), now, now,
	)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

// SetSender installs an optional delivery callback used by DeliverPending. Passing nil
// returns the outbox to autonomous mode where items stay pending for inspection.
func (o *Outbox[U]) SetSender(fn func(item OutboxItem) error) {
	o.mu.Lock()
	o.sender = fn
	if fn != nil {
		o.senderCtx = nil
	}
	o.mu.Unlock()
}

// SetSenderContext installs a context-aware delivery callback used by DeliverPending.
func (o *Outbox[U]) SetSenderContext(fn func(ctx context.Context, item OutboxItem) error) {
	o.mu.Lock()
	o.senderCtx = fn
	if fn != nil {
		o.sender = nil
	}
	o.mu.Unlock()
}

// StartWorker runs DeliverPending periodically until ctx is cancelled or stop is called.
func (o *Outbox[U]) StartWorker(ctx context.Context, interval time.Duration, batch int) (stop func()) {
	if interval <= 0 {
		interval = time.Second
	}
	if batch <= 0 {
		batch = 50
	}
	reportErr := func(err error) {
		if err == nil || errors.Is(err, context.Canceled) {
			return
		}
		if o.OnError != nil {
			o.OnError(err)
			return
		}
		log.Printf("%s: outbox worker error: %v", o.app.cfg.Name, err)
	}
	runSafe := func(wctx context.Context) {
		defer func() {
			if p := recover(); p != nil {
				reportErr(fmt.Errorf("klar: outbox worker panic: %v", p))
			}
		}()
		if _, _, err := o.DeliverPending(wctx, batch); err != nil {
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

// DeliverPending delivers up to limit pending outbox items using the sender installed via
// SetSender or SetSenderContext. When no sender is installed, it leaves all rows untouched
// in "pending" and returns (0, 0, nil).
func (o *Outbox[U]) DeliverPending(ctx context.Context, limit int) (sent int, failed int, err error) {
	o.mu.RLock()
	sender := o.sender
	senderCtx := o.senderCtx
	o.mu.RUnlock()
	if sender == nil && senderCtx == nil {
		return 0, 0, nil
	}
	if limit <= 0 {
		limit = 50
	}
	maxAttempts := o.MaxAttempts
	for i := 0; i < limit; i++ {
		if cerr := ctx.Err(); cerr != nil {
			return sent, failed, cerr
		}
		item, lease, ok, cerr := o.claimPending()
		if cerr != nil {
			return sent, failed, cerr
		}
		if !ok {
			return sent, failed, nil
		}
		sendErr := func() (serr error) {
			defer func() {
				if p := recover(); p != nil {
					serr = fmt.Errorf("klar: outbox sender panic: %v", p)
				}
			}()
			if senderCtx != nil {
				return senderCtx(ctx, item)
			}
			return sender(item)
		}()
		nowTime := o.app.cfg.Now()
		nowStr := stamp(nowTime)
		if sendErr == nil {
			updated, uerr := o.markSent(item.ID, lease, nowStr)
			if uerr != nil {
				return sent, failed, uerr
			}
			if updated {
				sent++
			}
		} else if maxAttempts > 1 && item.Attempts < maxAttempts {
			shift := item.Attempts - 1
			if shift < 0 {
				shift = 0
			}
			if shift > 10 {
				shift = 10
			}
			backoff := 30 * time.Second * time.Duration(1<<shift)
			retryAt := stamp(nowTime.Add(backoff))
			if _, uerr := o.scheduleRetry(item.ID, lease, sendErr.Error(), retryAt, nowStr); uerr != nil {
				return sent, failed, uerr
			}
		} else {
			updated, uerr := o.markFailed(item.ID, lease, sendErr.Error(), nowStr)
			if uerr != nil {
				return sent, failed, uerr
			}
			if updated {
				failed++
			}
		}
	}
	return sent, failed, nil
}

func (o *Outbox[U]) markSent(id int64, lease, nowStr string) (bool, error) {
	res, err := o.app.db.Exec(`
		UPDATE klar_outbox
		SET status = 'sent', sent_at = ?, locked_until = NULL, last_error = '', updated_at = ?
		WHERE id = ? AND status = 'sending' AND locked_until = ?`,
		nowStr, nowStr, id, lease,
	)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n > 0, err
}

func (o *Outbox[U]) scheduleRetry(id int64, lease, errMsg, retryAt, nowStr string) (bool, error) {
	res, err := o.app.db.Exec(`
		UPDATE klar_outbox
		SET status = 'pending', locked_until = ?, last_error = ?, updated_at = ?
		WHERE id = ? AND status = 'sending' AND locked_until = ?`,
		retryAt, errMsg, nowStr, id, lease,
	)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n > 0, err
}

func (o *Outbox[U]) markFailed(id int64, lease, errMsg, nowStr string) (bool, error) {
	res, err := o.app.db.Exec(`
		UPDATE klar_outbox
		SET status = 'failed', locked_until = NULL, last_error = ?, updated_at = ?
		WHERE id = ? AND status = 'sending' AND locked_until = ?`,
		errMsg, nowStr, id, lease,
	)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n > 0, err
}

func validateWebhookURL(targetURL string, allowPrivate bool) error {
	u, err := url.Parse(targetURL)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return fmt.Errorf("klar: QueueWebhook invalid targetURL %q", targetURL)
	}
	if u.User != nil {
		return fmt.Errorf("klar: QueueWebhook targetURL must not contain credentials")
	}
	if !allowPrivate {
		host := strings.ToLower(strings.TrimSuffix(u.Hostname(), "."))
		if host == "" || host == "localhost" || strings.HasSuffix(host, ".localhost") || strings.HasSuffix(host, ".local") || strings.HasSuffix(host, ".internal") {
			return fmt.Errorf("klar: QueueWebhook targetURL host %q is not allowed", host)
		}
		if ip := net.ParseIP(host); ip != nil {
			if ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() || ip.IsUnspecified() {
				return fmt.Errorf("klar: QueueWebhook targetURL IP %q is not allowed", host)
			}
		}
	}
	return nil
}

func (o *Outbox[U]) claimPending() (OutboxItem, string, bool, error) {
	now := o.app.cfg.Now()
	nowStr := stamp(now)
	leaseStr := stamp(now.Add(outboxLeaseDuration))
	maxReclaim := o.MaxAttempts
	if maxReclaim < 5 {
		maxReclaim = 5
	}
	var item OutboxItem
	var payload string
	err := o.app.db.QueryRow(`
		UPDATE klar_outbox
		SET status = 'sending',
		    locked_until = ?,
		    attempts = attempts + 1,
		    updated_at = ?
		WHERE id = (
			SELECT id FROM klar_outbox
			WHERE (status = 'pending' AND (locked_until IS NULL OR locked_until <= ?))
			   OR (status = 'sending' AND (locked_until IS NULL OR locked_until <= ?) AND attempts < ?)
			ORDER BY id ASC
			LIMIT 1
		)
		RETURNING id, tenant_id, channel, recipient, subject, payload, status, attempts, last_error, created_at, COALESCE(sent_at, ''), updated_at`,
		leaseStr, nowStr, nowStr, nowStr, maxReclaim,
	).Scan(
		&item.ID, &item.TenantID, &item.Channel, &item.Recipient, &item.Subject,
		&payload, &item.Status, &item.Attempts, &item.LastError,
		&item.CreatedAt, &item.SentAt, &item.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return OutboxItem{}, "", false, nil
	}
	if err != nil {
		return OutboxItem{}, "", false, err
	}
	item.Payload = json.RawMessage(payload)
	return item, leaseStr, true, nil
}

func ensureOutboxLockedUntil(db *sql.DB) error {
	rows, err := db.Query(`SELECT name FROM pragma_table_info('klar_outbox')`)
	if err != nil {
		return err
	}
	hasCol := false
	for rows.Next() {
		var name string
		if err := rows.Scan(&name); err != nil {
			rows.Close()
			return err
		}
		if strings.EqualFold(name, "locked_until") {
			hasCol = true
		}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return err
	}
	rows.Close()
	if !hasCol {
		if _, err := db.Exec(`ALTER TABLE klar_outbox ADD COLUMN locked_until TEXT`); err != nil && !strings.Contains(err.Error(), "duplicate column name") {
			return err
		}
	}
	return nil
}

func (o *Outbox[U]) listOutbox(c *Ctx[U]) (any, error) {
	channels, err1 := c.Values("channel", "email", "webhook")
	statuses, err2 := c.Values("status", "pending", "sending", "sent", "failed")
	if err := errors.Join(err1, err2); err != nil {
		return nil, err
	}
	l := List{
		Columns: `id, tenant_id, channel, recipient, subject, payload, status, attempts, last_error, created_at, COALESCE(sent_at, ''), updated_at`,
		From:    "klar_outbox",
		Sorts: map[string]string{
			"id":        "id",
			"createdAt": "created_at",
			"updatedAt": "updated_at",
			"status":    "status",
			"channel":   "channel",
		},
		Sort: "id",
		Desc: true,
		Key:  "id",
	}
	if o.app.cfg.Tenant != nil {
		l.Tenant = "tenant_id"
	} else {
		l.Where("tenant_id = ?", c.Tenant())
	}
	In(&l, "channel", channels)
	In(&l, "status", statuses)
	return c.Page(&l, scanOutboxItem)
}

func (o *Outbox[U]) retryOutbox(c *Ctx[U]) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	query := `SELECT id, tenant_id, channel, recipient, subject, payload, status, attempts, last_error, created_at, COALESCE(sent_at, ''), updated_at FROM klar_outbox WHERE id = ?`
	args := []any{id}
	if o.app.cfg.Tenant == nil || c.Tenant() != 0 {
		query += ` AND tenant_id = ?`
		args = append(args, c.Tenant())
	}
	var item OutboxItem
	var payload string
	err = c.DB.QueryRow(query, args...).Scan(
		&item.ID, &item.TenantID, &item.Channel, &item.Recipient, &item.Subject,
		&payload, &item.Status, &item.Attempts, &item.LastError,
		&item.CreatedAt, &item.SentAt, &item.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	item.Payload = json.RawMessage(payload)

	if item.Status != "failed" {
		return nil, c.Fail(409, "outboxNotRetryable",
			"Only failed outbox items can be retried.",
			"Bare feilede utbokselementer kan sendes på nytt.")
	}
	nowStr := stamp(c.Now())
	if _, err := c.DB.Exec(`
		UPDATE klar_outbox
		SET status = 'pending', locked_until = NULL, last_error = '', updated_at = ?
		WHERE id = ? AND status = 'failed'`,
		nowStr, item.ID,
	); err != nil {
		return nil, err
	}
	item.Status = "pending"
	item.LastError = ""
	item.UpdatedAt = nowStr
	if err := c.Audit("outbox.retry", "outbox", item.ID, "Outbox item re-queued", map[string]any{
		"channel":   item.Channel,
		"recipient": item.Recipient,
	}); err != nil {
		return nil, err
	}
	return item, nil
}

func scanOutboxItem(rows *sql.Rows) (any, error) {
	var item OutboxItem
	var payload string
	if err := rows.Scan(
		&item.ID, &item.TenantID, &item.Channel, &item.Recipient, &item.Subject,
		&payload, &item.Status, &item.Attempts, &item.LastError,
		&item.CreatedAt, &item.SentAt, &item.UpdatedAt,
	); err != nil {
		return nil, err
	}
	item.Payload = json.RawMessage(payload)
	return item, nil
}
