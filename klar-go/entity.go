package klar

import (
	"database/sql/driver"
	"encoding/json"
	"fmt"
	"strconv"
)

// ID is a typed integer record identifier. Using ID[Customer] vs ID[Order] lets
// the Go compiler prevent accidentally passing one entity's ID for another while
// still serializing as a plain JSON integer and scanning from SQLite INTEGER columns.
type ID[T any] int64

// MarshalJSON writes ID as a plain JSON integer.
func (id ID[T]) MarshalJSON() ([]byte, error) {
	return json.Marshal(int64(id))
}

// UnmarshalJSON reads a plain JSON integer into ID.
func (id *ID[T]) UnmarshalJSON(data []byte) error {
	var n int64
	if err := json.Unmarshal(data, &n); err != nil {
		return err
	}
	*id = ID[T](n)
	return nil
}

// Value implements driver.Valuer so ID[T] can be passed directly as a SQL argument.
func (id ID[T]) Value() (driver.Value, error) {
	return int64(id), nil
}

// Scan implements sql.Scanner so ID[T] can be scanned directly from SQLite rows.
func (id *ID[T]) Scan(src any) error {
	switch v := src.(type) {
	case nil:
		*id = 0
		return nil
	case int64:
		*id = ID[T](v)
		return nil
	case int:
		*id = ID[T](v)
		return nil
	case []byte:
		n, err := strconv.ParseInt(string(v), 10, 64)
		if err != nil {
			return err
		}
		*id = ID[T](n)
		return nil
	case string:
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			return err
		}
		*id = ID[T](n)
		return nil
	default:
		return fmt.Errorf("klar: cannot scan %T into ID", src)
	}
}

// Money represents a monetary amount in minor currency units (e.g. øre or cents)
// paired with a 3-letter ISO 4217 currency code (e.g. "NOK", "EUR", "USD").
type Money struct {
	Amount   int64  `json:"amount"`
	Currency string `json:"currency"`
}

// Meta holds the standard envelope metadata shared by every composable Entity.
// Only fields backed by enabled traits are populated; unused fields omit cleanly.
type Meta struct {
	ID         int64  `json:"id"`
	Version    int64  `json:"version,omitempty"`
	TenantID   int64  `json:"tenantId,omitempty"`
	OwnerID    int64  `json:"ownerId,omitempty"`
	Position   int64  `json:"position,omitempty"`
	Status     string `json:"status,omitempty"`
	CreatedAt  string `json:"createdAt,omitempty"`
	CreatedBy  string `json:"createdBy,omitempty"`
	UpdatedAt  string `json:"updatedAt,omitempty"`
	UpdatedBy  string `json:"updatedBy,omitempty"`
	ArchivedAt string `json:"archivedAt,omitempty"`
	ArchivedBy string `json:"archivedBy,omitempty"`
}

// Entity is the standard JSON envelope pairing common metadata with an entity's
// domain-specific fields.
type Entity[T any] struct {
	Meta   Meta `json:"meta"`
	Fields T    `json:"fields"`
}

// Trait is a composable capability attached to a ResourceSpec.
type Trait uint32

const (
	// TraitIdentity adds the primary key column (id). Always enabled on resources.
	TraitIdentity Trait = 1 << iota
	// TraitVersioned adds optimistic concurrency control (version) with 409 conflict checks.
	TraitVersioned
	// TraitTimestamps adds created_at, created_by, updated_at, updated_by audit columns.
	TraitTimestamps
	// TraitTenant scopes every query and write to tenant_id.
	TraitTenant
	// TraitArchivable adds soft-archival (archived_at, archived_by) with archive/restore routes.
	TraitArchivable
	// TraitOwned adds owner_id tracking and filtering.
	TraitOwned
	// TraitOrdered adds an integer position column for manual ordering.
	TraitOrdered
	// TraitStatus adds a status column with filtering and sorting.
	TraitStatus
)

// Has reports whether t includes all bits in flag.
func (t Trait) Has(flag Trait) bool {
	return t&flag == flag
}

// Names returns the canonical names of all traits enabled in t.
func (t Trait) Names() []string {
	ordered := []struct {
		flag Trait
		name string
	}{
		{TraitIdentity, "identity"},
		{TraitVersioned, "versioned"},
		{TraitTimestamps, "timestamps"},
		{TraitTenant, "tenant"},
		{TraitArchivable, "archivable"},
		{TraitOwned, "owned"},
		{TraitOrdered, "ordered"},
		{TraitStatus, "status"},
	}
	out := make([]string, 0, len(ordered))
	for _, item := range ordered {
		if t.Has(item.flag) {
			out = append(out, item.name)
		}
	}
	return out
}
