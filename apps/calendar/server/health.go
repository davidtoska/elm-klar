package main

import (
	"encoding/json"
	"net/http"
	"strings"
	"time"
)

// schemaVersion is the number of the last migration. The legacy CREATE TABLE IF NOT
// EXISTS functions count as version 1; slice N4a introduces the migration list and
// replaces this constant with its length.
const schemaVersion = 1

// clock returns the server's notion of now: the real time unless --clock set another start.
func (a *application) clock() time.Time {
	if a.now != nil {
		return a.now()
	}
	return time.Now()
}

// serveNew answers the routes added after the legacy API (health and zones). It returns
// false for everything else, so every legacy route is served exactly as before.
func (a *application) serveNew(w http.ResponseWriter, r *http.Request, path string) bool {
	if r.Method != http.MethodGet {
		return false
	}
	switch {
	case path == "/api/health":
		a.health(w)
	case path == "/api/zones":
		writeJSON(w, http.StatusOK, object{"items": zoneList(a.clock())})
	case strings.HasPrefix(path, "/api/zones/"):
		name := strings.TrimPrefix(path, "/api/zones/")
		eras, ok := zoneEras(name)
		if !ok {
			sendError(w, apiError(404, "notFound", "Unknown time zone."))
			return true
		}
		writeJSON(w, http.StatusOK, eras)
	default:
		return false
	}
	return true
}

func (a *application) health(w http.ResponseWriter) {
	var one int
	if err := a.store.db.QueryRow("SELECT 1").Scan(&one); err != nil || one != 1 {
		sendError(w, apiError(503, "backendError", "The database does not answer."))
		return
	}
	writeJSON(w, http.StatusOK, object{"status": "ok", "app": "northstar", "schema": schemaVersion})
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(value)
}
