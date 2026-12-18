package klar

import (
	"fmt"
	"strings"
)

const countersSchema = `
CREATE TABLE IF NOT EXISTS klar_counters(
  tenant_id INTEGER NOT NULL DEFAULT 0,
  series TEXT NOT NULL,
  last_value INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY(tenant_id, series)
);
`

// EnsureCounters creates the klar_counters table if it does not already exist.
func EnsureCounters(db DB) error {
	if db == nil {
		return fmt.Errorf("klar: EnsureCounters db is nil")
	}
	_, err := db.Exec(countersSchema)
	return err
}

// NextCounter atomically increments and returns the next value (starting at 1) for the
// given (tenantID, series) counter. Pass Ctx.DB to participate in the active transaction.
func NextCounter(db DB, tenantID int64, series string) (int64, error) {
	if db == nil {
		return 0, fmt.Errorf("klar: NextCounter db is nil")
	}
	if tenantID < 0 {
		return 0, fmt.Errorf("klar: NextCounter tenantID must be >= 0, got %d", tenantID)
	}
	series = strings.TrimSpace(series)
	if len(series) < 1 || len(series) > 80 {
		return 0, fmt.Errorf("klar: NextCounter series must be 1 to 80 characters, got %q", series)
	}
	var val int64
	err := db.QueryRow(`
		INSERT INTO klar_counters(tenant_id, series, last_value)
		VALUES(?, ?, 1)
		ON CONFLICT(tenant_id, series) DO UPDATE SET last_value = last_value + 1
		RETURNING last_value`,
		tenantID, series,
	).Scan(&val)
	if err != nil {
		return 0, err
	}
	return val, nil
}

// NextNumber atomically generates the next formatted number in a tenant-scoped series,
// zero-padded to width digits (for example NextNumber(db, 1, "INV-2026", 4) or
// NextNumber(db, 1, "INV-2026-", 4) -> "INV-2026-0001"). A hyphen is placed between prefix
// and the digits unless prefix already ends with '-', '/', '_' or '#'.
func NextNumber(db DB, tenantID int64, prefix string, width int) (string, error) {
	prefix = strings.TrimSpace(prefix)
	if len(prefix) < 1 || len(prefix) > 64 {
		return "", fmt.Errorf("klar: NextNumber prefix must be 1 to 64 characters, got %q", prefix)
	}
	if width < 1 || width > 18 {
		return "", fmt.Errorf("klar: NextNumber width must be 1 to 18, got %d", width)
	}
	n, err := NextCounter(db, tenantID, prefix)
	if err != nil {
		return "", err
	}
	sep := "-"
	last := prefix[len(prefix)-1]
	if last == '-' || last == '/' || last == '_' || last == '#' {
		sep = ""
	}
	return fmt.Sprintf("%s%s%0*d", prefix, sep, width, n), nil
}

// NextNumber generates the next formatted number for prefix in the request's tenant using
// Ctx.DB, so it rolls back if the surrounding change fails.
func (c *Ctx[U]) NextNumber(prefix string, width int) (string, error) {
	return NextNumber(c.DB, c.Tenant(), prefix, width)
}
