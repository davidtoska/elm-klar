package main

import klar "github.com/davidtoska/elm-klar/klar-go"

type change = klar.Change

// lastAuditID is the id the client's change poll compares with.
func lastAuditID(db DB) int64 {
	var id int64
	_ = db.QueryRow(`SELECT COALESCE(MAX(id),0) FROM klar_audit`).Scan(&id)
	return id
}
