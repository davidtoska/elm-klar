package main

import (
	"database/sql"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Drivers (plan screens 17-18): the list, the detail with the hours summary, the shifts, routes
// and absences of the person, and the CSV export. The writes are in driver_write.go, the
// absences in absences.go.

var driverLicences = []string{"B", "C1", "C", "CE"}

type driverRow struct {
	ID               int64  `json:"id"`
	EmployeeNo       string `json:"employeeNo"`
	Name             string `json:"name"`
	Phone            string `json:"phone"`
	DepotID          int64  `json:"depotId"`
	DepotName        string `json:"depotName"`
	Licence          string `json:"licence"`
	LicenceExpiresOn string `json:"licenceExpiresOn"`
	ColdChain        bool   `json:"coldChain"`
	ContractMinWeek  int    `json:"contractMinWeek"`
	HourlyMinor      int    `json:"hourlyMinor"`
	Active           bool   `json:"active"`
	Absent           bool   `json:"absent"`
	Version          int    `json:"version"`
	UpdatedAt        int64  `json:"updatedAt"`
}

const driverFrom = "drivers d JOIN depots dp ON dp.id=d.depot_id"

// driverColumns takes the local date of today as its one argument (for "absent today"); the
// list passes it with Columns' arguments through driverToday.
func (s *Server) driverColumns() string {
	return `d.id,d.employee_no,d.name,d.phone,d.depot_id,dp.name,d.licence,d.licence_expires_on,d.cold_chain,d.contract_min_week,d.hourly_minor,d.active,
	EXISTS(SELECT 1 FROM driver_absences a WHERE a.driver_id=d.id AND a.from_on<='` + s.today() + `' AND a.to_on>='` + s.today() + `'),d.version,d.updated_at`
}

func scanDriver(row scanner) (driverRow, error) {
	var r driverRow
	var updated string
	err := row.Scan(&r.ID, &r.EmployeeNo, &r.Name, &r.Phone, &r.DepotID, &r.DepotName, &r.Licence, &r.LicenceExpiresOn, &r.ColdChain, &r.ContractMinWeek,
		&r.HourlyMinor, &r.Active, &r.Absent, &r.Version, &updated)
	r.UpdatedAt = millis(updated)
	return r, err
}

var driverSorts = map[string]string{"name": "d.name", "employeeNo": "d.employee_no", "licence": "d.licence", "depot": "dp.name", "licenceExpiresOn": "d.licence_expires_on", "id": "d.id"}

// driverList is GET /api/drivers.
func (s *Server) driverList(c *Ctx) (any, error) {
	l := &klar.List{Columns: s.driverColumns(), From: driverFrom, Key: "d.id", Sorts: driverSorts, Sort: "name"}
	l.Search(c.Param("q"), "d.name", "d.employee_no", "d.phone")
	if err := c.enumFilter(l, "licence", "d.licence", driverLicences); err != nil {
		return nil, err
	}
	if err := c.idFilter(l, "depot", "d.depot_id"); err != nil {
		return nil, err
	}
	switch status := c.r.URL.Query().Get("status"); status {
	case "":
	case "active":
		l.Where("d.active=1")
	case "inactive":
		l.Where("d.active=0")
	default:
		return nil, fieldProblem("status", "Use active or inactive.", "Bruk active eller inactive.")
	}
	return c.paged(l, func(rows *sql.Rows) (any, error) { return scanDriver(rows) })
}

// driverExport is GET /api/drivers/export.csv.
func (s *Server) driverExport(c *Ctx) (any, error) {
	lang := c.Say(langEN, langNB)
	header := []string{
		pick(lang, "Employee number", "Ansattnummer"), pick(lang, "Name", "Navn"), pick(lang, "Phone", "Telefon"), pick(lang, "Depot", "Depot"),
		pick(lang, "Licence", "Førerkort"), pick(lang, "Licence expires", "Førerkort utløper"), pick(lang, "Cold chain", "Kjølekjede"), pick(lang, "Active", "Aktiv"),
	}
	return c.exportList("drivers", header, func() (any, error) { return s.driverList(c) }, func(item any) []string {
		r := item.(driverRow)
		return []string{r.EmployeeNo, r.Name, r.Phone, r.DepotName, r.Licence, r.LicenceExpiresOn, pick(lang, yesNoEN(r.ColdChain), yesNoNB(r.ColdChain)), pick(lang, yesNoEN(r.Active), yesNoNB(r.Active))}
	})
}

// hoursSummary is the hours block of the driver page: planned work this ISO week and the average
// of the four weeks before it against the contract, and the driving minutes of the week against
// the weekly limit, which applies only to a licence of C1 or higher.
type hoursSummary struct {
	WeekStart     string `json:"weekStart"`
	WeekMin       int    `json:"weekMin"`
	Avg4Min       int    `json:"avg4Min"`
	ContractMin   int    `json:"contractMin"`
	DriveWeekMin  int    `json:"driveWeekMin"`
	DriveLimitMin int    `json:"driveLimitMin"`
	Subject       bool   `json:"subject"`
}

type driverShift struct {
	ID       int64  `json:"id"`
	StartsAt int64  `json:"startsAt"`
	EndsAt   int64  `json:"endsAt"`
	Kind     string `json:"kind"`
	Status   string `json:"status"`
}

type driverRoute struct {
	ID        int64  `json:"id"`
	Code      string `json:"code"`
	PlannedOn string `json:"plannedOn"`
	Status    string `json:"status"`
	Stops     int    `json:"stops"`
}

type absenceRow struct {
	ID         int64  `json:"id"`
	DriverID   int64  `json:"driverId"`
	DriverName string `json:"driverName"`
	FromOn     string `json:"fromOn"`
	ToOn       string `json:"toOn"`
	Kind       string `json:"kind"`
	Note       string `json:"note"`
}

type driverDetail struct {
	driverRow
	LicenceDays int           `json:"licenceDays"`
	Subject     bool          `json:"subject"`
	Hours       hoursSummary  `json:"hours"`
	OnTimeRate  *float64      `json:"onTimeRate"`
	Shifts      []driverShift `json:"shifts"`
	Routes      []driverRoute `json:"routes"`
	Absences    []absenceRow  `json:"absences"`
	Trail       []auditEntry  `json:"trail"`
}

// licenceSubject says whether the driving-time rules of the plan apply to a licence class: C1 and up.
func licenceSubject(licence string) bool { return licence == "C1" || licence == "C" || licence == "CE" }

// shiftMinutes is the working minutes of a shift: its length less the break.
const shiftMinutes = `CAST(ROUND((julianday(ends_at)-julianday(starts_at))*1440) AS INTEGER)-break_min`

// hoursOf computes the hours block of one driver for the ISO week of day.
func (c *Ctx) hoursOf(id int64, licence string, contract int, day string) (hoursSummary, error) {
	monday := mondayOf(day)
	h := hoursSummary{WeekStart: monday, ContractMin: contract, Subject: licenceSubject(licence)}
	between := func(from, to string) (int, error) {
		var n int
		err := c.db.QueryRow("SELECT COALESCE(SUM("+shiftMinutes+"),0) FROM shifts WHERE driver_id=? AND status<>'cancelled' AND starts_at>=? AND starts_at<?",
			id, stamp(localInstant(from, 0)), stamp(localInstant(to, 0))).Scan(&n)
		return n, err
	}
	var err error
	if h.WeekMin, err = between(monday, addDays(monday, 7)); err != nil {
		return h, err
	}
	before, err := between(addDays(monday, -28), monday)
	if err != nil {
		return h, err
	}
	h.Avg4Min = before / 4
	if err = c.db.QueryRow("SELECT COALESCE(SUM(planned_drive_min),0) FROM routes WHERE driver_id=? AND status<>'cancelled' AND planned_on>=? AND planned_on<?",
		id, monday, addDays(monday, 7)).Scan(&h.DriveWeekMin); err != nil {
		return h, err
	}
	err = c.db.QueryRow("SELECT max_weekly_drive_min FROM planning_rules WHERE id=1").Scan(&h.DriveLimitMin)
	return h, err
}

// driverDetail is GET /api/drivers/{id}.
func (s *Server) driverDetail(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	return c.driverDetailOf(id)
}

func (c *Ctx) driverDetailOf(id int64) (*driverDetail, error) {
	r, err := scanDriver(c.db.QueryRow("SELECT "+c.s.driverColumns()+" FROM "+driverFrom+" WHERE d.id=?", id))
	if err == sql.ErrNoRows {
		return nil, notFound()
	}
	if err != nil {
		return nil, err
	}
	today := c.s.today()
	d := &driverDetail{driverRow: r, Subject: licenceSubject(r.Licence), Shifts: []driverShift{}, Routes: []driverRoute{}, Absences: []absenceRow{}, Trail: []auditEntry{}}
	if expires, err := time.Parse("2006-01-02", r.LicenceExpiresOn); err == nil {
		d.LicenceDays = int(expires.Sub(mustDate(today)).Hours() / 24)
	}
	if d.Hours, err = c.hoursOf(id, r.Licence, r.ContractMinWeek, today); err != nil {
		return nil, err
	}
	var judged, onTime int
	if err := c.db.QueryRow("SELECT COALESCE(SUM(on_time IS NOT NULL),0), COALESCE(SUM(on_time=1),0) FROM stops WHERE driver_id=? AND day>? AND day<=?",
		id, addDays(today, -90), today).Scan(&judged, &onTime); err != nil {
		return nil, err
	}
	if judged > 0 {
		rate := float64(onTime) / float64(judged)
		d.OnTimeRate = &rate
	}
	monday := mondayOf(today)
	rows, err := c.db.Query("SELECT id,starts_at,ends_at,kind,status FROM shifts WHERE driver_id=? AND starts_at>=? AND starts_at<? ORDER BY starts_at",
		id, stamp(localInstant(monday, 0)), stamp(localInstant(addDays(monday, 14), 0)))
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var s driverShift
		var from, to string
		if err := rows.Scan(&s.ID, &from, &to, &s.Kind, &s.Status); err != nil {
			rows.Close()
			return nil, err
		}
		s.StartsAt, s.EndsAt = millis(from), millis(to)
		d.Shifts = append(d.Shifts, s)
	}
	rows.Close()
	rows, err = c.db.Query("SELECT id,code,planned_on,status,stops_total FROM routes WHERE driver_id=? AND status<>'cancelled' ORDER BY planned_on DESC,id DESC LIMIT 12", id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var rt driverRoute
		if err := rows.Scan(&rt.ID, &rt.Code, &rt.PlannedOn, &rt.Status, &rt.Stops); err != nil {
			rows.Close()
			return nil, err
		}
		d.Routes = append(d.Routes, rt)
	}
	rows.Close()
	if d.Absences, err = c.absencesOf("a.driver_id=? AND a.to_on>=? AND a.from_on<=?", id, addDays(today, -60), addDays(today, 180)); err != nil {
		return nil, err
	}
	if c.u.Can("audit.read") {
		if d.Trail, err = c.trailOf("driver", id); err != nil {
			return nil, err
		}
	}
	return d, nil
}

// absencesOf reads absence rows by a where clause on the alias a.
func (c *Ctx) absencesOf(where string, args ...any) ([]absenceRow, error) {
	rows, err := c.db.Query("SELECT a.id,a.driver_id,d.name,a.from_on,a.to_on,a.kind,a.note FROM driver_absences a JOIN drivers d ON d.id=a.driver_id WHERE "+where+
		" ORDER BY a.from_on,a.id LIMIT 2000", args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []absenceRow{}
	for rows.Next() {
		var a absenceRow
		if err := rows.Scan(&a.ID, &a.DriverID, &a.DriverName, &a.FromOn, &a.ToOn, &a.Kind, &a.Note); err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}
