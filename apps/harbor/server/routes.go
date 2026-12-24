package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Ctx is what a Harbor handler receives besides klar-go's own: the request, the signed-in actor
// (zero on a public route), the path parameters and db, the change's transaction on a write.
type Ctx struct {
	r      *http.Request
	s      *Server
	a      Actor
	params map[string]string
	db     DB
	kc     *klar.Ctx[*Member]
}

// handler is a Harbor handler: it returns the answer (JSON, or a klar.File) or the error.
type handler func(*Ctx) (any, error)

// registerRoutes adds every API route of Harbor to klar-go, under /api/v1/ and under the scoped
// prefix /api/v1/scope/{org}/{actor}/ (memberTenant checks the scope). ServeMux picks the most
// specific pattern, so P/{kind}/{id} holds both export.csv and a record id.
func (s *Store) registerRoutes() {
	app := s.app
	app.Query("POST /api/v1/session", klar.Public, s.signIn)
	app.Route("GET /api/v1/session", klar.SignedIn, func(c *klar.Ctx[*Member]) (any, error) { return s.sessionFor(c.R, c.User.Actor) })
	app.Query("POST /api/v1/demo-session", klar.SignedIn, s.demoSwitch)
	app.Route("DELETE /api/v1/session", klar.SignedIn, signOut)
	app.Route("GET /api/v1/contract", klar.Public, func(*klar.Ctx[*Member]) (any, error) { return contract(), nil })
	app.Route("GET /api/v1/demo-users", klar.Public, s.h((*Ctx).demoUsers))
	for _, p := range []string{"/api/v1/", "/api/v1/scope/{org}/{actor}/"} {
		app.Route("POST "+p+"{kind}", klar.SignedIn, s.command)
		app.Route("POST "+p+"{kind}/{id}/commands", klar.SignedIn, s.command)
		app.Route("GET "+p+"preferences", klar.SignedIn, s.h((*Ctx).getPreferences))
		app.Route("PUT "+p+"preferences", klar.SignedIn, s.h((*Ctx).putPreferences))
		app.Route("GET "+p+"commands/{id}", klar.SignedIn, s.h((*Ctx).commandOutcome))
		app.Route("GET "+p+"workspace", klar.SignedIn, s.h(func(c *Ctx) (any, error) { return c.s.workspace(c.r, c.a) }))
		app.Route("GET "+p+"drafts", klar.SignedIn, s.h((*Ctx).draft))
		app.Route("POST "+p+"drafts", klar.SignedIn, s.h((*Ctx).draft))
		app.Route("GET "+p+"audit-events", "audit.read", s.h(func(c *Ctx) (any, error) { return c.s.auditList(c.r, c.a) }))
		app.Route("GET "+p+"exports", "export.csv", s.h(func(c *Ctx) (any, error) { return c.s.export(c.r, c.a) }))
		app.Route("GET "+p+"files/{id}", klar.SignedIn, s.h(func(c *Ctx) (any, error) { return c.s.downloadFile(c.r, c.a, c.params["id"]) }))
		// The staged upload: 25 MiB of file plus the form's other fields.
		app.Upload("POST "+p+"files/{id}/stage", klar.SignedIn, (25<<20)+(1<<20), s.stageFile)
		app.Route("GET "+p+"stock-levels", "stock.read", s.h(func(c *Ctx) (any, error) { return c.s.levels(c.kc, c.a) }))
		app.Route("GET "+p+"batches", "stock.read", s.h(func(c *Ctx) (any, error) { return c.s.batches(c.kc, c.a) }))
		app.Route("GET "+p+"movements", "stock.read", s.h(func(c *Ctx) (any, error) { return c.s.movements(c.kc, c.a) }))
		app.Route("GET "+p+"audit", "audit.read", s.h(func(c *Ctx) (any, error) { return c.s.auditPage(c.kc, c.a) }))
		app.Route("GET "+p+"audit-filters", "audit.read", s.h((*Ctx).auditFilters))
		app.Route("GET "+p+"audit-entries/{id}", "audit.read", s.h((*Ctx).auditEntry))
		app.Route("GET "+p+"permissions", "admin.people", s.h((*Ctx).permissionMatrix))
		app.Route("GET "+p+"people/options", "admin.people", s.h((*Ctx).peopleOptions))
		app.Route("GET "+p+"availability", "sales.read", s.h(func(c *Ctx) (any, error) { return availabilityRoute(c.s.store.db, c.r.URL.Query(), c.a.Org) }))
		app.Route("GET "+p+"replenishment", "supply.read", s.h((*Ctx).replenishmentList))
		app.Route("POST "+p+"replenishment/commands", klar.SignedIn, s.replenishmentCommand)
		app.Route("GET "+p+"categories", "sales.read", s.h((*Ctx).categories))
		app.Route("GET "+p+"price-lists/{id}/prices", "margin.read", s.h(pricesOf("price-lists")))
		app.Route("GET "+p+"price-changes/{id}/prices", "margin.read", s.h(pricesOf("price-changes")))
		app.Route("GET "+p+"products/{id}/transfer-options", "stock.read", s.h((*Ctx).transferOptions))
		app.Route("GET "+p+"products/{id}/offers", "supply.read", s.h((*Ctx).productOffers))
		app.Route("GET "+p+"orders/{id}/recovery", "sales.read", s.h((*Ctx).recovery))
		app.Route("GET "+p+"orders/{id}/returnable", "quality.read", s.h((*Ctx).returnable))
		app.Route("GET "+p+"schedule", "delivery.read", s.h((*Ctx).schedule))
		app.Route("GET "+p+"schedule/backlog", "delivery.read", s.h((*Ctx).backlog))
		app.Route("GET "+p+"receiving", "stock.read", s.h((*Ctx).receivingList))
		app.Route("GET "+p+"shipments/board", "delivery.read", s.h((*Ctx).deliveryBoard))
		app.Route("GET "+p+"shipments/pick", "delivery.read", s.h((*Ctx).pickList))
		app.Route("GET "+p+"deliveries/{number}", "delivery.read", s.h((*Ctx).deliveryNote))
		app.Route("POST "+p+"deliveries/{number}/commands", klar.SignedIn, s.deliveryCommand)
		app.Route("POST "+p+"orders/bulk/release", klar.SignedIn, s.bulk("orders", "release"))
		app.Route("POST "+p+"orders/bulk/invoice", klar.SignedIn, s.bulk("orders", "invoice"))
		app.Route("POST "+p+"quotations/bulk/approve", klar.SignedIn, s.bulk("quotations", "approve"))
		app.Route("POST "+p+"purchases/bulk/approve", klar.SignedIn, s.bulk("purchases", "approve"))
		app.Route("POST "+p+"purchases/bulk/place", klar.SignedIn, s.bulk("purchases", "place"))
		app.Route("GET "+p+"work", klar.SignedIn, s.h((*Ctx).work))
		app.Route("GET "+p+"work-outcome/{id}", klar.SignedIn, s.h((*Ctx).workOutcome))
		// Finance and the administrator read the limits, only the administrator writes them (the handler checks who reads).
		app.Route("GET "+p+"settings/matching", klar.SignedIn, s.h((*Ctx).matchingSettings))
		app.Route("PUT "+p+"settings/matching", "admin.policies", s.h((*Ctx).putMatchingSettings))
		app.Route("GET "+p+"policies/rules", "audit.read", s.h((*Ctx).policyRules))
		app.Route("GET "+p+"policies/count", "admin.policies", s.h((*Ctx).policyCount))
		app.Route("GET "+p+"dashboard", klar.SignedIn, s.h((*Ctx).dashboard))
		app.Route("GET "+p+"dashboard/{tile}", klar.SignedIn, s.h((*Ctx).dashboardTile))
		app.Route("GET "+p+"dashboard-charts/{chart}", klar.SignedIn, s.h((*Ctx).dashboardChart))
		app.Route("GET "+p+"reports/{report}", "reports.read", s.h((*Ctx).report))
		app.Route("GET "+p+"search", klar.SignedIn, s.h((*Ctx).search))
		app.Route("GET "+p+"views/{list}", klar.SignedIn, s.h((*Ctx).getViews))
		app.Route("PUT "+p+"views/{list}", klar.SignedIn, s.h((*Ctx).putViews))
		app.Route("GET "+p+"changes", klar.SignedIn, s.h((*Ctx).changesSince))
		app.Route("GET "+p+"my-notifications", klar.SignedIn, s.h((*Ctx).myNotifications))
		app.Route("POST "+p+"my-notifications/read", klar.SignedIn, s.readNotifications)
		app.Route("GET "+p+"scan", "stock.read", s.h((*Ctx).scanRoute))
		app.Route("GET "+p+"portal", klar.SignedIn, s.h(func(c *Ctx) (any, error) { return c.s.portalHome(c.a) }))
		app.Route("GET "+p+"portal-offer/{id}", klar.SignedIn, s.h(func(c *Ctx) (any, error) { return c.s.portalOffer(c.r, c.a, c.kc.R.PathValue("id")) }))
		app.Route("GET "+p+"portal-request/{id}", klar.SignedIn, s.h(func(c *Ctx) (any, error) { return c.s.portalRequest(c.r, c.a, c.kc.R.PathValue("id")) }))
		app.Route("GET "+p+"portal-purchase/{id}", klar.SignedIn, s.h(func(c *Ctx) (any, error) { return c.s.portalPurchase(c.r, c.a, c.kc.R.PathValue("id")) }))
		app.Route("GET "+p+"portal-order/{id}", klar.SignedIn, s.h(func(c *Ctx) (any, error) { return c.s.portalOrder(c.a, c.kc.R.PathValue("id")) }))
		app.Route("GET "+p+"lookup/{kind}", klar.SignedIn, s.h(readable((*Ctx).lookup)))
		app.Route("GET "+p+"{kind}", klar.SignedIn, s.h(readable((*Ctx).list)))
		// Revisions and comments only under the scoped prefix: /api/v1/{kind}/{id}/revisions/{n} would collide with
		// /api/v1/scope/{org}/{actor}/preferences.
		if p != "/api/v1/" {
			app.Route("GET "+p+"{kind}/{id}/comments", klar.SignedIn, s.h(readable((*Ctx).comments)))
			app.Route("POST "+p+"{kind}/{id}/comments", "comments.write", s.postComment)
			app.Route("GET "+p+"{kind}/{id}/revisions", klar.SignedIn, s.h(readable(func(c *Ctx) (any, error) {
				return c.s.revisions(c.a, c.params["kind"], c.params["id"], "")
			})))
			app.Route("GET "+p+"{kind}/{id}/revisions/{n}", klar.SignedIn, s.h(readable(func(c *Ctx) (any, error) {
				return c.s.revisions(c.a, c.params["kind"], c.params["id"], c.kc.R.PathValue("n"))
			})))
		}
		app.Route("GET "+p+"{kind}/{id}", klar.SignedIn, s.h(func(c *Ctx) (any, error) {
			if c.params["id"] == "export.csv" {
				delete(c.params, "id")
				if !can(c.a, "export.csv") {
					return nil, fail(403, "forbidden", say("Your role does not hold the permission export.csv.", "Rollen din har ikke rettigheten export.csv."))
				}
				return c.exportList()
			}
			return readable((*Ctx).detail)(c)
		}))
	}
}

// readable checks the read permission of the path's kind (permissions.go) before the handler.
// An external person is not told that a record outside their areas exists.
func readable(h handler) handler {
	return func(c *Ctx) (any, error) {
		if permission := readPermission(c.params["kind"]); permission != "" && !can(c.a, permission) {
			if c.params["id"] != "" && (c.a.Role == "customer" || c.a.Role == "supplier") {
				return nil, fail(404, "notFound", say("This record is unavailable in your workspace.", "Denne posten er ikke tilgjengelig i arbeidsområdet ditt."))
			}
			return nil, fail(403, "forbidden", say("Your role does not hold the permission ", "Rollen din har ikke rettigheten ")+permission+".")
		}
		return h(c)
	}
}

// h makes a Harbor handler a klar-go handler.
func (s *Store) h(h handler) klar.Handler[*Member] {
	return func(kc *klar.Ctx[*Member]) (any, error) {
		params := map[string]string{}
		for _, name := range []string{"kind", "id"} {
			if v := kc.R.PathValue(name); v != "" {
				params[name] = v
			}
		}
		var a Actor
		if kc.User != nil {
			a = kc.User.Actor
		}
		return h(&Ctx{r: kc.R, s: s.server, a: a, params: params, db: kc.DB, kc: kc})
	}
}

// decode reads the JSON body of a change through klar-go.
func (c *Ctx) decode(v any) error { return c.kc.Decode(v) }

// signOut answers DELETE /api/v1/session: it ends the request's own session (klar-go).
func signOut(c *klar.Ctx[*Member]) (any, error) {
	return Object{"signedOut": true}, c.SignOut()
}

// commandOutcome answers GET P/commands/{id}: the answer klar-go stored for the command's
// Idempotency-Key (its id), or 404 notCommitted.
func (c *Ctx) commandOutcome() (any, error) {
	var result string
	e := c.s.store.db.QueryRow(`SELECT body FROM klar_idempotency WHERE user_id=? AND key=? AND method='POST' AND status=200`, c.a.UID, c.params["id"]).Scan(&result)
	if errors.Is(e, sql.ErrNoRows) {
		return nil, fail(404, "notCommitted", say("No committed outcome exists for this command. Retry the exact same command to reconcile an in-flight request safely.", "Ingen fullført handling finnes for denne kommandoen. Prøv akkurat samme kommando igjen for å avklare den trygt."))
	}
	if e != nil {
		return nil, e
	}
	var outcome Outcome
	if e = json.Unmarshal([]byte(result), &outcome); e != nil {
		return nil, e
	}
	if _, e = authorized(c.s.store.db, c.a, outcome.Record); e != nil {
		return nil, e
	}
	return json.RawMessage(result), nil
}

func (c *Ctx) knownKind() error {
	if contains(resourceKinds, c.params["kind"]) {
		return nil
	}
	return fail(404, "notFound", say("Unknown resource family.", "Ukjent type post."))
}

func (c *Ctx) list() (any, error) {
	if e := c.knownKind(); e != nil {
		return nil, e
	}
	return c.s.typedList(c.kc, c.a, c.params["kind"])
}

func (c *Ctx) lookup() (any, error) {
	if e := c.knownKind(); e != nil {
		return nil, e
	}
	return c.s.lookup(c.r, c.a, c.params["kind"])
}

func (c *Ctx) detail() (any, error) {
	if e := c.knownKind(); e != nil {
		return nil, e
	}
	return c.s.detail(c.r, c.a, c.params["kind"], c.params["id"])
}

func segments(path string) []string {
	return strings.Split(strings.Trim(path, "/"), "/")
}
