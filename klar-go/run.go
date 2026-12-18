package klar

import (
	"context"
	"fmt"
	"net/http"
	"net/url"
)

// systemUser is the user_id of a Run in klar_idempotency: no row of a users table has it.
// Its audit rows have user_id NULL.
const systemUser = -1

// Job is the system acting on its own, outside any request: a demo ticker's step, a
// scheduled job, an import. [App.Run] runs a handler as one.
type Job struct {
	// Actor is the user_name of the job's audit rows ("system" when empty); their user_id
	// is NULL.
	Actor string
	// Tenant is the tenant the job acts in (Ctx.Tenant, klar_audit.tenant_id). With 0 the
	// job is outside every tenant: a List with a Tenant column keeps every tenant's rows.
	Tenant int64
	// Key, of at most 120 characters, makes the job run once: a second Run with the same
	// Actor, Tenant and Key runs nothing and answers nil (it is already done). The key is
	// written on each of the job's audit rows. A key holds for about a day (24 to 25 hours,
	// then it is forgotten); a job that must run once ever checks a table of its own. ""
	// runs every time.
	Key string
}

// Run runs h as a change made by the system, as a route runs a change: one transaction
// holding h's writes, its audit rows and, with a Key, the note that the job is done. An
// error (or a panic, returned as an error) rolls it all back, then the Ctx.OnRefusal
// functions run; Run returns the error as h returned it (a Problem stays a Problem). h's
// answer is dropped. Nothing goes to a response; only an OnRefusal function that fails is
// logged (as "POST /system"), as on a route. Call it from any goroutine.
//
// The Ctx is the one a handler gets, so a function written for a route can run as a job
// when it reads no request: c.DB is the transaction, c.Now the application's clock,
// c.Audit names Job.Actor, c.Tenant is Job.Tenant, c.Require always answers nil and
// Config.Tenant is not asked. c.User is the zero value (nil for a pointer): never read it
// or call c.User.Can. c.R is a stand-in POST /system with no body, path values or query;
// c.Say is English; SignIn and SignOut are errors. A run that changed rows and wrote no
// audit row gets one, "system.write"; a run that changed nothing (a ticker's step that
// found nothing to do) leaves no row.
//
// The transaction holds SQLite's write lock for all of h: routes that change meanwhile
// wait (up to the busy timeout, then fail). Keep a step short, and split a long import into
// many Runs.
//
//	go func() { // a demo ticker
//		for range time.Tick(5 * time.Second) {
//			err := app.Run(klar.Job{Actor: "System"}, func(c *klar.Ctx[*User]) (any, error) {
//				... // c.DB.Exec the step's writes
//				return nil, c.Audit("order.ship", "order", id, "Order shipped", nil)
//			})
//			if err != nil {
//				log.Print(err)
//			}
//		}
//	}()
func (a *App[U]) Run(job Job, h Handler[U]) error {
	return a.RunContext(context.Background(), job, h)
}

// RunContext is like [App.Run] but attaches ctx to the synthetic request so handlers and
// durable jobs observe shutdown cancellation via c.R.Context().
func (a *App[U]) RunContext(ctx context.Context, job Job, h Handler[U]) error {
	if ctx == nil {
		ctx = context.Background()
	}
	if len(job.Key) > 120 {
		return fmt.Errorf("klar: Job.Key is %d characters; at most 120", len(job.Key))
	}
	if job.Tenant < 0 {
		return fmt.Errorf("klar: Job.Tenant is %d; a tenant is positive, or 0 for none", job.Tenant)
	}
	actor := job.Actor
	if actor == "" {
		actor = "system"
	}
	r := &http.Request{Method: http.MethodPost, URL: &url.URL{Path: "/system"}, Header: http.Header{}, Host: "system"}
	r = r.WithContext(ctx)
	c := &Ctx[U]{W: nowhere{}, R: r, DB: a.db, Status: http.StatusOK, app: a, lang: "en",
		userID: systemUser, system: actor, key: job.Key, tenant: job.Tenant, tenanted: true}
	_, err := a.change(c, func(c *Ctx[U]) (out any, err error) {
		defer func() {
			if p := recover(); p != nil {
				out, err = nil, fmt.Errorf("klar: Run as %s: panic: %v", actor, p)
			}
		}()
		var before int64
		if err = c.DB.QueryRow(`SELECT total_changes()`).Scan(&before); err != nil {
			return nil, err
		}
		if _, err = h(c); err != nil || c.audited { // the answer is dropped, never stored
			return nil, err
		}
		var after int64
		if err = c.DB.QueryRow(`SELECT total_changes()`).Scan(&after); err != nil {
			return nil, err
		}
		if after == before {
			c.audited = true // nothing changed: nothing to record
			return nil, nil
		}
		return nil, c.Audit("system.write", "system", 0, "Changed by "+actor, nil)
	})
	if err != nil {
		c.keepRefusal()
	}
	return err
}

// nowhere is the response of a Run: everything written to it is dropped.
type nowhere struct{}

func (nowhere) Header() http.Header         { return http.Header{} }
func (nowhere) Write(b []byte) (int, error) { return len(b), nil }
func (nowhere) WriteHeader(int)             {}
