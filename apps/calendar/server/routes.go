package main

import (
	"net/url"
	"sync"
)

// baseRoutes is the table of the new routes: the only way to register one, so a test can
// walk it (COMMON 1.7). Legacy routes stay in http.go and keep their own checks.
var baseRoutes = []route{
	{kindRead, "GET", "/api/health", permNone, healthRoute},
	{kindRead, "GET", "/api/zones", permNone, zonesRoute},
	{kindRead, "GET", "/api/zones/{name...}", permNone, zoneRoute},
	{kindRead, "GET", "/api/occurrences", "calendar.read", occurrencesRoute},
	{kindRead, "GET", "/api/occurrences/days", "calendar.read", occurrenceDaysRoute},
	{kindRead, "GET", "/api/sites", "room.read", sitesRoute},
}

func init() {
	for _, r := range baseRoutes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
}

// extra routes exist for tests only: a write route to prove permissions and replay, a
// list route to prove the list contract.
var extraMu sync.RWMutex

func (a *application) routes() []route {
	extraMu.RLock()
	defer extraMu.RUnlock()
	return append(append([]route{}, baseRoutes...), a.extra...)
}

func (a *application) addRoutes(routes ...route) error {
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			return err
		}
	}
	extraMu.Lock()
	a.extra = append(a.extra, routes...)
	extraMu.Unlock()
	return nil
}

func unescapeAll(parts []string) ([]string, error) {
	out := make([]string, len(parts))
	for i, p := range parts {
		v, err := url.PathUnescape(p)
		if err != nil {
			return nil, err
		}
		out[i] = v
	}
	return out, nil
}
