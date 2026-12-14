package main

import (
	"time"
)

// clock returns the server's notion of now: the real time unless --clock set another start.
func (a *application) clock() time.Time {
	if a.now != nil {
		return a.now()
	}
	return time.Now()
}

// healthRoute answers GET api/health: it needs no session and runs SELECT 1.
func healthRoute(c *Ctx) (any, error) {
	var one int
	if err := c.tx.QueryRow("SELECT 1").Scan(&one); err != nil || one != 1 {
		return nil, newProblem(503, "unavailable", c.say("databaseDown"))
	}
	return object{"status": "ok", "app": "northstar", "schema": schemaVersion}, nil
}

// zonesRoute answers GET api/zones.
func zonesRoute(c *Ctx) (any, error) {
	return object{"items": zoneList(c.now())}, nil
}

// zoneRoute answers GET api/zones/<name>; the name holds slashes (Europe/Oslo).
func zoneRoute(c *Ctx) (any, error) {
	eras, ok := zoneEras(c.params["name"])
	if !ok {
		return nil, newProblem(404, "notFound", c.say("unknownZone"))
	}
	return eras, nil
}
