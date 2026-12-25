package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"sort"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The tabs of the order page (plan screen 5): attempts, tracking, proof files, messages to the
// recipient, exceptions and the audit trail of the order.

type orderAttempt struct {
	StopID        int64  `json:"stopId"`
	Attempt       int    `json:"attempt"`
	RouteID       int64  `json:"routeId"`
	RouteCode     string `json:"routeCode"`
	Status        string `json:"status"`
	PlannedAt     int64  `json:"plannedArrivalAt"`
	CompletedAt   *int64 `json:"completedAt"`
	OnTime        *bool  `json:"onTime"`
	LateMin       int    `json:"lateMin"`
	FailureReason string `json:"failureReason"`
	Recipient     string `json:"recipient"`
	Service       string `json:"service"`
	Parcels       int    `json:"parcels"` // what the attempt was to deliver or collect
	ParcelsDone   int    `json:"parcelsDone"`
}

type trackingEntry struct {
	At     int64  `json:"at"`
	Kind   string `json:"kind"`
	Actor  string `json:"actor"`
	Detail string `json:"detail"`
	StopID *int64 `json:"stopId"`
}

type orderFile struct {
	ID          int64  `json:"id"`
	StopID      int64  `json:"stopId"`
	Kind        string `json:"kind"`
	Filename    string `json:"filename"`
	ContentType string `json:"contentType"`
	Size        int    `json:"size"`
	UploadedBy  string `json:"uploadedBy"`
	At          int64  `json:"at"`
	URL         string `json:"url"`
}

type orderMessage struct {
	ID        int64  `json:"id"`
	At        int64  `json:"at"`
	Channel   string `json:"channel"`
	Template  string `json:"template"`
	Recipient string `json:"recipient"`
	Body      string `json:"body"`
}

type orderException struct {
	ID         int64  `json:"id"`
	Number     string `json:"number"`
	Kind       string `json:"kind"`
	Severity   string `json:"severity"`
	Status     string `json:"status"`
	OpenedAt   int64  `json:"openedAt"`
	DueAt      int64  `json:"dueAt"`
	ResolvedAt *int64 `json:"resolvedAt"`
	Resolution string `json:"resolution"`
}

type trailEntry struct {
	At       int64           `json:"at"`
	UserName string          `json:"userName"`
	Action   string          `json:"action"`
	Summary  string          `json:"summary"`
	Detail   json.RawMessage `json:"detail"`
}

const trackingLimit = 100

// outcomeText is what the tracking says under a recorded result, in the words of the seeded events.
func (a orderAttempt) outcomeText() string {
	switch {
	case a.Status == "failed":
		return "Failed: " + a.FailureReason
	case a.Service == "pickup" && a.ParcelsDone > 0:
		return fmt.Sprintf("%d of %d parcels collected", a.ParcelsDone, a.Parcels)
	case a.Status == "partial":
		return fmt.Sprintf("%d of %d parcels delivered", a.ParcelsDone, a.Parcels)
	case a.Recipient != "":
		return "Received by " + a.Recipient
	}
	return ""
}

// fillDetail adds the lists of the tabs to a detail. code is the order's delivery code, which a
// message body may contain: without order.write it is masked as ****.
func (c *Ctx) fillDetail(d *orderDetail, code string) error {
	id := d.ID
	var from standingRef
	err := c.db.QueryRow("SELECT s.id,s.rrule,s.start_on FROM standing_orders s JOIN orders o ON o.standing_id=s.id WHERE o.id=?", id).Scan(&from.ID, &from.Rrule, &from.StartOn)
	if err == nil {
		d.Standing = &from
	} else if err != sql.ErrNoRows {
		return err
	}
	d.AttemptList, d.Tracking, d.Files = []orderAttempt{}, []trackingEntry{}, []orderFile{}
	d.Messages, d.Exceptions, d.Trail = []orderMessage{}, []orderException{}, []trailEntry{}

	rows, err := c.db.Query(`SELECT s.id,s.attempt,s.route_id,r.code,s.status,s.planned_arrival_at,s.arrived_at,s.completed_at,s.on_time,s.late_min,s.failure_reason,s.recipient,o.service,`+restParcels+`,s.parcels_done
		FROM stops s JOIN routes r ON r.id=s.route_id JOIN orders o ON o.id=s.order_id WHERE s.order_id=? ORDER BY s.attempt,s.id`, id)
	if err != nil {
		return err
	}
	type stopTimes struct {
		id       int64
		status   string
		arrived  string
		finished string
		outcome  string
	}
	var times []stopTimes
	for rows.Next() {
		var a orderAttempt
		var planned, arrived, completed sql.NullString
		var onTime sql.NullInt64
		if err := rows.Scan(&a.StopID, &a.Attempt, &a.RouteID, &a.RouteCode, &a.Status, &planned, &arrived, &completed, &onTime, &a.LateMin, &a.FailureReason, &a.Recipient, &a.Service, &a.Parcels, &a.ParcelsDone); err != nil {
			rows.Close()
			return err
		}
		a.PlannedAt = millis(planned.String)
		if completed.Valid && completed.String != "" {
			m := millis(completed.String)
			a.CompletedAt = &m
		}
		if onTime.Valid {
			b := onTime.Int64 == 1
			a.OnTime = &b
		}
		d.AttemptList = append(d.AttemptList, a)
		times = append(times, stopTimes{a.StopID, a.Status, arrived.String, completed.String, a.outcomeText()})
	}
	rows.Close()

	// Tracking: the stored events, plus what the order's and stops' own timestamps say that no
	// event repeats, so an order of any age has a history.
	rows, err = c.db.Query("SELECT at,kind,actor,detail,stop_id FROM order_events WHERE order_id=? ORDER BY at DESC,id DESC LIMIT ?", id, trackingLimit)
	if err != nil {
		return err
	}
	seen := map[string]bool{}
	for rows.Next() {
		var e trackingEntry
		var at string
		var stop sql.NullInt64
		if err := rows.Scan(&at, &e.Kind, &e.Actor, &e.Detail, &stop); err != nil {
			rows.Close()
			return err
		}
		e.At = millis(at)
		if stop.Valid {
			e.StopID = &stop.Int64
		}
		seen[e.Kind+"/"+strconv.FormatInt(stop.Int64, 10)] = true
		seen[e.Kind+"/*"] = true
		d.Tracking = append(d.Tracking, e)
	}
	rows.Close()
	add := func(at int64, kind, actor, detail string, stop int64) {
		if at == 0 || seen[kind+"/"+strconv.FormatInt(stop, 10)] || (stop == 0 && seen[kind+"/*"]) {
			return
		}
		e := trackingEntry{At: at, Kind: kind, Actor: actor, Detail: detail}
		if stop > 0 {
			e.StopID = &stop
		}
		d.Tracking = append(d.Tracking, e)
	}
	add(d.CreatedAt, "created", "System", "Order "+d.Number+" for "+d.Customer, 0)
	for _, st := range times { // the newest first, also when both are in the same second: the result before the arrival
		switch st.status {
		case "delivered", "partial", "failed":
			add(millis(st.finished), st.status, "Driver", st.outcome, st.id)
		}
		add(millis(st.arrived), "arrived", "Driver", "Arrived at "+d.City, st.id)
	}
	sort.SliceStable(d.Tracking, func(i, j int) bool { return d.Tracking[i].At > d.Tracking[j].At })
	if len(d.Tracking) > trackingLimit {
		d.Tracking = d.Tracking[:trackingLimit]
	}

	if c.u.Can("pod.read") {
		rows, err = c.db.Query(`SELECT f.id,f.stop_id,f.kind,f.filename,b.content_type,b.size,f.uploaded_by,f.at
			FROM pod_files f JOIN pod_blobs b ON b.sha256=f.sha256 WHERE f.order_id=? ORDER BY f.at DESC,f.id DESC`, id)
		if err != nil {
			return err
		}
		for rows.Next() {
			var f orderFile
			var at string
			if err := rows.Scan(&f.ID, &f.StopID, &f.Kind, &f.Filename, &f.ContentType, &f.Size, &f.UploadedBy, &at); err != nil {
				rows.Close()
				return err
			}
			f.At = millis(at)
			f.URL = "/api/pod-files/" + strconv.FormatInt(f.ID, 10) + "/file"
			d.Files = append(d.Files, f)
		}
		rows.Close()
	}

	rows, err = c.db.Query("SELECT id,at,channel,template,recipient,body FROM order_messages WHERE order_id=? ORDER BY at DESC,id DESC LIMIT 50", id)
	if err != nil {
		return err
	}
	for rows.Next() {
		var m orderMessage
		var at string
		if err := rows.Scan(&m.ID, &at, &m.Channel, &m.Template, &m.Recipient, &m.Body); err != nil {
			rows.Close()
			return err
		}
		m.At = millis(at)
		if code != "" && !c.u.Can("order.write") {
			m.Body = strings.ReplaceAll(m.Body, code, "****")
		}
		d.Messages = append(d.Messages, m)
	}
	rows.Close()

	rows, err = c.db.Query(`SELECT id,number,kind,severity,status,opened_at,due_at,resolved_at,resolution FROM exceptions WHERE order_id=? ORDER BY opened_at DESC,id DESC`, id)
	if err != nil {
		return err
	}
	for rows.Next() {
		var e orderException
		var opened, due string
		var resolved sql.NullString
		if err := rows.Scan(&e.ID, &e.Number, &e.Kind, &e.Severity, &e.Status, &opened, &due, &resolved, &e.Resolution); err != nil {
			rows.Close()
			return err
		}
		e.OpenedAt, e.DueAt = millis(opened), millis(due)
		if resolved.Valid && resolved.String != "" {
			m := millis(resolved.String)
			e.ResolvedAt = &m
		}
		d.Exceptions = append(d.Exceptions, e)
	}
	rows.Close()

	if c.u.Can("audit.read") {
		rows, err = c.db.Query(`SELECT at,user_name,action,summary,detail FROM klar_audit WHERE entity='order' AND entity_id=? ORDER BY id DESC LIMIT 50`, id)
		if err != nil {
			return err
		}
		for rows.Next() {
			var t trailEntry
			var at, detail string
			if err := rows.Scan(&at, &t.UserName, &t.Action, &t.Summary, &detail); err != nil {
				rows.Close()
				return err
			}
			t.At = millis(at)
			t.Detail = json.RawMessage(detail)
			if !json.Valid(t.Detail) {
				t.Detail = json.RawMessage("{}")
			}
			d.Trail = append(d.Trail, t)
		}
		rows.Close()
	}
	return nil
}

// podFile is GET /api/pod-files/{id}/file: the picture or document of one proof row.
func (s *Server) podFile(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var orderID int64
	var name, kind, ctype string
	var data []byte
	err = c.db.QueryRow(`SELECT f.order_id,f.filename,f.kind,b.content_type,b.data FROM pod_files f JOIN pod_blobs b ON b.sha256=f.sha256 WHERE f.id=?`, id).
		Scan(&orderID, &name, &kind, &ctype, &data)
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	if _, err := c.loadOrder(orderID); err != nil { // the driver's own routes only
		return nil, err
	}
	c.w.Header().Set("Cache-Control", "private, max-age=300")
	return klar.File{Name: name, Type: ctype, Body: data, Inline: true}, nil
}
