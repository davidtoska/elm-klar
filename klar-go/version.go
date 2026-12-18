package klar

import (
	"fmt"
	"strings"
)

// Conflict returns a 409 Problem telling the client that the record was changed by someone
// else, carrying the latest representation of the record in Problem.Current so the client
// can present a conflict resolver.
func (c *Ctx[U]) Conflict(current any) *Problem {
	p := c.Fail(409, "conflict",
		"This record was changed by someone else. Review the latest version and try again.",
		"Posten ble endret av noen andre. Se over siste versjon og prøv igjen.")
	p.Current = current
	return p
}

// CheckVersion checks an optimistic-locking version against the stored version. An expected
// version below 1 returns a 422 validation Problem on "version"; a mismatch returns
// Ctx.Conflict(current); equality returns nil.
func (c *Ctx[U]) CheckVersion(expected, actual int64, current any) error {
	if expected < 1 {
		return c.Invalid("version", "Version must be 1 or more.", "Versjon må være 1 eller mer.")
	}
	if expected == actual {
		return nil
	}
	return c.Conflict(current)
}

// UpdateVersioned updates a single row guarded by its optimistic-locking version column
// (and optional tenant column), atomically incrementing version:
//
//	UPDATE <table> SET <setSQL>, version = version + 1
//	WHERE <idCol> = ? AND version = ? [AND <tenantCol> = ?]
//
// table, idCol and (when non-empty) tenantCol must be plain SQL identifiers, and setSQL
// must be a non-empty comma-separated assignment list without comments or statement
// terminators. It returns (true, nil) when one row was updated, or (false, nil) when zero
// rows matched (so the caller can reload the current record and answer Ctx.Conflict or
// Ctx.NotFound).
func UpdateVersioned(db DB, table, idCol string, id any, expectedVersion int64, tenantCol string, tenantID int64, setSQL string, setArgs ...any) (bool, error) {
	if db == nil {
		return false, fmt.Errorf("klar: UpdateVersioned db is nil")
	}
	if !isSQLIdent(table) {
		return false, fmt.Errorf("klar: UpdateVersioned invalid table identifier %q", table)
	}
	if !isSQLIdent(idCol) {
		return false, fmt.Errorf("klar: UpdateVersioned invalid id column identifier %q", idCol)
	}
	if tenantCol != "" && !isSQLIdent(tenantCol) {
		return false, fmt.Errorf("klar: UpdateVersioned invalid tenant column identifier %q", tenantCol)
	}
	trimmed := strings.TrimSpace(setSQL)
	if trimmed == "" || strings.HasSuffix(trimmed, ",") || strings.Contains(trimmed, ";") || strings.Contains(trimmed, "--") || strings.Contains(trimmed, "/*") || strings.Contains(trimmed, "*/") {
		return false, fmt.Errorf("klar: UpdateVersioned invalid setSQL %q", setSQL)
	}
	if expectedVersion < 1 {
		return false, nil
	}
	query := "UPDATE " + table + " SET " + trimmed + ", version = version + 1 WHERE " + idCol + " = ? AND version = ?"
	args := make([]any, 0, len(setArgs)+3)
	args = append(args, setArgs...)
	args = append(args, id, expectedVersion)
	if tenantCol != "" {
		query += " AND " + tenantCol + " = ?"
		args = append(args, tenantID)
	}
	res, err := db.Exec(query, args...)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return false, err
	}
	return n == 1, nil
}

// isSQLIdent checks that s is a strict ASCII SQL identifier: [A-Za-z_][A-Za-z0-9_]{0,63}.
func isSQLIdent(s string) bool {
	if len(s) == 0 || len(s) > 64 {
		return false
	}
	for i := 0; i < len(s); i++ {
		ch := s[i]
		letter := (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || ch == '_'
		digit := ch >= '0' && ch <= '9'
		if i == 0 && !letter {
			return false
		}
		if !letter && !digit {
			return false
		}
	}
	return true
}
