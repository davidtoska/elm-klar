package main

import (
	"database/sql"
	"errors"
	"strconv"
	"time"
)

type Shift struct {
	ID      int64  `json:"id"`
	User    Person `json:"user"`
	Team    string `json:"team"`
	Layer   string `json:"layer"`
	StartAt string `json:"startAt"`
	EndAt   string `json:"endAt"`
	Note    string `json:"note"`
}

const shiftSelect = `SELECT o.id,o.user,u.name,u.team,o.layer,o.start_at,o.end_at,o.note FROM oncall_shifts o JOIN users u ON u.id=o.user `

func scanShift(r interface{ Scan(...any) error }) (Shift, error) {
	var s Shift
	err := r.Scan(&s.ID, &s.User.ID, &s.User.Name, &s.Team, &s.Layer, &s.StartAt, &s.EndAt, &s.Note)
	return s, err
}

func itoa(n int64) string { return strconv.FormatInt(n, 10) }

// parseMoment reads RFC 3339 or a date (midnight UTC) and returns it normalised to UTC.
func parseMoment(v string) (time.Time, bool) {
	if t, err := time.Parse(time.RFC3339, v); err == nil {
		return t.UTC(), true
	}
	if t, err := time.Parse("2006-01-02", v); err == nil {
		return t, true
	}
	return time.Time{}, false
}

func (s *Server) listShifts(c *Ctx) (any, error) {
	from, to := time.Now().UTC().AddDate(0, 0, -1), time.Now().UTC().AddDate(0, 0, 14)
	if v := c.q("from"); v != "" {
		t, ok := parseMoment(v)
		if !ok {
			return nil, fieldError("from", "Use RFC 3339 or YYYY-MM-DD.")
		}
		from = t
	}
	if v := c.q("to"); v != "" {
		t, ok := parseMoment(v)
		if !ok {
			return nil, fieldError("to", "Use RFC 3339 or YYYY-MM-DD.")
		}
		to = t
	}
	w := &where{}
	w.add("o.start_at<? AND o.end_at>?", rfc(to), rfc(from))
	w.in("o.layer", c.csv("layer"))
	if u := c.q("user"); u != "" {
		w.add("o.user=?", u)
	}
	rows, err := c.db.Query(shiftSelect+w.sql()+` ORDER BY o.start_at,o.layer,o.id LIMIT 1000`, w.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Shift{}
	for rows.Next() {
		sh, err := scanShift(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, sh)
	}
	return map[string]any{"items": out}, rows.Err()
}

func (s *Server) oncallNow(c *Ctx) (any, error) {
	stamp := now()
	rows, err := c.db.Query(shiftSelect+`WHERE o.start_at<=? AND o.end_at>? ORDER BY o.layer`, stamp, stamp)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Shift{}
	for rows.Next() {
		sh, err := scanShift(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, sh)
	}
	return map[string]any{"items": out, "at": stamp}, rows.Err()
}

type shiftInput struct {
	User    int64  `json:"user"`
	Layer   string `json:"layer"`
	StartAt string `json:"startAt"`
	EndAt   string `json:"endAt"`
	Note    string `json:"note"`
}

func (s *Server) checkShift(c *Ctx, in shiftInput, self int64) (start, end string, err error) {
	f := check{}
	f.oneOf("layer", in.Layer, "primary", "secondary")
	if _, ok := userName(c.db, in.User); !ok {
		f["user"] = "Choose a user."
	}
	f.text("note", in.Note, false, 300)
	st, ok1 := parseMoment(in.StartAt)
	en, ok2 := parseMoment(in.EndAt)
	if !ok1 {
		f["startAt"] = "Use RFC 3339."
	}
	if !ok2 {
		f["endAt"] = "Use RFC 3339."
	}
	if ok1 && ok2 {
		switch {
		case !en.After(st):
			f["endAt"] = "The shift must end after it starts."
		case en.Sub(st) > 14*24*time.Hour:
			f["endAt"] = "A shift is at most 14 days."
		}
	}
	if len(f) > 0 {
		return "", "", f.err()
	}
	start, end = rfc(st), rfc(en)
	var clash int64
	e := c.db.QueryRow(`SELECT id FROM oncall_shifts WHERE layer=? AND id<>? AND start_at<? AND end_at>? LIMIT 1`, in.Layer, self, end, start).Scan(&clash)
	if e == nil {
		return "", "", &Problem{Status: 409, Code: "overlap", Message: "Another " + in.Layer + " shift covers part of this time.", Fields: map[string]string{"startAt": "Overlaps shift " + itoa(clash) + "."}}
	}
	if !errors.Is(e, sql.ErrNoRows) {
		return "", "", e
	}
	return start, end, nil
}

func (s *Server) createShift(c *Ctx) (int, any, error) {
	var in shiftInput
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	start, end, err := s.checkShift(c, in, 0)
	if err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`INSERT INTO oncall_shifts(user,layer,start_at,end_at,note,created_at) VALUES(?,?,?,?,?,?)`, in.User, in.Layer, start, end, in.Note, now())
	if err != nil {
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	c.note("create", "oncall_shift", id, "Added "+in.Layer+" shift "+start+" to "+end)
	sh, err := scanShift(c.db.QueryRow(shiftSelect+`WHERE o.id=?`, id))
	return 201, sh, err
}

func (s *Server) updateShift(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in shiftInput
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	var x int64
	if err = c.db.QueryRow(`SELECT id FROM oncall_shifts WHERE id=?`, id).Scan(&x); errors.Is(err, sql.ErrNoRows) {
		return 0, nil, errNotFound
	} else if err != nil {
		return 0, nil, err
	}
	start, end, err := s.checkShift(c, in, id)
	if err != nil {
		return 0, nil, err
	}
	if _, err = c.db.Exec(`UPDATE oncall_shifts SET user=?,layer=?,start_at=?,end_at=?,note=? WHERE id=?`, in.User, in.Layer, start, end, in.Note, id); err != nil {
		return 0, nil, err
	}
	c.note("update", "oncall_shift", id, "Changed shift "+itoa(id))
	sh, err := scanShift(c.db.QueryRow(shiftSelect+`WHERE o.id=?`, id))
	return 200, sh, err
}

func (s *Server) deleteShift(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`DELETE FROM oncall_shifts WHERE id=?`, id)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return 0, nil, errNotFound
	}
	c.note("delete", "oncall_shift", id, "Removed shift "+itoa(id))
	return 204, nil, nil
}
