package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// read, write, query and upload register a route on klar. Sign-in, sign-out, the session and health are klar's own. Tests walk the
// routes through s.app.Routes().
func (s *Server) read(pattern, permission string, h handler) {
	s.app.Route(pattern, permission, s.handle(h))
}

func (s *Server) write(pattern, permission string, h handler) {
	s.app.Route(pattern, permission, s.handle(h))
}

// upload is a change whose body is multipart/form-data of at most maxBytes; the handler reads
// the parts with c.Parts().
func (s *Server) upload(pattern, permission string, maxBytes int64, h handler) {
	s.app.Upload(pattern, permission, maxBytes, s.handle(h))
}

func (s *Server) query(pattern, permission string, h handler) {
	s.app.Query(pattern, permission, s.handle(h))
}

func (s *Server) routes() {
	if s.demo {
		s.read("GET /api/demo-users", klar.Public, s.demoUserList)
		s.query("POST /api/demo-session", anySignedIn, s.demoSession)
	}
	s.registerTable()
}

// registerTable is the route table: every API route that needs a session, each with the
// permission it needs.
func (s *Server) registerTable() {
	s.write("PUT /api/preferences", anySignedIn, s.savePreferences)
	s.write("PUT /api/preferences/ui", anySignedIn, s.saveUI)
	s.write("PUT /api/session/password", anySignedIn, s.changePassword)
	s.read("GET /api/rules", anySignedIn, s.rules)
	s.read("GET /api/changes", anySignedIn, s.changes)
	s.read("GET /api/notifications", anySignedIn, s.notificationList)
	s.write("POST /api/notifications/read", anySignedIn, s.notificationRead)
	s.read("GET /api/orders", "order.read", s.orderList)
	s.read("GET /api/orders/export.csv", "export.csv", s.orderExport)
	s.read("GET /api/vehicles/export.csv", "export.csv", s.vehicleExport)
	s.write("POST /api/orders/bulk", "order.write", s.ordersBulk)
	s.read("GET /api/views/{list}", anySignedIn, s.viewsGet)
	s.write("PUT /api/views/{list}", anySignedIn, s.viewsPut)
	s.read("GET /api/orders/{id}", "order.read", s.orderDetail)
	s.write("POST /api/orders", "order.write", s.orderCreate)
	s.upload("POST /api/imports", "order.import", maxImportBytes, s.importCreate)
	s.read("GET /api/imports", "order.import", s.importList)
	s.read("GET /api/imports/template.csv", "order.import", s.importTemplate)
	s.read("GET /api/imports/{id}", "order.import", s.importGet)
	s.write("PUT /api/imports/{id}/rows", "order.import", s.importRows)
	s.write("POST /api/imports/{id}/commit", "order.import", s.importCommit)
	s.write("POST /api/imports/{id}/discard", "order.import", s.importDiscard)
	s.read("GET /api/imports/{id}/problems.csv", "order.import", s.importProblems)
	s.write("PUT /api/orders/{id}", "order.write", s.orderUpdate)
	s.write("POST /api/orders/{id}/hold", "order.write", s.orderHold)
	s.write("POST /api/orders/{id}/release", "order.write", s.orderRelease)
	s.write("POST /api/orders/{id}/cancel", "order.cancel", s.orderCancel)
	s.write("POST /api/orders/{id}/reattempt", "order.write", s.orderReattempt)
	s.read("GET /api/pod-files/{id}/file", "pod.read", s.podFile)
	s.read("GET /api/my/route", "route.execute", s.myRouteOf)
	s.read("GET /api/my/route/check", "route.execute", s.checkGet)
	s.write("POST /api/my/route/check", "route.execute", s.checkPost)
	s.write("POST /api/my/route/seen", "stop.record", s.myRouteSeen)
	s.write("POST /api/my/route/problem", "route.execute", s.routeProblem)
	s.write("POST /api/routes/{id}/problem", "route.execute", s.routeProblem)
	s.write("POST /api/stops/{id}/arrive", "stop.record", s.stopArrive)
	s.write("POST /api/stops/{id}/complete", "stop.record", s.stopComplete)
	s.upload("POST /api/stops/{id}/files", "pod.upload", podBodyCap, s.podUpload)
	s.write("DELETE /api/files/{id}", "pod.upload", s.podDelete)
	s.read("GET /api/routes", "route.read", s.routeList)
	s.read("GET /api/routes/export.csv", "export.csv", s.routeExport)
	s.read("GET /api/routes/{id}", "route.read", s.routeDetail)
	s.write("POST /api/routes", "route.plan", s.routeCreate)
	s.write("PUT /api/routes/{id}", "route.plan", s.routeUpdate)
	s.write("DELETE /api/routes/{id}", "route.plan", s.routeDelete)
	s.write("PUT /api/routes/{id}/stops", "route.plan", s.routeStops)
	s.write("POST /api/routes/{id}/stops/insert", "route.plan", s.stopInsert)
	s.write("POST /api/routes/{id}/stops/remove", "route.plan", s.stopRemove)
	s.read("GET /api/routes/{id}/preview", "route.plan", s.routePreview)
	s.read("GET /api/routes/{id}/proposal", "route.plan", s.routeProposal)
	s.write("POST /api/routes/{id}/split", "route.plan", s.routeSplit)
	// The permission depends on the target state (dispatch, or execute for out and completed),
	// so routeStatus checks it itself.
	s.read("GET /api/routes/{id}/check", "route.execute", s.checkGet)
	s.write("POST /api/routes/{id}/check", "route.execute", s.checkPost)
	s.read("GET /api/routes/{id}/closeout", "route.read", s.closeoutGet)
	s.write("POST /api/routes/{id}/closeout", "route.execute", s.closeoutPost)
	s.write("POST /api/routes/{id}/status", anySignedIn, s.routeStatus)
	s.read("GET /api/board/{date}", "route.read", staffOnly(s.board))
	s.read("GET /api/plan/counts", "route.read", staffOnly(s.planCounts))
	s.read("GET /api/plan/{date}/run-sheets", "route.read", staffOnly(s.planRunSheets))
	s.write("POST /api/plan/{date}/suggest", "route.plan", s.planSuggest)
	s.write("POST /api/plan/{date}/publish", "route.plan", s.planPublish)
	s.read("GET /api/plan/{date}", "route.read", staffOnly(s.planDay))
	s.read("GET /api/customers/search", "customer.read", s.customerSearch)
	s.read("GET /api/addresses", "customer.read", s.addressList)
	s.read("GET /api/customers", "customer.read", s.customerList)
	s.read("GET /api/customers/export.csv", "export.csv", s.customerExport)
	s.read("GET /api/customers/{id}", "customer.read", s.customerDetail)
	s.read("GET /api/customers/{id}/stats", "customer.read", s.customerStats)
	s.write("POST /api/customers", "customer.write", s.customerCreate)
	s.write("PUT /api/customers/{id}", "customer.write", s.customerUpdate)
	s.write("POST /api/customers/{id}/deactivate", "customer.write", s.customerDeactivate)
	s.read("GET /api/standing-orders", "order.read", s.standingList)
	s.write("POST /api/standing-orders", "order.write", s.standingCreate)
	s.write("PUT /api/standing-orders/{id}", "order.write", s.standingUpdate)
	s.write("POST /api/standing-orders/{id}/generate", "order.write", s.standingGenerate)
	s.read("GET /api/depots", anySignedIn, s.depotList)
	s.read("GET /api/areas", anySignedIn, s.areaList)
	s.read("GET /api/vehicles", "vehicle.read", s.vehicleList)
	s.read("GET /api/vehicles/{id}", "vehicle.read", s.vehicleDetail)
	s.read("GET /api/vehicles/{id}/use", "vehicle.read", s.vehicleUse)
	s.write("POST /api/vehicles", "vehicle.write", s.vehicleCreate)
	s.write("PUT /api/vehicles/{id}", "vehicle.write", s.vehicleUpdate)
	s.write("POST /api/vehicles/{id}/retire", "vehicle.write", s.vehicleRetire)
	s.read("GET /api/maintenance/tiles", "maintenance.read", s.planTiles)
	s.read("GET /api/maintenance/due", "maintenance.read", s.planDue)
	s.read("GET /api/maintenance/plans", "maintenance.read", s.planList)
	s.write("POST /api/maintenance/plans", "maintenance.write", s.planCreate)
	s.write("PUT /api/maintenance/plans/{id}", "maintenance.write", s.planUpdate)
	s.read("GET /api/work-orders", "maintenance.read", s.workOrderList)
	s.read("GET /api/work-orders/{id}", "maintenance.read", s.workOrderDetail)
	s.write("POST /api/work-orders", "maintenance.write", s.workOrderCreate)
	s.write("PUT /api/work-orders/{id}", "maintenance.write", s.workOrderUpdate)
	s.write("POST /api/work-orders/{id}/status", "maintenance.write", s.workOrderStatus)
	s.read("GET /api/drivers", "driver.read", s.driverList)
	s.read("GET /api/drivers/export.csv", "export.csv", s.driverExport)
	s.read("GET /api/drivers/{id}", "driver.read", s.driverDetail)
	s.write("POST /api/drivers", "driver.write", s.driverCreate)
	s.write("PUT /api/drivers/{id}", "driver.write", s.driverUpdate)
	s.write("POST /api/drivers/{id}/deactivate", "driver.write", s.driverDeactivate)
	s.read("GET /api/absences", "shift.read", s.absenceList)
	s.read("GET /api/absences/impact", "shift.read", s.absenceImpact)
	s.write("POST /api/absences", "shift.write", s.absenceCreate)
	s.write("DELETE /api/absences/{id}", "shift.write", s.absenceDelete)
	s.read("GET /api/shifts", "shift.read", s.shiftList)
	s.write("POST /api/shifts", "shift.write", s.shiftCreate)
	s.write("POST /api/shifts/confirm", "shift.write", s.shiftConfirm)
	s.write("POST /api/shifts/copy-week", "shift.write", s.copyWeek)
	s.write("PUT /api/shifts/{id}", "shift.write", s.shiftUpdate)
	s.write("DELETE /api/shifts/{id}", "shift.write", s.shiftDelete)
	s.write("POST /api/shifts/{id}/status", "shift.write", s.shiftStatus)
	s.read("GET /api/dashboard/tiles", "report.read", s.dashTiles)
	s.read("GET /api/dashboard/on-time", "report.read", s.dashOnTime)
	s.read("GET /api/dashboard/status", "report.read", s.dashStatus)
	s.read("GET /api/dashboard/hourly", "report.read", s.dashHourly)
	s.read("GET /api/dashboard/at-risk", "report.read", s.dashAtRisk)
	s.read("GET /api/dashboard/manager", "report.read", s.dashManager)
	s.read("GET /api/reports/on-time", "report.read", s.reportOnTime)
	s.read("GET /api/reports/on-time/export.csv", "export.csv", s.reportOnTimeExport)
	s.read("GET /api/reports/utilisation", "report.read", s.reportUtilisation)
	s.read("GET /api/reports/utilisation/export.csv", "export.csv", s.reportUtilisationExport)
	s.read("GET /api/reports/failures", "report.read", s.reportFailures)
	s.read("GET /api/reports/failures/export.csv", "export.csv", s.reportFailuresExport)
	s.read("GET /api/search", anySignedIn, s.search)
	s.read("GET /api/audit", "audit.read", s.auditList)
	s.read("GET /api/audit/options", "audit.read", s.auditOptions)
	s.read("GET /api/audit/export.csv", "audit.read", s.auditExport)
	s.read("GET /api/users", "user.admin", s.userList)
	s.write("POST /api/users", "user.admin", s.userCreate)
	s.write("PUT /api/users/{id}", "user.admin", s.userUpdate)
	s.write("POST /api/users/{id}/deactivate", "user.admin", s.userDeactivate)
	s.write("POST /api/users/{id}/reactivate", "user.admin", s.userReactivate)
	s.write("POST /api/users/{id}/password", "user.admin", s.userPassword)
	s.read("GET /api/roles", "user.admin", s.roleList)
	s.read("GET /api/exceptions", "exception.read", s.exceptionList)
	s.read("GET /api/exceptions/export.csv", "export.csv", s.exceptionExport)
	s.read("GET /api/notes", "order.read", s.noteList)
	s.write("POST /api/notes", "note.write", s.noteCreate)
	s.read("GET /api/maintenance/calendar", "maintenance.read", s.maintenanceCalendar)
	s.read("GET /api/exceptions/{id}", "exception.read", s.exceptionDetail)
	s.write("POST /api/exceptions/{id}/acknowledge", "exception.resolve", s.exceptionAcknowledge)
	s.write("POST /api/exceptions/{id}/assign", "exception.resolve", s.exceptionAssign)
	s.write("POST /api/exceptions/{id}/resolve", "exception.resolve", s.exceptionResolve)
	s.write("POST /api/exceptions/acknowledge", "exception.resolve", s.exceptionAcknowledgeMany)
}

func routeTag(day string) string { return day[2:4] + day[5:7] + day[8:10] }

// linkShift links the route to the driver's shift that starts on its day (none when the driver
// has no shift or the route has no driver).
func linkShift(db querier, routeID int64, driver *int64, day string) error {
	var shift any
	if driver != nil {
		var id int64
		err := db.QueryRow(`SELECT id FROM shifts WHERE driver_id=? AND status<>'cancelled' AND starts_at>=? AND starts_at<? ORDER BY starts_at LIMIT 1`,
			*driver, stamp(localInstant(day, 0)), stamp(localInstant(nextDay(day), 0))).Scan(&id)
		if err == nil {
			shift = id
		} else if err != sql.ErrNoRows {
			return err
		}
	}
	_, err := db.Exec("UPDATE routes SET shift_id=? WHERE id=?", shift, routeID)
	return err
}

// checkCrew validates a driver and a vehicle id; unknown or inactive is 422 on the field. A
// vehicle in the workshop is allowed on a draft: the planning engine reports it.
func (c *Ctx) checkCrew(driver, vehicle *int64) error {
	if driver != nil {
		var active bool
		err := c.db.QueryRow("SELECT active FROM drivers WHERE id=?", *driver).Scan(&active)
		if err == sql.ErrNoRows {
			return fieldProblem("driverId", "There is no such driver.", "Det finnes ingen slik sjåfør.")
		}
		if err != nil {
			return err
		}
		if !active {
			return fieldProblem("driverId", "That driver is no longer active.", "Sjåføren er ikke lenger aktiv.")
		}
	}
	if vehicle != nil {
		var n int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM vehicles WHERE id=?", *vehicle).Scan(&n); err != nil {
			return err
		}
		if n == 0 {
			return fieldProblem("vehicleId", "There is no such vehicle.", "Det finnes ingen slik bil.")
		}
	}
	return nil
}

// departure turns a Unix millisecond instant into the stored text, 422 when it is not on the day.
func departure(day string, ms int64) (string, error) {
	t := time.UnixMilli(ms)
	min := localMinOn(day, stamp(t))
	if min < 0 || min >= 1440 {
		return "", fieldProblem("departsAt", "The departure must be on the route's day.", "Avreisen må være på rutens dag.")
	}
	return stamp(t), nil
}

// routeCreate is POST /api/routes.
func (s *Server) routeCreate(c *Ctx) (any, error) {
	var in struct {
		DepotID   int64  `json:"depotId"`
		PlannedOn string `json:"plannedOn"`
		DriverID  *int64 `json:"driverId"`
		VehicleID *int64 `json:"vehicleId"`
		DepartsAt *int64 `json:"departsAt"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var code string
	err := c.db.QueryRow("SELECT code FROM depots WHERE id=?", in.DepotID).Scan(&code)
	if err == sql.ErrNoRows {
		return nil, fieldProblem("depotId", "Choose a depot.", "Velg et depot.")
	}
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(in.DepotID); err != nil {
		return nil, err
	}
	if !isDate(in.PlannedOn) {
		return nil, fieldProblem("plannedOn", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	if in.PlannedOn < s.today() {
		return nil, fieldProblem("plannedOn", "A route cannot be planned for a day that has passed.", "En rute kan ikke planlegges for en dag som er gått.")
	}
	if err := c.checkCrew(in.DriverID, in.VehicleID); err != nil {
		return nil, err
	}
	departs := ""
	if in.DepartsAt != nil {
		if departs, err = departure(in.PlannedOn, *in.DepartsAt); err != nil {
			return nil, err
		}
	}
	id, routeCode, err := c.newDraft(in.DepotID, code, in.PlannedOn, in.DriverID, in.VehicleID, departs)
	if err != nil {
		return nil, err
	}
	c.audit("route.create", "route", id, "Created route "+routeCode, nil)
	c.Status = 201
	return c.routeDetailOf(id)
}

// newDraft inserts an empty draft route with the next code of the depot and day, links the
// driver's shift and computes it.
func (c *Ctx) newDraft(depotID int64, depotCode, day string, driver, vehicle *int64, departs string) (int64, string, error) {
	prefix := fmt.Sprintf("%s-%s-", depotCode, routeTag(day))
	var n int
	if err := c.db.QueryRow("SELECT COALESCE(MAX(CAST(SUBSTR(code,?) AS INTEGER)),0)+1 FROM routes WHERE code LIKE ?", len(prefix)+1, prefix+"%").Scan(&n); err != nil {
		return 0, "", err
	}
	now := stamp(c.now())
	routeCode := fmt.Sprintf("%s%02d", prefix, n)
	res, err := c.db.Exec(`INSERT INTO routes(code,depot_id,planned_on,driver_id,vehicle_id,status,departs_at,created_at,updated_at) VALUES(?,?,?,?,?,'draft',?,?,?)`,
		routeCode, depotID, day, driver, vehicle, departs, now, now)
	if err != nil {
		return 0, "", err
	}
	id, _ := res.LastInsertId()
	if err := linkShift(c.db, id, driver, day); err != nil {
		return 0, "", err
	}
	if _, err := recomputeRoute(c.db, id, c.now()); err != nil {
		return 0, "", err
	}
	return id, routeCode, nil
}

// routeUpdate is PUT /api/routes/{id}: driver, vehicle, departure, note. Beyond published the
// header does not change (the reassign resolution of F14 is the way).
func (s *Server) routeUpdate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version   int     `json:"version"`
		DriverID  optID   `json:"driverId"`
		VehicleID optID   `json:"vehicleId"`
		DepartsAt optID   `json:"departsAt"`
		Note      *string `json:"note"`
		Strict    bool    `json:"strict"` // refuse a draft too when the change breaks a hard rule (D4)
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	r, err := c.planRoute(id)
	if err != nil {
		return nil, err
	}
	if err := checkVersion(r, in.Version); err != nil {
		return nil, err
	}
	if r.Status != "draft" && r.Status != "published" {
		return nil, wrongState("Route "+r.Code+" is "+r.Status+": its crew can only change through a resolution.",
			"Rute "+r.Code+" er "+r.Status+": mannskapet kan bare endres gjennom en løsning.")
	}
	if err := c.checkCrew(in.DriverID.ID, in.VehicleID.ID); err != nil {
		return nil, err
	}
	now := stamp(c.now())
	if in.DriverID.Set {
		if _, err := c.db.Exec("UPDATE routes SET driver_id=? WHERE id=?", in.DriverID.ID, id); err != nil {
			return nil, err
		}
		if _, err := c.db.Exec("UPDATE stops SET driver_id=? WHERE route_id=? AND status='pending'", in.DriverID.ID, id); err != nil {
			return nil, err
		}
		if err := linkShift(c.db, id, in.DriverID.ID, r.PlannedOn); err != nil {
			return nil, err
		}
		if !in.DepartsAt.Set { // the default departure follows the new shift
			if _, err := c.db.Exec("UPDATE routes SET departs_at='' WHERE id=?", id); err != nil {
				return nil, err
			}
		}
	}
	if in.VehicleID.Set {
		if _, err := c.db.Exec("UPDATE routes SET vehicle_id=? WHERE id=?", in.VehicleID.ID, id); err != nil {
			return nil, err
		}
	}
	if in.DepartsAt.Set {
		departs := ""
		if in.DepartsAt.ID != nil {
			if departs, err = departure(r.PlannedOn, *in.DepartsAt.ID); err != nil {
				return nil, err
			}
		}
		if _, err := c.db.Exec("UPDATE routes SET departs_at=? WHERE id=?", departs, id); err != nil {
			return nil, err
		}
	}
	if in.Note != nil {
		if _, err := c.db.Exec("UPDATE routes SET note=?,updated_at=? WHERE id=?", *in.Note, now, id); err != nil {
			return nil, err
		}
	}
	p, err := c.saveRoute(r)
	if err != nil {
		return nil, err
	}
	if in.Strict && p.Hard > r.HardViol {
		return nil, notFeasible(r.Code, p)
	}
	c.audit("route.update", "route", id, "Changed route "+r.Code, nil)
	return c.routeDetailOf(id)
}

// routeDelete is DELETE /api/routes/{id}: an empty draft only.
func (s *Server) routeDelete(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	r, err := c.planRoute(id)
	if err != nil {
		return nil, err
	}
	var stops int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM stops WHERE route_id=?", id).Scan(&stops); err != nil {
		return nil, err
	}
	if r.Status != "draft" || stops > 0 {
		return nil, wrongState("Only an empty draft can be deleted. Cancel the route instead.", "Bare et tomt utkast kan slettes. Avlys ruten i stedet.")
	}
	if _, err := c.db.Exec("UPDATE exceptions SET route_id=NULL WHERE route_id=?", id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec("DELETE FROM routes WHERE id=?", id); err != nil {
		return nil, err
	}
	if err := recomputeStats(c.db, r.PlannedOn, r.DepotID); err != nil {
		return nil, err
	}
	c.audit("route.delete", "route", id, "Deleted draft route "+r.Code, nil)
	return nil, nil
}

type crewRow struct {
	ID    int64  `json:"id"`
	Name  string `json:"name"`
	Free  bool   `json:"free"`
	Why   string `json:"reason,omitempty"` // onRoute, absent, inactive, workshop, retired, workOrder
	Route string `json:"route,omitempty"`  // the route that holds it
	// A vehicle's capacity and equipment, so the sequence editor can put fitting ones first.
	CapacityG int  `json:"capacityG,omitempty"`
	Cooled    bool `json:"cooled,omitempty"`
	TailLift  bool `json:"tailLift,omitempty"`
	Regulated bool `json:"regulated,omitempty"`
}

type dayMinutes struct {
	Drive   int `json:"driveMin"`
	Service int `json:"serviceMin"`
	Wait    int `json:"waitMin"`
	Break   int `json:"breakMin"`
}

type dayRoute struct {
	routeRow
	Violations []Violation `json:"violations"`
	Minutes    dayMinutes  `json:"minutes"`
}

// planDay is GET /api/plan/{date}?depot=: the day's routes with their violations and minutes,
// the unplanned orders (at most 500), and the depot's drivers and vehicles with the reason when
// one is not free.
func (s *Server) planDay(c *Ctx) (any, error) {
	day := c.r.PathValue("date")
	if !isDate(day) {
		return nil, fieldProblem("date", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	depot := int64(0)
	if raw := c.r.URL.Query().Get("depot"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 1 {
			return nil, fieldProblem("depot", "Must be a record id.", "Må være en post-id.")
		}
		depot = n
	} else if len(c.u.Depots) > 0 {
		depot = c.u.Depots[0]
	} else if err := c.db.QueryRow("SELECT MIN(id) FROM depots").Scan(&depot); err != nil {
		return nil, err
	}
	out := map[string]any{"date": day, "depotId": depot}
	routes := []dayRoute{}
	if c.u.Role != "driver" {
		rows, err := c.db.Query("SELECT "+routeColumns+" FROM "+routeFrom+" WHERE r.planned_on=? AND r.depot_id=? AND r.status<>'cancelled' ORDER BY r.code", day, depot)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			r, err := scanRoute(rows)
			if err != nil {
				rows.Close()
				return nil, err
			}
			routes = append(routes, dayRoute{routeRow: r})
		}
		rows.Close()
		for i := range routes {
			p, err := routePlan(c.db, routes[i].ID)
			if err != nil {
				return nil, err
			}
			routes[i].Violations = p.Violations
			routes[i].Minutes = dayMinutes{p.DriveMin, p.ServiceMin, p.WaitMin, p.BreakMin}
		}
	}
	out["routes"] = routes
	unplanned := []order{}
	var total int
	drivers, vehicles := []crewRow{}, []crewRow{}
	if c.u.Role != "driver" {
		if err := c.db.QueryRow("SELECT COUNT(*) FROM orders WHERE depot_id=? AND due_on=? AND status='new'", depot, day).Scan(&total); err != nil {
			return nil, err
		}
		rows, err := c.db.Query("SELECT "+orderColumns+" FROM "+orderFrom+" WHERE o.depot_id=? AND o.due_on=? AND o.status='new' ORDER BY o.window_from_min,o.id LIMIT 500", depot, day)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			o, err := scanOrder(rows)
			if err != nil {
				rows.Close()
				return nil, err
			}
			unplanned = append(unplanned, o)
		}
		rows.Close()
		if drivers, err = c.crewOf(day, depot, "driver"); err != nil {
			return nil, err
		}
		if vehicles, err = c.crewOf(day, depot, "vehicle"); err != nil {
			return nil, err
		}
	}
	out["unplanned"], out["unplannedTotal"], out["drivers"], out["vehicles"] = unplanned, total, drivers, vehicles
	// the daily driving limit of a regulated vehicle, for the sequence editor's meter
	var maxDaily int
	if err := c.db.QueryRow("SELECT max_daily_drive_min FROM planning_rules WHERE id=1").Scan(&maxDaily); err != nil {
		return nil, err
	}
	out["maxDailyDriveMin"] = maxDaily
	return out, nil
}

// crewOf lists a depot's drivers or vehicles for a day with the reason one is not free.
func (c *Ctx) crewOf(day string, depot int64, kind string) ([]crewRow, error) {
	var query string
	if kind == "driver" {
		query = `SELECT d.id,d.name,d.active,
			EXISTS(SELECT 1 FROM driver_absences a WHERE a.driver_id=d.id AND a.from_on<=? AND a.to_on>=?),
			'',0,COALESCE((SELECT r.code FROM routes r WHERE r.driver_id=d.id AND r.planned_on=? AND r.status<>'cancelled' LIMIT 1),''),0,0,0,0
			FROM drivers d WHERE d.depot_id=? ORDER BY d.name,d.id`
	} else {
		query = `SELECT v.id,v.plate,1,0,v.status,
			EXISTS(SELECT 1 FROM work_orders w WHERE w.vehicle_id=v.id AND w.status<>'cancelled' AND w.from_on<=? AND w.to_on>=?),
			COALESCE((SELECT r.code FROM routes r WHERE r.vehicle_id=v.id AND r.planned_on=? AND r.status<>'cancelled' LIMIT 1),''),
			v.capacity_g,v.cooled,v.tail_lift,v.regulated
			FROM vehicles v WHERE v.depot_id=? ORDER BY v.plate,v.id`
	}
	rows, err := c.db.Query(query, day, day, day, depot)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []crewRow{}
	for rows.Next() {
		var r crewRow
		var active, flag bool
		var status string
		var spare int
		if kind == "driver" {
			if err := rows.Scan(&r.ID, &r.Name, &active, &flag, &status, &spare, &r.Route, &r.CapacityG, &r.Cooled, &r.TailLift, &r.Regulated); err != nil {
				return nil, err
			}
		} else {
			if err := rows.Scan(&r.ID, &r.Name, &active, &spare, &status, &flag, &r.Route, &r.CapacityG, &r.Cooled, &r.TailLift, &r.Regulated); err != nil {
				return nil, err
			}
		}
		switch {
		case kind == "driver" && !active:
			r.Why = "inactive"
		case kind == "driver" && flag:
			r.Why = "absent"
		case kind == "vehicle" && (status == "workshop" || status == "retired"):
			r.Why = status
		case kind == "vehicle" && flag:
			r.Why = "workOrder"
		case r.Route != "":
			r.Why = "onRoute"
		}
		r.Free = r.Why == ""
		if r.Why != "onRoute" {
			r.Route = ""
		}
		out = append(out, r)
	}
	return out, rows.Err()
}
