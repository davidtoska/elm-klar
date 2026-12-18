package klar

import (
	"fmt"
	"strings"
	"unicode"
)

// FTSIndex manages a SQLite FTS5 virtual table for full-text search alongside a
// domain table. Table and column names are validated once at construction time so
// no untrusted input can ever enter SQL identifiers.
type FTSIndex struct {
	table   string
	columns []string
}

// ftsReservedColumns are internal or virtual columns that cannot be named as user
// search columns in an FTS5 table.
var ftsReservedColumns = map[string]bool{
	"entity_id": true,
	"tenant_id": true,
	"rowid":     true,
	"rank":      true,
}

// isValidSQLIdent reports whether s is a plain ASCII SQL identifier
// (letter or underscore followed by letters, digits or underscores, up to 64 chars).
func isValidSQLIdent(s string) bool {
	if len(s) == 0 || len(s) > 64 {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		isLetter := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
		isDigit := c >= '0' && c <= '9'
		if i == 0 && !isLetter {
			return false
		}
		if !isLetter && !isDigit {
			return false
		}
	}
	return true
}

// isValidQualifiedIdent reports whether s is a plain column name or table.column pair.
func isValidQualifiedIdent(s string) bool {
	if left, right, ok := strings.Cut(s, "."); ok {
		return isValidSQLIdent(left) && isValidSQLIdent(right)
	}
	return isValidSQLIdent(s)
}

// NewFTSIndex defines an FTS5 search index over the given virtual table name and
// indexed text columns. Every identifier is strictly validated; invalid names,
// reserved columns (entity_id, tenant_id, rowid, rank), duplicates or an empty
// column list return an error.
func NewFTSIndex(tableName string, columns ...string) (*FTSIndex, error) {
	if !isValidSQLIdent(tableName) {
		return nil, fmt.Errorf("klar: invalid FTS table name %q", tableName)
	}
	if len(columns) == 0 {
		return nil, fmt.Errorf("klar: FTS index %q needs at least one column", tableName)
	}
	seen := make(map[string]bool, len(columns))
	cols := make([]string, len(columns))
	for i, col := range columns {
		if !isValidSQLIdent(col) {
			return nil, fmt.Errorf("klar: invalid FTS column name %q", col)
		}
		lower := strings.ToLower(col)
		if ftsReservedColumns[lower] {
			return nil, fmt.Errorf("klar: FTS column name %q is reserved", col)
		}
		if lower == strings.ToLower(tableName) {
			return nil, fmt.Errorf("klar: FTS column name %q cannot match table name", col)
		}
		if seen[lower] {
			return nil, fmt.Errorf("klar: duplicate FTS column name %q", col)
		}
		seen[lower] = true
		cols[i] = col
	}
	return &FTSIndex{table: tableName, columns: cols}, nil
}

// Table returns the validated FTS5 virtual table name.
func (f *FTSIndex) Table() string { return f.table }

// Columns returns a copy of the validated indexed column names.
func (f *FTSIndex) Columns() []string { return append([]string(nil), f.columns...) }

// Ensure creates the FTS5 virtual table if it does not already exist, configured
// with unicode61 and diacritic removal so Norwegian and accented characters match.
func (f *FTSIndex) Ensure(db DB) error {
	stmt := fmt.Sprintf(
		"CREATE VIRTUAL TABLE IF NOT EXISTS %s USING fts5(entity_id UNINDEXED, tenant_id UNINDEXED, %s, tokenize='unicode61 remove_diacritics 2')",
		f.table,
		strings.Join(f.columns, ", "),
	)
	_, err := db.Exec(stmt)
	return err
}

// Upsert replaces the indexed text for one entity inside a tenant. values must
// match the number and order of columns passed to NewFTSIndex.
func (f *FTSIndex) Upsert(db DB, tenantID int64, entityID any, values ...string) error {
	if len(values) != len(f.columns) {
		return fmt.Errorf("klar: FTS index %q expects %d values, got %d", f.table, len(f.columns), len(values))
	}
	normID, err := auditID(entityID)
	if err != nil {
		return err
	}
	if _, err := db.Exec("DELETE FROM "+f.table+" WHERE tenant_id = ? AND entity_id = ?", tenantID, normID); err != nil {
		return err
	}
	placeholders := strings.TrimSuffix(strings.Repeat("?,", len(f.columns)+2), ",")
	stmt := fmt.Sprintf(
		"INSERT INTO %s(entity_id, tenant_id, %s) VALUES(%s)",
		f.table,
		strings.Join(f.columns, ", "),
		placeholders,
	)
	args := make([]any, 0, len(f.columns)+2)
	args = append(args, normID, tenantID)
	for _, v := range values {
		args = append(args, v)
	}
	_, err = db.Exec(stmt, args...)
	return err
}

// Delete removes one entity from the FTS5 index for the given tenant.
func (f *FTSIndex) Delete(db DB, tenantID int64, entityID any) error {
	normID, err := auditID(entityID)
	if err != nil {
		return err
	}
	_, err = db.Exec("DELETE FROM "+f.table+" WHERE tenant_id = ? AND entity_id = ?", tenantID, normID)
	return err
}

// maxFTSTokens caps the number of search tokens produced by SanitizeFTSQuery.
const (
	maxFTSTokens   = 20
	maxFTSTokenLen = 64
)

// SanitizeFTSQuery turns raw user search input into a safe FTS5 prefix query.
// Only Unicode letters, combining marks (for NFD accented text), and digits are kept
// as token characters; quotes, operators, column filters and punctuation are stripped and
// each token is double-quoted with a trailing prefix wildcard so FTS5 keywords (AND, OR,
// NOT, NEAR) are matched as ordinary words and never cause syntax errors or injection.
func SanitizeFTSQuery(raw string) string {
	var tokens []string
	var cur strings.Builder
	runeLen := 0
	flush := func() {
		if cur.Len() > 0 && len(tokens) < maxFTSTokens {
			tokens = append(tokens, `"`+cur.String()+`"*`)
		}
		cur.Reset()
		runeLen = 0
	}
	for _, r := range raw {
		if unicode.IsLetter(r) || unicode.IsDigit(r) || (runeLen > 0 && unicode.IsMark(r)) {
			if runeLen < maxFTSTokenLen {
				cur.WriteRune(r)
				runeLen++
			}
		} else {
			flush()
		}
	}
	flush()
	return strings.Join(tokens, " ")
}

// Apply adds an FTS5 match condition to l when query contains at least one
// searchable token. idColumn must be a valid SQL column or alias.column
// identifier (otherwise Apply panics as a programming error). When tenantID is
// positive, the subquery is restricted to that tenant.
func (f *FTSIndex) Apply(l *List, idColumn string, tenantID int64, query string) {
	if !isValidQualifiedIdent(idColumn) {
		panic("klar: FTSIndex.Apply invalid idColumn " + idColumn)
	}
	q := SanitizeFTSQuery(query)
	if q == "" {
		return
	}
	if tenantID > 0 {
		l.Where(
			idColumn+" IN (SELECT entity_id FROM "+f.table+" WHERE tenant_id = ? AND "+f.table+" MATCH ?)",
			tenantID, q,
		)
		return
	}
	l.Where(
		idColumn+" IN (SELECT entity_id FROM "+f.table+" WHERE "+f.table+" MATCH ?)",
		q,
	)
}
