package main

import (
	"database/sql"
	"errors"
	"fmt"
	"regexp"
	"strings"
)

var periodPattern = regexp.MustCompile(`^20[0-9]{2}-H[12]$`)

type review struct {
	ID           int64  `json:"id"`
	EmployeeID   int64  `json:"employeeId"`
	EmployeeName string `json:"employeeName"`
	ReviewerID   int64  `json:"reviewerId"`
	ReviewerName string `json:"reviewerName"`
	Period       string `json:"period"`
	Rating       int    `json:"rating"`
	Status       string `json:"status"`
	Summary      string `json:"summary"`
	UpdatedAt    Moment `json:"updatedAt"`
	CanEdit      bool   `json:"canEdit"`
}

const reviewSelect = `SELECT v.id,v.employee_id,e.first_name||' '||e.last_name,v.reviewer_id,r.first_name||' '||r.last_name,v.period,v.rating,v.status,v.summary,v.updated_at
	FROM reviews v JOIN employees e ON e.id=v.employee_id JOIN employees r ON r.id=v.reviewer_id`

func scanReview(rows interface{ Scan(...any) error }, u *User) (review, error) {
	var v review
	err := rows.Scan(&v.ID, &v.EmployeeID, &v.EmployeeName, &v.ReviewerID, &v.ReviewerName, &v.Period, &v.Rating, &v.Status, &v.Summary, &v.UpdatedAt)
	v.CanEdit = v.Status == "draft" && (v.ReviewerID == u.EmployeeID || u.can("reviews.manage"))
	return v, err
}

func loadReview(db DB, id int64, u *User) (*review, error) {
	v, err := scanReview(db.QueryRow(reviewSelect+` WHERE v.id=?`, id), u)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The review")
	}
	if err != nil {
		return nil, err
	}
	return &v, nil
}

// visibleReview: the subject sees a review only once it is submitted.
func visibleReview(u *User, v *review) bool {
	if u.can("reviews.manage") || v.ReviewerID == u.EmployeeID {
		return true
	}
	return v.EmployeeID == u.EmployeeID && v.Status == "submitted"
}

var reviewSorts = listSpec{
	sorts: map[string]string{
		"period": "v.period", "rating": "v.rating", "status": "v.status", "updated": "v.updated_at",
		"employee": "e.last_name COLLATE NOCASE, e.first_name COLLATE NOCASE",
	},
	defaultSort: "period", defaultDir: "desc",
}

func (s *Server) listReviews(q *req, db DB) (any, error) {
	var f filter
	switch scope := q.param("scope"); scope {
	case "", "mine":
		f.add(`v.employee_id=? AND v.status='submitted'`, q.user.EmployeeID)
	case "team":
		if !q.user.can("leave.viewTeam") && !q.user.can("reviews.manage") {
			return nil, forbidden()
		}
		f.add(`v.reviewer_id=?`, q.user.EmployeeID)
	case "all":
		if !q.user.can("reviews.manage") {
			return nil, forbidden()
		}
	default:
		return nil, fieldErrors(map[string]string{"scope": "scope must be mine, team or all"})
	}
	if v := q.param("status"); v != "" {
		if v != "draft" && v != "submitted" {
			return nil, fieldErrors(map[string]string{"status": "Unknown status " + v})
		}
		f.add(`v.status=?`, v)
	}
	if v := q.param("period"); v != "" {
		f.add(`v.period=?`, v)
	}
	if t := q.param("q"); t != "" {
		f.add(`lower(e.first_name||' '||e.last_name) LIKE ? ESCAPE '\'`, likePattern(t))
	}
	order, pageNo, size, offset, err := q.paging(reviewSorts)
	if err != nil {
		return nil, err
	}
	total := count(db, `SELECT COUNT(*) FROM reviews v JOIN employees e ON e.id=v.employee_id`+f.where(), f.args...)
	rows, err := db.Query(reviewSelect+f.where()+` ORDER BY `+order+` LIMIT ? OFFSET ?`, append(append([]any{}, f.args...), size, offset)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []review{}
	for rows.Next() {
		v, err := scanReview(rows, q.user)
		if err != nil {
			return nil, err
		}
		items = append(items, v)
	}
	return page{items, total, pageNo, size}, rows.Err()
}

type reviewInput struct {
	EmployeeID int64  `json:"employeeId"`
	Period     string `json:"period"`
	Rating     int    `json:"rating"`
	Summary    string `json:"summary"`
}

func validateReviewBody(rating int, summary string, f map[string]string) {
	if rating < 0 || rating > 5 {
		f["rating"] = "The rating is 1 to 5."
	}
	if len([]rune(summary)) > 2000 {
		f["summary"] = "The summary can be at most 2000 characters."
	}
}

func (s *Server) createReview(q *req, db DB) (any, error) {
	if !q.user.can("reviews.manage") && !q.user.can("leave.viewTeam") {
		return nil, forbidden() // only people who lead a team, and reviews managers, write reviews
	}
	var in reviewInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	in.Summary = strings.TrimSpace(in.Summary)
	f := map[string]string{}
	var manager sql.NullInt64
	if err := db.QueryRow(`SELECT manager_id FROM employees WHERE id=?`, in.EmployeeID).Scan(&manager); err != nil {
		f["employeeId"] = "Choose the employee to review."
	} else if in.EmployeeID == q.user.EmployeeID {
		f["employeeId"] = "You cannot review yourself."
	} else if !q.user.can("reviews.manage") && manager.Int64 != q.user.EmployeeID {
		f["employeeId"] = "You can review your direct reports."
	}
	if !periodPattern.MatchString(in.Period) {
		f["period"] = "Use a period like 2026-H2."
	} else if f["employeeId"] == "" && count(db, `SELECT COUNT(*) FROM reviews WHERE employee_id=? AND period=?`, in.EmployeeID, in.Period) > 0 {
		f["period"] = "This employee already has a review for this period."
	}
	validateReviewBody(in.Rating, in.Summary, f)
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	var id int64
	if err := db.QueryRow(`SELECT COALESCE(MAX(id),0)+1 FROM reviews`).Scan(&id); err != nil {
		return nil, err
	}
	if _, err := db.Exec(`INSERT INTO reviews(id,employee_id,reviewer_id,period,rating,status,summary,updated_at) VALUES(?,?,?,?,?,'draft',?,?)`,
		id, in.EmployeeID, q.user.EmployeeID, in.Period, in.Rating, in.Summary, s.stamp()); err != nil {
		return nil, err
	}
	if err := q.audit(db, "create", "review", id, fmt.Sprintf("Started the %s review of employee %d", in.Period, in.EmployeeID)); err != nil {
		return nil, err
	}
	v, err := loadReview(db, id, q.user)
	if err != nil {
		return nil, err
	}
	return created{v}, nil
}

func (s *Server) updateReview(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in reviewInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	v, err := loadReview(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if !visibleReview(q.user, v) || (v.ReviewerID != q.user.EmployeeID && !q.user.can("reviews.manage")) {
		return nil, forbidden()
	}
	if v.Status != "draft" {
		return nil, httpErr(409, "conflict", "A submitted review cannot be changed.")
	}
	in.Summary = strings.TrimSpace(in.Summary)
	f := map[string]string{}
	validateReviewBody(in.Rating, in.Summary, f)
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	if _, err := db.Exec(`UPDATE reviews SET rating=?,summary=?,updated_at=? WHERE id=?`, in.Rating, in.Summary, s.stamp(), id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "review", id, "Edited the draft review of "+v.EmployeeName); err != nil {
		return nil, err
	}
	return loadReview(db, id, q.user)
}

func (s *Server) submitReview(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	v, err := loadReview(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if v.ReviewerID != q.user.EmployeeID && !q.user.can("reviews.manage") {
		return nil, forbidden()
	}
	if v.Status != "draft" {
		return nil, httpErr(409, "conflict", "This review is already submitted.")
	}
	f := map[string]string{}
	if v.Rating < 1 {
		f["rating"] = "Give a rating from 1 to 5 before submitting."
	}
	if len([]rune(v.Summary)) < 20 {
		f["summary"] = "Write at least 20 characters before submitting."
	}
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	if _, err := db.Exec(`UPDATE reviews SET status='submitted',updated_at=? WHERE id=?`, s.stamp(), id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "submit", "review", id, "Submitted the review of "+v.EmployeeName); err != nil {
		return nil, err
	}
	return loadReview(db, id, q.user)
}
