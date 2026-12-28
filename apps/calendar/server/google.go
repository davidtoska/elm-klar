package main

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

type googleCredentials struct {
	Access  string `json:"access"`
	Refresh string `json:"refresh"`
	Expires int64  `json:"expires"`
}
type googleStream struct {
	Email, Remote, Local, Summary, Cursor, Mode, Credentials, Fault string
	Revision, Failures                                              int
	Next                                                            int64
}
type googleFailure struct {
	Code  int
	Retry int64
}

func (e *googleFailure) Error() string {
	return fmt.Sprintf("Google returned HTTP %d. Retry or reconnect if authorization expired.", e.Code)
}
func (a *application) googleConfigured() bool {
	return !a.demo && a.googleClientID != "" && a.googleSecret != "" && a.googleRedirect != "" && a.googleKey != ""
}
func (a *application) credentialCipher() (cipher.AEAD, error) {
	key, err := base64.StdEncoding.DecodeString(a.googleKey)
	if err != nil || len(key) != 32 {
		return nil, errors.New("GOOGLE_TOKEN_KEY must be a base64 encoded 32-byte key")
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}
func (a *application) seal(email string, c googleCredentials) (string, error) {
	g, err := a.credentialCipher()
	if err != nil {
		return "", err
	}
	nonce := make([]byte, g.NonceSize())
	if _, err = rand.Read(nonce); err != nil {
		return "", err
	}
	raw, _ := json.Marshal(c)
	return base64.StdEncoding.EncodeToString(g.Seal(nonce, nonce, raw, []byte(email))), nil
}
func (a *application) unseal(email, raw string) (googleCredentials, error) {
	var c googleCredentials
	g, err := a.credentialCipher()
	if err != nil {
		return c, err
	}
	data, err := base64.StdEncoding.DecodeString(raw)
	if err != nil || len(data) < g.NonceSize() {
		return c, errors.New("Cannot decrypt Google credentials")
	}
	plain, err := g.Open(nil, data[:g.NonceSize()], data[g.NonceSize():], []byte(email))
	if err != nil {
		return c, errors.New("Cannot decrypt Google credentials")
	}
	err = json.Unmarshal(plain, &c)
	return c, err
}
func (a *application) googleEmail(r *http.Request) (string, string, error) {
	c, err := r.Cookie(sessionCookie)
	if err != nil {
		return "", "", apiError(401, "authError", "Sign in first.")
	}
	email, err := sessionUser(a.store.db, c.Value, a.sessionSince())
	if err != nil || email == "" {
		return "", "", apiError(401, "authError", "Sign in first.")
	}
	return email, sessionKey(c.Value), nil
}
func jsonReply(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	json.NewEncoder(w).Encode(v)
}
func (a *application) serveGoogle(w http.ResponseWriter, q *request) {
	email, session, err := a.googleEmail(q.r)
	if err != nil && len(q.parts) == 4 && q.parts[3] == "callback" && q.r.Method == "GET" && q.r.URL.Query().Get("again") == "" {
		comeBack(w, q.r)
		return
	}
	if err != nil {
		sendError(w, q.r, err)
		return
	}
	p, m := q.parts, q.r.Method
	if err = requireLegacy(a.store.db, email, m, p); err != nil {
		sendError(w, q.r, err)
		return
	}
	action := ""
	if len(p) == 4 {
		action = p[3]
	}
	if action == "authorize" && m == "GET" {
		if !a.googleConfigured() {
			sendError(w, q.r, apiError(503, "configuration", "Configure the Google OAuth client, redirect URI and encryption key first."))
			return
		}
		if _, err = a.credentialCipher(); err != nil {
			sendError(w, q.r, err)
			return
		}
		state := newID() + newID()
		if _, err = a.store.db.Exec("DELETE FROM google_oauth WHERE expires<=?", unixNow()); err != nil {
			sendError(w, q.r, err)
			return
		}
		_, err = a.store.db.Exec("INSERT INTO google_oauth VALUES(?,?,?,?)", state, email, session, unixNow()+600)
		if err != nil {
			sendError(w, q.r, err)
			return
		}
		v := url.Values{"client_id": {a.googleClientID}, "redirect_uri": {a.googleRedirect}, "response_type": {"code"}, "scope": {"https://www.googleapis.com/auth/calendar.readonly"}, "access_type": {"offline"}, "prompt": {"consent"}, "state": {state}}
		http.Redirect(w, q.r, "https://accounts.google.com/o/oauth2/v2/auth?"+v.Encode(), http.StatusFound)
		return
	}
	if action == "callback" && m == "GET" {
		if !a.googleConfigured() {
			sendError(w, q.r, apiError(503, "configuration", "Real Google access requires a configured private server."))
			return
		}
		state := q.r.URL.Query().Get("state")
		res, e := a.store.db.Exec("DELETE FROM google_oauth WHERE state=? AND email=? AND session=? AND expires>?", state, email, session, unixNow())
		if e != nil {
			sendError(w, q.r, e)
			return
		}
		n, _ := res.RowsAffected()
		if n != 1 {
			sendError(w, q.r, apiError(400, "invalid", "Expired or invalid OAuth state. Start the connection again."))
			return
		}
		if q.r.URL.Query().Get("error") != "" {
			http.Redirect(w, q.r, a.prefix+"/#/import", http.StatusFound)
			return
		}
		ctx, cancel := context.WithTimeout(q.r.Context(), 30*time.Second)
		defer cancel()
		c, e := a.exchangeGoogle(ctx, url.Values{"code": {q.r.URL.Query().Get("code")}, "grant_type": {"authorization_code"}})
		if e != nil {
			sendError(w, q.r, e)
			return
		}
		if c.Refresh == "" {
			sendError(w, q.r, apiError(400, "invalid", "Google did not return offline access. Reconnect with consent."))
			return
		}
		sealed, e := a.seal(email, c)
		if e == nil {
			e = a.saveGoogleGrant(email, sealed)
		}
		if e != nil {
			sendError(w, q.r, e)
			return
		}
		http.Redirect(w, q.r, a.prefix+"/#/import", http.StatusFound)
		return
	}
	ctx, cancel := context.WithTimeout(q.r.Context(), 40*time.Second)
	defer cancel()
	result, err := a.googleAction(ctx, email, action, m, q.body)
	if err != nil {
		sendError(w, q.r, err)
		return
	}
	jsonReply(w, result)
}

func (a *application) saveGoogleGrant(email, sealed string) error {
	tx, err := a.store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.Exec("INSERT INTO google_accounts(email,mode,credentials) VALUES(?,'google',?) ON CONFLICT(email) DO UPDATE SET mode='google',credentials=excluded.credentials", email, sealed); err != nil {
		return err
	}
	// Invalidate old jobs and retry promptly after explicit renewed consent.
	if _, err = tx.Exec("UPDATE google_streams SET lease=0,next_sync=0,failures=0,error='' WHERE email=?", email); err != nil {
		return err
	}
	return tx.Commit()
}
func (a *application) googleAction(ctx context.Context, email, action, method string, b object) (any, error) {
	if action == "" && method == "GET" {
		mode := ""
		a.store.db.QueryRow("SELECT mode FROM google_accounts WHERE email=?", email).Scan(&mode)
		rows, err := a.store.db.Query("SELECT remote_id,local_id,summary,last_sync,next_sync,failures,error FROM google_streams WHERE email=? ORDER BY summary", email)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		streams := []object{}
		for rows.Next() {
			var remote, local, name, msg string
			var last, next int64
			var failures int
			if err = rows.Scan(&remote, &local, &name, &last, &next, &failures, &msg); err != nil {
				return nil, err
			}
			streams = append(streams, object{"id": remote, "localId": local, "name": name, "lastSync": last, "nextSync": next, "failures": failures, "error": legacyText(langIn(ctx), msg)})
		}
		return object{"mode": mode, "configured": a.googleConfigured(), "demo": a.demo, "streams": streams}, rows.Err()
	}
	if action == "dummy" && method == "POST" {
		if !a.demo {
			return nil, apiError(403, "forbidden", "The simulator is only available in demo mode.")
		}
		if _, err := a.store.db.Exec("INSERT INTO google_accounts(email,mode,credentials) VALUES(?,'dummy','') ON CONFLICT(email) DO NOTHING", email); err != nil {
			return nil, err
		}
		// The Undo of a disconnection: the calendars that were chosen come back with the account.
		again := stringsOf(b["calendars"])
		for _, id := range again {
			if _, err := a.googleAction(ctx, email, "select", method, object{"id": id}); err != nil {
				return nil, err
			}
		}
		if len(again) > 0 {
			return a.googleAction(ctx, email, "sync", method, object{})
		}
		return object{"ok": true}, nil
	}
	if action == "disconnect" && method == "POST" {
		tx, err := a.store.db.Begin()
		if err != nil {
			return nil, err
		}
		defer tx.Rollback()
		locals := []string{}
		rows, err := tx.Query("SELECT local_id FROM google_streams WHERE email=?", email)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var local string
			if err = rows.Scan(&local); err != nil {
				rows.Close()
				return nil, err
			}
			locals = append(locals, local)
		}
		rows.Close()
		for _, local := range locals {
			if err = deleteCalendarEvents(tx, local); err != nil {
				return nil, err
			}
		}
		for _, query := range []string{"DELETE FROM calendars WHERE id IN (SELECT local_id FROM google_streams WHERE email=?)", "DELETE FROM preferences WHERE calendar_id IN (SELECT local_id FROM google_streams WHERE email=?)", "DELETE FROM google_streams WHERE email=?", "DELETE FROM google_accounts WHERE email=?", "DELETE FROM google_oauth WHERE email=?"} {
			if _, err = tx.Exec(query, email); err != nil {
				return nil, err
			}
		}
		return object{"ok": true}, tx.Commit()
	}
	g := googleStream{Email: email}
	err := a.store.db.QueryRow("SELECT mode,credentials,revision,fault FROM google_accounts WHERE email=?", email).Scan(&g.Mode, &g.Credentials, &g.Revision, &g.Fault)
	if err != nil {
		return nil, apiError(409, "notConnected", "Connect an account first.")
	}
	if action == "calendars" && method == "GET" {
		v, err := a.googleGet(ctx, &g, "/users/me/calendarList", url.Values{"maxResults": {"250"}})
		if err != nil {
			return nil, err
		}
		items := objects(v["items"])
		page := str(v["nextPageToken"])
		for page != "" {
			v, err = a.googleGet(ctx, &g, "/users/me/calendarList", url.Values{"maxResults": {"250"}, "pageToken": {page}})
			if err != nil {
				return nil, err
			}
			items = append(items, objects(v["items"])...)
			if len(items) > 10000 {
				return nil, apiError(413, "tooLarge", "More than 10,000 calendars; narrow the account scope.")
			}
			page = str(v["nextPageToken"])
		}
		return object{"items": items}, nil
	}
	if action == "select" && method == "POST" {
		remote := str(b["id"])
		if remote == "" || len(remote) > 1000 {
			return nil, apiError(400, "invalid", "Choose a calendar.")
		}
		// Verify access and take its title from Google, never from the submitted label.
		metadata, err := a.googleGet(ctx, &g, "/calendars/"+url.PathEscape(remote), nil)
		if err != nil {
			return nil, err
		}
		tx, err := a.store.db.Begin()
		if err != nil {
			return nil, err
		}
		defer tx.Rollback()
		// The calendar itself does not count: chosen again after a lost answer, it is there already.
		var count int
		if err = tx.QueryRow("SELECT count(*) FROM google_streams WHERE email=? AND remote_id<>?", email, remote).Scan(&count); err != nil {
			return nil, err
		}
		if count >= 25 {
			return nil, apiError(400, "limit", "This account already has 25 synchronized calendars.")
		}
		local := "google-" + newID()
		name := first(str(metadata["summary"]), remote)
		c := calendar{External: true, ID: local, Etag: etag(), Summary: "Google · " + name, TimeZone: first(str(metadata["timeZone"]), "UTC"), ACL: []object{{"id": "user:" + email, "role": "reader", "scope": object{"type": "user", "value": email}}}}
		res, err := tx.Exec("INSERT INTO google_streams(email,remote_id,local_id,summary) VALUES(?,?,?,?) ON CONFLICT(email,remote_id) DO NOTHING", email, remote, local, name)
		if err != nil {
			return nil, err
		}
		n, _ := res.RowsAffected()
		if n == 1 {
			err = putCalendarRow(tx, &c, "external")
		}
		if err != nil {
			return nil, err
		}
		return object{"ok": true}, tx.Commit()
	}
	if action == "simulate" && method == "POST" {
		if g.Mode != "dummy" || !a.demo {
			return nil, apiError(403, "forbidden", "Only the demo provider can be changed.")
		}
		change := str(b["change"])
		switch change {
		case "change", "delete":
			_, err = a.store.db.Exec("UPDATE google_accounts SET revision=revision+1,fault=? WHERE email=?", change, email)
		case "expired", "rate", "offline", "denied", "":
			_, err = a.store.db.Exec("UPDATE google_accounts SET fault=? WHERE email=?", change, email)
		default:
			return nil, apiError(400, "invalid", "Unknown simulation.")
		}
		return object{"ok": true}, err
	}
	if action == "sync" && method == "POST" {
		// A page that shows a failing calendar asks with force: the person's own request ends the back-off.
		_, err = a.store.db.Exec("UPDATE google_streams SET next_sync=0 WHERE email=? AND (failures=0 OR ?)", email, b["force"] == true)
		if err == nil {
			err = a.syncGoogleDue(ctx, email)
		}
		return object{"ok": true}, err
	}
	return nil, apiError(404, "notFound", "Not found.")
}
func (a *application) exchangeGoogle(ctx context.Context, v url.Values) (googleCredentials, error) {
	v.Set("client_id", a.googleClientID)
	v.Set("client_secret", a.googleSecret)
	if v.Get("grant_type") == "authorization_code" {
		v.Set("redirect_uri", a.googleRedirect)
	}
	endpoint := first(a.googleTokenURL, "https://oauth2.googleapis.com/token")
	req, err := http.NewRequestWithContext(ctx, "POST", endpoint, strings.NewReader(v.Encode()))
	if err != nil {
		return googleCredentials{}, err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	response, err := (&http.Client{Timeout: 25 * time.Second}).Do(req)
	if err != nil {
		return googleCredentials{}, errors.New("Google token service unavailable")
	}
	defer response.Body.Close()
	if response.StatusCode != 200 {
		return googleCredentials{}, &googleFailure{Code: response.StatusCode}
	}
	var out struct {
		Access  string `json:"access_token"`
		Refresh string `json:"refresh_token"`
		Expires int64  `json:"expires_in"`
	}
	err = json.NewDecoder(io.LimitReader(response.Body, 1<<20)).Decode(&out)
	if err == nil && out.Access == "" {
		err = errors.New("Google returned no access token")
	}
	return googleCredentials{out.Access, out.Refresh, unixNow() + out.Expires - 60}, err
}
func (a *application) googleGet(ctx context.Context, g *googleStream, path string, v url.Values) (object, error) {
	return a.googleGetAttempt(ctx, g, path, v, true)
}

func (a *application) googleGetAttempt(ctx context.Context, g *googleStream, path string, v url.Values, retry bool) (object, error) {
	if g.Mode == "dummy" {
		return dummyGoogle(g, path, v)
	}
	c, err := a.unseal(g.Email, g.Credentials)
	if err != nil {
		return nil, err
	}
	if c.Expires <= unixNow() {
		fresh, err := a.exchangeGoogle(ctx, url.Values{"grant_type": {"refresh_token"}, "refresh_token": {c.Refresh}})
		if err != nil {
			return nil, err
		}
		if fresh.Refresh == "" {
			fresh.Refresh = c.Refresh
		}
		sealed, err := a.seal(g.Email, fresh)
		if err != nil {
			return nil, err
		}
		res, err := a.store.db.Exec("UPDATE google_accounts SET credentials=? WHERE email=? AND credentials=?", sealed, g.Email, g.Credentials)
		if err != nil {
			return nil, err
		}
		n, _ := res.RowsAffected()
		if n != 1 {
			return nil, errors.New("Connection changed during token refresh; retry")
		}
		g.Credentials = sealed
		c = fresh
	}
	req, err := http.NewRequestWithContext(ctx, "GET", first(a.googleAPI, "https://www.googleapis.com/calendar/v3")+path+"?"+v.Encode(), nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+c.Access)
	response, err := (&http.Client{Timeout: 25 * time.Second}).Do(req)
	if err != nil {
		return nil, errors.New("Google Calendar could not be reached")
	}
	defer response.Body.Close()
	if response.StatusCode == 401 && retry {
		c.Expires = 0
		sealed, err := a.seal(g.Email, c)
		if err != nil {
			return nil, err
		}
		res, err := a.store.db.Exec("UPDATE google_accounts SET credentials=? WHERE email=? AND credentials=?", sealed, g.Email, g.Credentials)
		if err != nil {
			return nil, err
		}
		n, _ := res.RowsAffected()
		if n != 1 {
			return nil, errors.New("Connection changed; retry")
		}
		g.Credentials = sealed
		return a.googleGetAttempt(ctx, g, path, v, false)
	}
	if response.StatusCode != 200 {
		retry, _ := strconv.ParseInt(response.Header.Get("Retry-After"), 10, 64)
		if date, e := http.ParseTime(response.Header.Get("Retry-After")); e == nil {
			retry = int64(time.Until(date).Seconds())
		}
		return nil, &googleFailure{response.StatusCode, retry}
	}
	var out object
	err = json.NewDecoder(io.LimitReader(response.Body, 32<<20)).Decode(&out)
	return out, err
}

// A deterministic remote provider. It exercises the same cursor, pagination,
// cancellation, retry and transactional application path as real Google data.
func dummyGoogle(g *googleStream, path string, v url.Values) (object, error) {
	if strings.Contains(path, "calendarList") {
		return object{"items": []object{{"id": "demo-primary", "summary": "Demo Google calendar", "accessRole": "owner"}}}, nil
	}
	if !strings.HasSuffix(path, "/events") {
		if path != "/calendars/demo-primary" {
			return nil, &googleFailure{Code: 404}
		}
		return object{"summary": "Demo Google calendar", "timeZone": "Europe/Oslo"}, nil
	}
	switch g.Fault {
	case "offline":
		return nil, errors.New("Simulated Google outage")
	case "denied":
		return nil, &googleFailure{Code: 401}
	case "rate":
		return nil, &googleFailure{429, 30}
	case "expired":
		if v.Get("syncToken") != "" {
			return nil, &googleFailure{Code: 410}
		}
	}
	cursor := "revision-" + strconv.Itoa(g.Revision)
	if v.Get("syncToken") == cursor {
		return object{"items": []object{}, "nextSyncToken": cursor}, nil
	}
	ev := object{"id": "remote-one", "summary": "Google planning · revision " + strconv.Itoa(g.Revision), "start": object{"date": time.Now().Format("2006-01-02")}, "end": object{"date": time.Now().AddDate(0, 0, 1).Format("2006-01-02")}, "status": "confirmed"}
	if g.Fault == "delete" {
		ev = object{"id": "remote-one", "status": "cancelled"}
	}
	if v.Get("pageToken") == "page-two" {
		return object{"items": []object{{"id": "remote-two", "summary": "Google review", "start": object{"date": time.Now().Format("2006-01-02")}, "end": object{"date": time.Now().AddDate(0, 0, 1).Format("2006-01-02")}}}, "nextSyncToken": cursor}, nil
	}
	return object{"items": []object{ev}, "nextPageToken": "page-two"}, nil
}
