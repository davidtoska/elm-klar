package klar

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/mail"
	"reflect"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
)

type fieldKind int

const (
	fieldKindString fieldKind = iota
	fieldKindInt
	fieldKindID
	fieldKindFloat
	fieldKindBool
	fieldKindMoney
	fieldKindOptString
	fieldKindOptInt
	fieldKindOptBool
)

type resourceField struct {
	index      int // struct field index on T
	goName     string
	jsonName   string
	sqlCol     string
	kind       fieldKind
	contractTy string
	required   bool
	hasMin     bool
	minVal     int64
	hasMax     bool
	maxVal     int64
	email      bool
	readOnly   bool
	detailOnly bool
	hidden     bool
	sortable   bool
	searchable bool
	filterable bool
	enum       []string
}

// FieldContract describes one publicly exposed field of a ResourceSpec for
// automated Go-to-Elm contract verification.
type FieldContract struct {
	Name       string   `json:"name"`
	JSONName   string   `json:"jsonName"`
	Type       string   `json:"type"`
	Required   bool     `json:"required,omitempty"`
	Min        *int64   `json:"min,omitempty"`
	Max        *int64   `json:"max,omitempty"`
	Email      bool     `json:"email,omitempty"`
	ReadOnly   bool     `json:"readOnly,omitempty"`
	DetailOnly bool     `json:"detailOnly,omitempty"`
	Sortable   bool     `json:"sortable,omitempty"`
	Searchable bool     `json:"searchable,omitempty"`
	Filterable bool     `json:"filterable,omitempty"`
	Enum       []string `json:"enum,omitempty"`
}

// ResourceContract is the JSON-serializable schema descriptor of a ResourceSpec.
type ResourceContract struct {
	Table  string          `json:"table"`
	Path   string          `json:"path"`
	Traits []string        `json:"traits"`
	Fields []FieldContract `json:"fields"`
}

// ResourceSpec holds the startup-parsed metadata of a composable entity resource.
// Struct tags on T are reflected once in NewResource and reused for every request.
type ResourceSpec[T any] struct {
	table      string
	pathPrefix string
	traits     Trait
	typ        reflect.Type
	fields     []resourceField
	byJSON     map[string]*resourceField
}

// ResourceOptions configures permissions, defaults, contract exposure, and domain
// hooks when mounting a ResourceSpec onto an App.
type ResourceOptions[U Account, T any] struct {
	ReadPermission   string
	WritePermission  string
	EntityName       string // audit entity name; defaults to singularized table name
	DefaultSort      string // JSON field name or "id"
	DefaultDesc      bool
	DefaultStatus    string // default status on create when TraitStatus is enabled
	AllowInputOwner  bool   // opt-in: allow client JSON to set ownerId when TraitOwned is enabled (default false)
	AllowInputStatus bool   // opt-in: allow client JSON to set status when TraitStatus is enabled (default false)
	ExposeContract   bool   // registers GET <pathPrefix>/_contract
	// ScopeList is called on GET <prefix> before c.Page so callers can enforce record-level
	// visibility (for example platform.ResourceScopeList). Returning an error aborts the list.
	ScopeList func(c *Ctx[U], l *List) error
	// ScopeRecord is called after loading an existing record on GET/{id}, PUT/{id},
	// POST/{id}/archive and POST/{id}/restore so callers can enforce record-level access
	// (for example platform.ResourceScopeRecord). Returning an error (such as c.NotFound()
	// or c.Fail(403, ...)) aborts the request.
	ScopeRecord func(c *Ctx[U], id int64, meta Meta, item T) error
	Validate    func(c *Ctx[U], isCreate bool, fields *T, errs *Fields)
	BeforeSave  func(c *Ctx[U], isCreate bool, meta *Meta, fields *T) error
	AfterSave   func(c *Ctx[U], isCreate bool, entity Entity[T]) error
}

var (
	moneyReflectType = reflect.TypeFor[Money]()
	klarPkgPath      = reflect.TypeFor[Meta]().PkgPath()
)

// NewResource parses the klar:"..." struct tags on T once and validates all SQL
// identifiers, column mappings, and tag options. TraitIdentity is always enabled.
func NewResource[T any](table, pathPrefix string, traits ...Trait) (*ResourceSpec[T], error) {
	t := reflect.TypeFor[T]()
	if t.Kind() != reflect.Struct {
		return nil, fmt.Errorf("klar: NewResource type parameter must be a struct, got %s", t.Kind())
	}
	if !isValidSQLIdent(table) {
		return nil, fmt.Errorf("klar: invalid resource table name %q", table)
	}
	pathPrefix = strings.TrimRight(strings.TrimSpace(pathPrefix), "/")
	if !strings.HasPrefix(pathPrefix, "/api/") || len(pathPrefix) <= len("/api/") {
		return nil, fmt.Errorf("klar: resource pathPrefix must start with /api/, got %q", pathPrefix)
	}

	combined := TraitIdentity
	for _, tr := range traits {
		combined |= tr
	}

	traitCols := traitColumnSet(combined)
	spec := &ResourceSpec[T]{
		table:      table,
		pathPrefix: pathPrefix,
		traits:     combined,
		typ:        t,
		byJSON:     make(map[string]*resourceField),
	}

	seenSQL := make(map[string]bool)
	for col := range traitCols {
		seenSQL[col] = true
	}

	for i := 0; i < t.NumField(); i++ {
		sf := t.Field(i)
		if !sf.IsExported() {
			continue
		}
		tag := sf.Tag.Get("klar")
		if tag == "-" {
			continue
		}
		rf, err := parseResourceField(i, sf, tag)
		if err != nil {
			return nil, fmt.Errorf("klar: resource %q field %s: %w", table, sf.Name, err)
		}
		if _, dup := spec.byJSON[rf.jsonName]; dup {
			return nil, fmt.Errorf("klar: resource %q duplicate JSON field %q", table, rf.jsonName)
		}
		for _, col := range rf.sqlColumns() {
			lower := strings.ToLower(col)
			if seenSQL[lower] {
				return nil, fmt.Errorf("klar: resource %q duplicate or trait-colliding SQL column %q", table, col)
			}
			seenSQL[lower] = true
		}
		spec.fields = append(spec.fields, rf)
	}

	for i := range spec.fields {
		spec.byJSON[spec.fields[i].jsonName] = &spec.fields[i]
	}
	return spec, nil
}

func parseResourceField(index int, sf reflect.StructField, tag string) (resourceField, error) {
	kind, contractTy, err := classifyFieldType(sf.Type)
	if err != nil {
		return resourceField{}, err
	}
	rf := resourceField{
		index:      index,
		goName:     sf.Name,
		kind:       kind,
		contractTy: contractTy,
	}

	if tag != "" {
		parts := strings.Split(tag, ",")
		for idx, raw := range parts {
			tok := strings.TrimSpace(raw)
			if tok == "" {
				continue
			}
			if k, v, hasEq := strings.Cut(tok, "="); hasEq {
				switch k {
				case "col":
					rf.sqlCol = v
				case "min":
					n, err := strconv.ParseInt(v, 10, 64)
					if err != nil {
						return resourceField{}, fmt.Errorf("invalid min=%q", v)
					}
					rf.hasMin, rf.minVal = true, n
				case "max":
					n, err := strconv.ParseInt(v, 10, 64)
					if err != nil {
						return resourceField{}, fmt.Errorf("invalid max=%q", v)
					}
					rf.hasMax, rf.maxVal = true, n
				case "enum":
					vals := strings.Split(v, "|")
					for _, ev := range vals {
						ev = strings.TrimSpace(ev)
						if ev != "" {
							rf.enum = append(rf.enum, ev)
						}
					}
					if len(rf.enum) == 0 {
						return resourceField{}, fmt.Errorf("empty enum directive")
					}
				default:
					return resourceField{}, fmt.Errorf("unknown tag directive %q", tok)
				}
				continue
			}

			switch tok {
			case "required":
				rf.required = true
			case "email":
				rf.email = true
			case "sort":
				rf.sortable = true
			case "search":
				rf.searchable = true
			case "filter":
				rf.filterable = true
			case "readonly":
				rf.readOnly = true
			case "detail":
				rf.detailOnly = true
			case "hidden":
				rf.hidden = true
			default:
				if idx == 0 && rf.jsonName == "" {
					rf.jsonName = tok
				} else {
					return resourceField{}, fmt.Errorf("unknown tag option %q", tok)
				}
			}
		}
	}

	if rf.jsonName == "" {
		if jt := sf.Tag.Get("json"); jt != "" && jt != "-" {
			name, _, _ := strings.Cut(jt, ",")
			if name != "" {
				rf.jsonName = name
			}
		}
	}
	if rf.jsonName == "" {
		rf.jsonName = lowerCamel(sf.Name)
	}
	if rf.sqlCol == "" {
		rf.sqlCol = toSnakeCase(sf.Name)
	}
	if !isValidSQLIdent(rf.sqlCol) {
		return resourceField{}, fmt.Errorf("invalid SQL column name %q", rf.sqlCol)
	}
	if rf.hasMin && rf.hasMax && rf.minVal > rf.maxVal {
		return resourceField{}, fmt.Errorf("min (%d) cannot exceed max (%d)", rf.minVal, rf.maxVal)
	}
	if rf.searchable && rf.kind != fieldKindString && rf.kind != fieldKindOptString {
		return resourceField{}, fmt.Errorf("search is only supported on string fields")
	}
	if rf.email && rf.kind != fieldKindString && rf.kind != fieldKindOptString {
		return resourceField{}, fmt.Errorf("email is only supported on string fields")
	}
	if len(rf.enum) > 0 && rf.kind != fieldKindString && rf.kind != fieldKindOptString {
		return resourceField{}, fmt.Errorf("enum is only supported on string fields")
	}
	return rf, nil
}

func classifyFieldType(ft reflect.Type) (fieldKind, string, error) {
	if ft == moneyReflectType {
		return fieldKindMoney, "money", nil
	}
	switch ft.Kind() {
	case reflect.String:
		return fieldKindString, "string", nil
	case reflect.Int, reflect.Int32, reflect.Int64:
		if ft.PkgPath() == klarPkgPath && strings.HasPrefix(ft.Name(), "ID[") {
			return fieldKindID, "id", nil
		}
		return fieldKindInt, "int", nil
	case reflect.Float64:
		return fieldKindFloat, "float", nil
	case reflect.Bool:
		return fieldKindBool, "bool", nil
	case reflect.Pointer:
		el := ft.Elem()
		switch el.Kind() {
		case reflect.String:
			return fieldKindOptString, "string", nil
		case reflect.Int64:
			if el.PkgPath() == klarPkgPath && strings.HasPrefix(el.Name(), "ID[") {
				return fieldKindOptInt, "id", nil
			}
			return fieldKindOptInt, "int", nil
		case reflect.Bool:
			return fieldKindOptBool, "bool", nil
		}
	}
	return 0, "", fmt.Errorf("unsupported field type %s", ft)
}

func (rf *resourceField) sqlColumns() []string {
	if rf.kind == fieldKindMoney {
		return []string{rf.sqlCol + "_amount", rf.sqlCol + "_currency"}
	}
	return []string{rf.sqlCol}
}

func (rf *resourceField) sortSQLColumn() string {
	if rf.kind == fieldKindMoney {
		return rf.sqlCol + "_amount"
	}
	return rf.sqlCol
}

func traitColumnsOrdered(tr Trait) []string {
	cols := []string{"id"}
	if tr.Has(TraitVersioned) {
		cols = append(cols, "version")
	}
	if tr.Has(TraitTenant) {
		cols = append(cols, "tenant_id")
	}
	if tr.Has(TraitOwned) {
		cols = append(cols, "owner_id")
	}
	if tr.Has(TraitOrdered) {
		cols = append(cols, "position")
	}
	if tr.Has(TraitStatus) {
		cols = append(cols, "status")
	}
	if tr.Has(TraitTimestamps) {
		cols = append(cols, "created_at", "created_by", "updated_at", "updated_by")
	}
	if tr.Has(TraitArchivable) {
		cols = append(cols, "archived_at", "archived_by")
	}
	return cols
}

func traitColumnSet(tr Trait) map[string]bool {
	set := make(map[string]bool)
	for _, c := range traitColumnsOrdered(tr) {
		set[c] = true
	}
	return set
}

// VerifySchema inspects pragma_table_info(table) and fails fast with exact
// missing column names if the SQLite schema does not match the struct and traits.
func (s *ResourceSpec[T]) VerifySchema(db DB) error {
	rows, err := db.Query(`SELECT name FROM pragma_table_info(?)`, s.table)
	if err != nil {
		return fmt.Errorf("klar: verify schema for %q: %w", s.table, err)
	}
	defer rows.Close()

	present := make(map[string]bool)
	for rows.Next() {
		var name string
		if err := rows.Scan(&name); err != nil {
			return err
		}
		present[strings.ToLower(name)] = true
	}
	if err := rows.Err(); err != nil {
		return err
	}
	if len(present) == 0 {
		return fmt.Errorf("klar: resource %q schema mismatch: table does not exist", s.table)
	}

	var missing []string
	for _, col := range traitColumnsOrdered(s.traits) {
		if !present[strings.ToLower(col)] {
			missing = append(missing, col)
		}
	}
	for i := range s.fields {
		for _, col := range s.fields[i].sqlColumns() {
			if !present[strings.ToLower(col)] {
				missing = append(missing, col)
			}
		}
	}
	if len(missing) > 0 {
		return fmt.Errorf("klar: resource %q schema mismatch: missing columns %v", s.table, missing)
	}
	return nil
}

// Contract returns a JSON-serializable descriptor of this resource's public API
// contract (omitting hidden fields) for Go-to-Elm contract verification tests.
func (s *ResourceSpec[T]) Contract() ResourceContract {
	fields := make([]FieldContract, 0, len(s.fields))
	for i := range s.fields {
		f := &s.fields[i]
		if f.hidden {
			continue
		}
		fc := FieldContract{
			Name:       f.goName,
			JSONName:   f.jsonName,
			Type:       f.contractTy,
			Required:   f.required,
			Email:      f.email,
			ReadOnly:   f.readOnly,
			DetailOnly: f.detailOnly,
			Sortable:   f.sortable,
			Searchable: f.searchable,
			Filterable: f.filterable,
		}
		if f.hasMin {
			v := f.minVal
			fc.Min = &v
		}
		if f.hasMax {
			v := f.maxVal
			fc.Max = &v
		}
		if len(f.enum) > 0 {
			fc.Enum = append([]string(nil), f.enum...)
		}
		fields = append(fields, fc)
	}
	return ResourceContract{
		Table:  s.table,
		Path:   s.pathPrefix,
		Traits: s.traits.Names(),
		Fields: fields,
	}
}

// MountResource verifies the database schema and registers standard REST routes
// for spec under spec.pathPrefix:
//   - GET <prefix> (paged Row DTO list with sort, search, filter, tenant & archive handling)
//   - GET <prefix>/{id} (Detail DTO, omitting hidden fields)
//   - POST <prefix> (Input DTO validation, hooks, insert, audit, 201 Detail DTO)
//   - PUT <prefix>/{id} (optimistic version 409 check, diff, hooks, update, audit)
//   - POST <prefix>/{id}/archive and /restore (when TraitArchivable is enabled)
//   - GET <prefix>/_contract (when opts.ExposeContract is true)
func MountResource[U Account, T any](app *App[U], spec *ResourceSpec[T], opts ResourceOptions[U, T]) error {
	if app == nil || spec == nil {
		return fmt.Errorf("klar: MountResource requires non-nil app and spec")
	}
	if opts.ReadPermission == "" || opts.WritePermission == "" {
		return fmt.Errorf("klar: MountResource %q requires ReadPermission and WritePermission", spec.table)
	}
	if err := spec.VerifySchema(app.DB()); err != nil {
		return err
	}

	entityName := opts.EntityName
	if entityName == "" {
		entityName = singularizeTable(spec.table)
	}
	defaultSort := opts.DefaultSort
	if defaultSort == "" {
		defaultSort = "id"
	}

	sorts := map[string]string{"id": "id"}
	if spec.traits.Has(TraitTimestamps) {
		sorts["createdAt"] = "created_at"
		sorts["updatedAt"] = "updated_at"
	}
	if spec.traits.Has(TraitOrdered) {
		sorts["position"] = "position"
	}
	if spec.traits.Has(TraitStatus) {
		sorts["status"] = "status"
	}
	var searchCols []string
	for i := range spec.fields {
		f := &spec.fields[i]
		if f.hidden {
			continue
		}
		if f.sortable {
			sorts[f.jsonName] = f.sortSQLColumn()
		}
		if f.searchable {
			searchCols = append(searchCols, f.sqlCol)
		}
	}
	if _, ok := sorts[defaultSort]; !ok {
		return fmt.Errorf("klar: MountResource %q invalid DefaultSort %q", spec.table, defaultSort)
	}

	rowSelectCols := spec.selectColumns(false)

	// GET <prefix> — paged Row DTO list
	app.Route("GET "+spec.pathPrefix, opts.ReadPermission, func(c *Ctx[U]) (any, error) {
		l := List{
			Columns: strings.Join(rowSelectCols, ", "),
			From:    spec.table,
			Sorts:   sorts,
			Sort:    defaultSort,
			Desc:    opts.DefaultDesc,
			Key:     "id",
		}
		if spec.traits.Has(TraitTenant) {
			if app.cfg.Tenant != nil {
				l.Tenant = "tenant_id"
			} else {
				l.Where("tenant_id = ?", c.Tenant())
			}
		}
		if spec.traits.Has(TraitArchivable) {
			archived, _ := c.Bool("archived")
			if archived == nil || !*archived {
				l.Where("archived_at IS NULL")
			}
		}
		if q := c.Param("q"); q != "" && len(searchCols) > 0 {
			l.Search(q, searchCols...)
		}
		if spec.traits.Has(TraitStatus) {
			if vals, err := c.Values("status"); err == nil && len(vals) > 0 {
				In(&l, "status", vals)
			}
		}
		if spec.traits.Has(TraitOwned) {
			if ids, err := c.Ints("ownerId"); err == nil && len(ids) > 0 {
				In(&l, "owner_id", ids)
			}
		}
		for i := range spec.fields {
			f := &spec.fields[i]
			if !f.filterable || f.hidden {
				continue
			}
			switch f.kind {
			case fieldKindString, fieldKindOptString:
				if vals, err := c.Values(f.jsonName, f.enum...); err == nil && len(vals) > 0 {
					In(&l, f.sqlCol, vals)
				}
			case fieldKindInt, fieldKindID, fieldKindOptInt:
				if vals, err := c.Ints(f.jsonName); err == nil && len(vals) > 0 {
					In(&l, f.sqlCol, vals)
				}
			case fieldKindBool, fieldKindOptBool:
				if b, err := c.Bool(f.jsonName); err == nil && b != nil {
					if *b {
						l.Where(f.sqlCol + " = 1")
					} else {
						l.Where(f.sqlCol + " = 0")
					}
				}
			}
		}

		if opts.ScopeList != nil {
			if err := opts.ScopeList(c, &l); err != nil {
				return nil, err
			}
		}

		return c.Page(&l, func(rows *sql.Rows) (any, error) {
			meta, val, err := spec.scanRow(rows, false)
			if err != nil {
				return nil, err
			}
			return spec.toRowDTO(meta, val), nil
		})
	})

	// Optional GET <prefix>/_contract
	if opts.ExposeContract {
		app.Route("GET "+spec.pathPrefix+"/_contract", opts.ReadPermission, func(c *Ctx[U]) (any, error) {
			return spec.Contract(), nil
		})
	}

	// GET <prefix>/{id} — Detail DTO
	app.Route("GET "+spec.pathPrefix+"/{id}", opts.ReadPermission, func(c *Ctx[U]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		meta, val, err := spec.loadByID(c.DB, id, c.Tenant(), app.cfg.Tenant != nil)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, c.NotFound()
		}
		if err != nil {
			return nil, err
		}
		if opts.ScopeRecord != nil {
			if err := opts.ScopeRecord(c, id, meta, val); err != nil {
				return nil, err
			}
		}
		return spec.toDetailDTO(meta, val), nil
	})

	// POST <prefix> — Create
	app.Route("POST "+spec.pathPrefix, opts.WritePermission, func(c *Ctx[U]) (any, error) {
		rawMap, err := decodeStrictObject(c)
		if err != nil {
			return nil, err
		}

		var val T
		var meta Meta
		if spec.traits.Has(TraitVersioned) {
			meta.Version = 1
		}
		if spec.traits.Has(TraitTenant) {
			meta.TenantID = c.Tenant()
		}
		if spec.traits.Has(TraitOwned) {
			meta.OwnerID = c.userID
		}
		if spec.traits.Has(TraitStatus) {
			meta.Status = opts.DefaultStatus
		}
		now := stamp(c.Now())
		actor := c.User.AuditName()
		if spec.traits.Has(TraitTimestamps) {
			meta.CreatedAt = now
			meta.CreatedBy = actor
			meta.UpdatedAt = now
			meta.UpdatedBy = actor
		}

		errs := c.Fields()
		if err := spec.applyInput(c, true, opts.AllowInputOwner, opts.AllowInputStatus, rawMap, &meta, &val, errs); err != nil {
			return nil, err
		}
		spec.validateFields(&val, errs)
		if opts.Validate != nil {
			opts.Validate(c, true, &val, errs)
		}
		if err := errs.Err(); err != nil {
			return nil, err
		}
		if opts.BeforeSave != nil {
			if err := opts.BeforeSave(c, true, &meta, &val); err != nil {
				return nil, err
			}
		}

		id, err := spec.insertRow(c.DB, meta, val)
		if err != nil {
			return nil, err
		}
		meta.ID = id

		if opts.AfterSave != nil {
			if err := opts.AfterSave(c, true, Entity[T]{Meta: meta, Fields: val}); err != nil {
				return nil, err
			}
		}
		if err := c.Audit(entityName+".create", entityName, id, "Created "+entityName, spec.createChanges(meta, val)); err != nil {
			return nil, err
		}
		c.Status = http.StatusCreated
		return spec.toDetailDTO(meta, val), nil
	})

	// PUT <prefix>/{id} — Update with optimistic concurrency and audit diff
	app.Route("PUT "+spec.pathPrefix+"/{id}", opts.WritePermission, func(c *Ctx[U]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		curMeta, curVal, err := spec.loadByID(c.DB, id, c.Tenant(), app.cfg.Tenant != nil)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, c.NotFound()
		}
		if err != nil {
			return nil, err
		}
		if opts.ScopeRecord != nil {
			if err := opts.ScopeRecord(c, id, curMeta, curVal); err != nil {
				return nil, err
			}
		}

		rawMap, err := decodeStrictObject(c)
		if err != nil {
			return nil, err
		}

		if spec.traits.Has(TraitVersioned) {
			rawVer, ok := rawMap["version"]
			if !ok {
				return nil, c.Invalid("version", "Version is required.", "Versjon er påkrevd.")
			}
			var reqVer int64
			if err := json.Unmarshal(rawVer, &reqVer); err != nil || reqVer <= 0 {
				return nil, c.Invalid("version", "Version must be a positive whole number.", "Versjon må være et positivt heltall.")
			}
			if reqVer != curMeta.Version {
				p := c.Fail(409, "conflict", "This record was changed by someone else.", "Denne posten ble endret av noen andre.")
				p.Current = spec.toDetailDTO(curMeta, curVal)
				return nil, p
			}
		}

		// Preserve readonly and hidden fields from current record; reset writable fields for PUT semantics.
		newVal := spec.preserveProtectedFields(curVal)
		newMeta := curMeta

		errs := c.Fields()
		if err := spec.applyInput(c, false, opts.AllowInputOwner, opts.AllowInputStatus, rawMap, &newMeta, &newVal, errs); err != nil {
			return nil, err
		}
		spec.validateFields(&newVal, errs)
		if opts.Validate != nil {
			opts.Validate(c, false, &newVal, errs)
		}
		if err := errs.Err(); err != nil {
			return nil, err
		}

		if spec.traits.Has(TraitTimestamps) {
			newMeta.UpdatedAt = stamp(c.Now())
			newMeta.UpdatedBy = c.User.AuditName()
		}
		if spec.traits.Has(TraitVersioned) {
			newMeta.Version = curMeta.Version + 1
		}

		if opts.BeforeSave != nil {
			if err := opts.BeforeSave(c, false, &newMeta, &newVal); err != nil {
				return nil, err
			}
		}

		affected, err := spec.updateRow(c.DB, curMeta, newMeta, newVal, app.cfg.Tenant != nil)
		if err != nil {
			return nil, err
		}
		if affected == 0 && spec.traits.Has(TraitVersioned) {
			freshMeta, freshVal, loadErr := spec.loadByID(c.DB, id, c.Tenant(), app.cfg.Tenant != nil)
			if errors.Is(loadErr, sql.ErrNoRows) {
				return nil, c.NotFound()
			}
			if loadErr != nil {
				return nil, loadErr
			}
			p := c.Fail(409, "conflict", "This record was changed by someone else.", "Denne posten ble endret av noen andre.")
			p.Current = spec.toDetailDTO(freshMeta, freshVal)
			return nil, p
		}

		if opts.AfterSave != nil {
			if err := opts.AfterSave(c, false, Entity[T]{Meta: newMeta, Fields: newVal}); err != nil {
				return nil, err
			}
		}
		changes := spec.diffChanges(curMeta, curVal, newMeta, newVal)
		if err := c.Audit(entityName+".update", entityName, id, "Updated "+entityName, changes); err != nil {
			return nil, err
		}
		return spec.toDetailDTO(newMeta, newVal), nil
	})

	// POST <prefix>/{id}/archive and /restore (when TraitArchivable is enabled)
	if spec.traits.Has(TraitArchivable) {
		app.Route("POST "+spec.pathPrefix+"/{id}/archive", opts.WritePermission, func(c *Ctx[U]) (any, error) {
			id, err := c.PathID("id")
			if err != nil {
				return nil, err
			}
			meta, val, err := spec.loadByID(c.DB, id, c.Tenant(), app.cfg.Tenant != nil)
			if errors.Is(err, sql.ErrNoRows) {
				return nil, c.NotFound()
			}
			if err != nil {
				return nil, err
			}
			if opts.ScopeRecord != nil {
				if err := opts.ScopeRecord(c, id, meta, val); err != nil {
					return nil, err
				}
			}
			if meta.ArchivedAt != "" {
				return nil, c.Fail(409, "alreadyArchived", "This record is already archived.", "Denne posten er allerede arkivert.")
			}

			now := stamp(c.Now())
			actor := c.User.AuditName()
			sets := []string{"archived_at = ?", "archived_by = ?"}
			args := []any{now, actor}
			meta.ArchivedAt = now
			meta.ArchivedBy = actor
			if spec.traits.Has(TraitTimestamps) {
				sets = append(sets, "updated_at = ?", "updated_by = ?")
				args = append(args, now, actor)
				meta.UpdatedAt = now
				meta.UpdatedBy = actor
			}
			if spec.traits.Has(TraitVersioned) {
				sets = append(sets, "version = version + 1")
				meta.Version++
			}
			where := "id = ?"
			args = append(args, id)
			if spec.traits.Has(TraitTenant) && (app.cfg.Tenant == nil || c.Tenant() != 0) {
				where += " AND tenant_id = ?"
				args = append(args, c.Tenant())
			}
			if _, err := c.DB.Exec("UPDATE "+spec.table+" SET "+strings.Join(sets, ", ")+" WHERE "+where, args...); err != nil {
				return nil, err
			}
			if err := c.Audit(entityName+".archive", entityName, id, "Archived "+entityName, []Change{{Field: "archivedAt", From: "", To: now}}); err != nil {
				return nil, err
			}
			return spec.toDetailDTO(meta, val), nil
		})

		app.Route("POST "+spec.pathPrefix+"/{id}/restore", opts.WritePermission, func(c *Ctx[U]) (any, error) {
			id, err := c.PathID("id")
			if err != nil {
				return nil, err
			}
			meta, val, err := spec.loadByID(c.DB, id, c.Tenant(), app.cfg.Tenant != nil)
			if errors.Is(err, sql.ErrNoRows) {
				return nil, c.NotFound()
			}
			if err != nil {
				return nil, err
			}
			if opts.ScopeRecord != nil {
				if err := opts.ScopeRecord(c, id, meta, val); err != nil {
					return nil, err
				}
			}
			if meta.ArchivedAt == "" {
				return nil, c.Fail(409, "notArchived", "This record is not archived.", "Denne posten er ikke arkivert.")
			}

			oldArchivedAt := meta.ArchivedAt
			now := stamp(c.Now())
			actor := c.User.AuditName()
			sets := []string{"archived_at = NULL", "archived_by = ''"}
			var args []any
			meta.ArchivedAt = ""
			meta.ArchivedBy = ""
			if spec.traits.Has(TraitTimestamps) {
				sets = append(sets, "updated_at = ?", "updated_by = ?")
				args = append(args, now, actor)
				meta.UpdatedAt = now
				meta.UpdatedBy = actor
			}
			if spec.traits.Has(TraitVersioned) {
				sets = append(sets, "version = version + 1")
				meta.Version++
			}
			where := "id = ?"
			args = append(args, id)
			if spec.traits.Has(TraitTenant) && (app.cfg.Tenant == nil || c.Tenant() != 0) {
				where += " AND tenant_id = ?"
				args = append(args, c.Tenant())
			}
			if _, err := c.DB.Exec("UPDATE "+spec.table+" SET "+strings.Join(sets, ", ")+" WHERE "+where, args...); err != nil {
				return nil, err
			}
			if err := c.Audit(entityName+".restore", entityName, id, "Restored "+entityName, []Change{{Field: "archivedAt", From: oldArchivedAt, To: ""}}); err != nil {
				return nil, err
			}
			return spec.toDetailDTO(meta, val), nil
		})
	}

	return nil
}

func decodeStrictObject[U Account](c *Ctx[U]) (map[string]json.RawMessage, error) {
	if c.parts != nil {
		return nil, errors.New("klar: JSON decode on an upload route")
	}
	var out map[string]json.RawMessage
	dec := json.NewDecoder(bytes.NewReader(c.body))
	if err := dec.Decode(&out); err != nil || out == nil {
		return nil, c.Fail(400, "badRequest", "The request body is not valid.", "Forespørselen er ugyldig.")
	}
	if err := dec.Decode(&struct{}{}); err != io.EOF {
		return nil, c.Fail(400, "badRequest", "Only one JSON value is allowed.", "Bare én JSON-verdi er tillatt.")
	}
	return out, nil
}

func (s *ResourceSpec[T]) preserveProtectedFields(cur T) T {
	var next T
	srcV := reflect.ValueOf(cur)
	dstV := reflect.ValueOf(&next).Elem()
	for i := range s.fields {
		f := &s.fields[i]
		if f.readOnly || f.hidden {
			dstV.Field(f.index).Set(srcV.Field(f.index))
		}
	}
	return next
}

func (s *ResourceSpec[T]) applyInput(c interface {
	Fail(int, string, string, string) *Problem
}, isCreate, allowOwner, allowStatus bool, rawMap map[string]json.RawMessage, meta *Meta, val *T, errs *Fields) error {
	rv := reflect.ValueOf(val).Elem()
	for k, raw := range rawMap {
		if k == "version" && !isCreate && s.traits.Has(TraitVersioned) {
			continue
		}
		if k == "ownerId" && s.traits.Has(TraitOwned) {
			if !allowOwner {
				errs.Add("ownerId", "This field cannot be set.", "Dette feltet kan ikke settes.")
				continue
			}
			var v int64
			if err := json.Unmarshal(raw, &v); err != nil {
				errs.Add("ownerId", "Must be a whole number.", "Må være et heltall.")
			} else {
				meta.OwnerID = v
			}
			continue
		}
		if k == "position" && s.traits.Has(TraitOrdered) {
			var v int64
			if err := json.Unmarshal(raw, &v); err != nil {
				errs.Add("position", "Must be a whole number.", "Må være et heltall.")
			} else {
				meta.Position = v
			}
			continue
		}
		if k == "status" && s.traits.Has(TraitStatus) {
			if !allowStatus {
				errs.Add("status", "This field cannot be set.", "Dette feltet kan ikke settes.")
				continue
			}
			var v string
			if err := json.Unmarshal(raw, &v); err != nil {
				errs.Add("status", "Must be text.", "Må være tekst.")
			} else {
				meta.Status = strings.TrimSpace(v)
			}
			continue
		}

		f, ok := s.byJSON[k]
		if !ok {
			return c.Fail(400, "badRequest", "Unknown field "+k+".", "Ukjent felt "+k+".")
		}
		if f.readOnly || f.hidden {
			errs.Add(k, "This field cannot be set.", "Dette feltet kan ikke settes.")
			continue
		}

		fv := rv.Field(f.index)
		dst := reflect.New(fv.Type())
		dec := json.NewDecoder(bytes.NewReader(raw))
		dec.DisallowUnknownFields()
		if err := dec.Decode(dst.Interface()); err != nil {
			errs.Add(k, "Invalid value.", "Ugyldig verdi.")
			continue
		}
		fv.Set(dst.Elem())
	}
	return nil
}

func (s *ResourceSpec[T]) validateFields(val *T, errs *Fields) {
	rv := reflect.ValueOf(val).Elem()
	for i := range s.fields {
		f := &s.fields[i]
		if f.readOnly || f.hidden {
			continue
		}
		fv := rv.Field(f.index)
		switch f.kind {
		case fieldKindString:
			validateStringField(f, fv.String(), errs)
		case fieldKindOptString:
			if fv.IsNil() {
				if f.required {
					errs.Add(f.jsonName, "This field is required.", "Dette feltet er påkrevd.")
				}
				continue
			}
			validateStringField(f, fv.Elem().String(), errs)
		case fieldKindInt, fieldKindID:
			n := fv.Int()
			if f.required && n == 0 {
				errs.Add(f.jsonName, "This field is required.", "Dette feltet er påkrevd.")
				continue
			}
			if f.hasMin && n < f.minVal {
				errs.Add(f.jsonName, fmt.Sprintf("Must be at least %d.", f.minVal), fmt.Sprintf("Må være minst %d.", f.minVal))
			}
			if f.hasMax && n > f.maxVal {
				errs.Add(f.jsonName, fmt.Sprintf("Must be at most %d.", f.maxVal), fmt.Sprintf("Kan være høyst %d.", f.maxVal))
			}
		case fieldKindOptInt:
			if fv.IsNil() {
				if f.required {
					errs.Add(f.jsonName, "This field is required.", "Dette feltet er påkrevd.")
				}
				continue
			}
			n := fv.Elem().Int()
			if f.hasMin && n < f.minVal {
				errs.Add(f.jsonName, fmt.Sprintf("Must be at least %d.", f.minVal), fmt.Sprintf("Må være minst %d.", f.minVal))
			}
			if f.hasMax && n > f.maxVal {
				errs.Add(f.jsonName, fmt.Sprintf("Must be at most %d.", f.maxVal), fmt.Sprintf("Kan være høyst %d.", f.maxVal))
			}
		case fieldKindFloat:
			n := fv.Float()
			if f.required && n == 0 {
				errs.Add(f.jsonName, "This field is required.", "Dette feltet er påkrevd.")
				continue
			}
			if f.hasMin && n < float64(f.minVal) {
				errs.Add(f.jsonName, fmt.Sprintf("Must be at least %d.", f.minVal), fmt.Sprintf("Må være minst %d.", f.minVal))
			}
			if f.hasMax && n > float64(f.maxVal) {
				errs.Add(f.jsonName, fmt.Sprintf("Must be at most %d.", f.maxVal), fmt.Sprintf("Kan være høyst %d.", f.maxVal))
			}
		case fieldKindBool:
			if f.required && !fv.Bool() {
				errs.Add(f.jsonName, "This field is required.", "Dette feltet er påkrevd.")
			}
		case fieldKindOptBool:
			if f.required && fv.IsNil() {
				errs.Add(f.jsonName, "This field is required.", "Dette feltet er påkrevd.")
			}
		case fieldKindMoney:
			m := fv.Interface().(Money)
			cur := strings.TrimSpace(m.Currency)
			if f.required && cur == "" {
				errs.Add(f.jsonName, "Currency is required.", "Valuta er påkrevd.")
				continue
			}
			if cur != "" && len(cur) != 3 {
				errs.Add(f.jsonName, "Use a 3-letter currency code.", "Bruk en valutakode på 3 bokstaver.")
			}
			if f.hasMin && m.Amount < f.minVal {
				errs.Add(f.jsonName, fmt.Sprintf("Must be at least %d.", f.minVal), fmt.Sprintf("Må være minst %d.", f.minVal))
			}
			if f.hasMax && m.Amount > f.maxVal {
				errs.Add(f.jsonName, fmt.Sprintf("Must be at most %d.", f.maxVal), fmt.Sprintf("Kan være høyst %d.", f.maxVal))
			}
		}
	}
}

func validateStringField(f *resourceField, sval string, errs *Fields) {
	trimmed := strings.TrimSpace(sval)
	if f.required && trimmed == "" {
		errs.Add(f.jsonName, "This field is required.", "Dette feltet er påkrevd.")
		return
	}
	n := int64(utf8.RuneCountInString(sval))
	if f.hasMax && n > f.maxVal {
		errs.Add(f.jsonName, fmt.Sprintf("Must be at most %d characters.", f.maxVal), fmt.Sprintf("Kan være høyst %d tegn.", f.maxVal))
	}
	if sval != "" {
		if trimmed != "" && f.hasMin && n < f.minVal {
			errs.Add(f.jsonName, fmt.Sprintf("Must be at least %d characters.", f.minVal), fmt.Sprintf("Må være minst %d tegn.", f.minVal))
		}
		if f.email && (trimmed == "" || !isValidEmail(trimmed)) {
			errs.Add(f.jsonName, "Enter a valid email address.", "Skriv inn en gyldig e-postadresse.")
		}
		if len(f.enum) > 0 && (trimmed == "" || !contains(f.enum, sval)) {
			errs.Add(f.jsonName, "Choose a valid option.", "Velg et gyldig alternativ.")
		}
	}
}

func (s *ResourceSpec[T]) selectColumns(includeDetail bool) []string {
	cols := traitColumnsOrdered(s.traits)
	for i := range s.fields {
		f := &s.fields[i]
		if !includeDetail && (f.detailOnly || f.hidden) {
			continue
		}
		cols = append(cols, f.sqlColumns()...)
	}
	return cols
}

func (s *ResourceSpec[T]) scanRow(rows interface{ Scan(...any) error }, includeDetail bool) (Meta, T, error) {
	var meta Meta
	var val T
	rv := reflect.ValueOf(&val).Elem()

	var dest []any
	var archivedAt, archivedBy sql.NullString
	var createdAt, createdBy, updatedAt, updatedBy sql.NullString
	var status sql.NullString

	dest = append(dest, &meta.ID)
	if s.traits.Has(TraitVersioned) {
		dest = append(dest, &meta.Version)
	}
	if s.traits.Has(TraitTenant) {
		dest = append(dest, &meta.TenantID)
	}
	if s.traits.Has(TraitOwned) {
		dest = append(dest, &meta.OwnerID)
	}
	if s.traits.Has(TraitOrdered) {
		dest = append(dest, &meta.Position)
	}
	if s.traits.Has(TraitStatus) {
		dest = append(dest, &status)
	}
	if s.traits.Has(TraitTimestamps) {
		dest = append(dest, &createdAt, &createdBy, &updatedAt, &updatedBy)
	}
	if s.traits.Has(TraitArchivable) {
		dest = append(dest, &archivedAt, &archivedBy)
	}

	type postAssign func()
	var assigns []postAssign

	for i := range s.fields {
		f := &s.fields[i]
		if !includeDetail && (f.detailOnly || f.hidden) {
			continue
		}
		fv := rv.Field(f.index)
		switch f.kind {
		case fieldKindString:
			var ns sql.NullString
			dest = append(dest, &ns)
			assigns = append(assigns, func() { fv.SetString(ns.String) })
		case fieldKindInt, fieldKindID:
			var ni sql.NullInt64
			dest = append(dest, &ni)
			assigns = append(assigns, func() { fv.SetInt(ni.Int64) })
		case fieldKindFloat:
			var nf sql.NullFloat64
			dest = append(dest, &nf)
			assigns = append(assigns, func() { fv.SetFloat(nf.Float64) })
		case fieldKindBool:
			var nb sql.NullInt64
			dest = append(dest, &nb)
			assigns = append(assigns, func() { fv.SetBool(nb.Int64 != 0) })
		case fieldKindMoney:
			var amt sql.NullInt64
			var cur sql.NullString
			dest = append(dest, &amt, &cur)
			assigns = append(assigns, func() {
				fv.Set(reflect.ValueOf(Money{Amount: amt.Int64, Currency: cur.String}))
			})
		case fieldKindOptString:
			var ns sql.NullString
			dest = append(dest, &ns)
			assigns = append(assigns, func() {
				if ns.Valid {
					ptr := reflect.New(fv.Type().Elem())
					ptr.Elem().SetString(ns.String)
					fv.Set(ptr)
				}
			})
		case fieldKindOptInt:
			var ni sql.NullInt64
			dest = append(dest, &ni)
			assigns = append(assigns, func() {
				if ni.Valid {
					ptr := reflect.New(fv.Type().Elem())
					ptr.Elem().SetInt(ni.Int64)
					fv.Set(ptr)
				}
			})
		case fieldKindOptBool:
			var nb sql.NullInt64
			dest = append(dest, &nb)
			assigns = append(assigns, func() {
				if nb.Valid {
					ptr := reflect.New(fv.Type().Elem())
					ptr.Elem().SetBool(nb.Int64 != 0)
					fv.Set(ptr)
				}
			})
		}
	}

	if err := rows.Scan(dest...); err != nil {
		return Meta{}, val, err
	}
	meta.Status = status.String
	meta.CreatedAt = createdAt.String
	meta.CreatedBy = createdBy.String
	meta.UpdatedAt = updatedAt.String
	meta.UpdatedBy = updatedBy.String
	meta.ArchivedAt = archivedAt.String
	meta.ArchivedBy = archivedBy.String
	for _, fn := range assigns {
		fn()
	}
	return meta, val, nil
}

func (s *ResourceSpec[T]) loadByID(db DB, id, tenantID int64, hasTenantCfg bool) (Meta, T, error) {
	cols := s.selectColumns(true)
	query := "SELECT " + strings.Join(cols, ", ") + " FROM " + s.table + " WHERE id = ?"
	args := []any{id}
	if s.traits.Has(TraitTenant) && (!hasTenantCfg || tenantID != 0) {
		query += " AND tenant_id = ?"
		args = append(args, tenantID)
	}
	return s.scanRow(db.QueryRow(query, args...), true)
}

func (s *ResourceSpec[T]) insertRow(db DB, meta Meta, val T) (int64, error) {
	rv := reflect.ValueOf(val)
	var cols []string
	var args []any

	if s.traits.Has(TraitVersioned) {
		cols = append(cols, "version")
		args = append(args, meta.Version)
	}
	if s.traits.Has(TraitTenant) {
		cols = append(cols, "tenant_id")
		args = append(args, meta.TenantID)
	}
	if s.traits.Has(TraitOwned) {
		cols = append(cols, "owner_id")
		args = append(args, meta.OwnerID)
	}
	if s.traits.Has(TraitOrdered) {
		cols = append(cols, "position")
		args = append(args, meta.Position)
	}
	if s.traits.Has(TraitStatus) {
		cols = append(cols, "status")
		args = append(args, meta.Status)
	}
	if s.traits.Has(TraitTimestamps) {
		cols = append(cols, "created_at", "created_by", "updated_at", "updated_by")
		args = append(args, meta.CreatedAt, meta.CreatedBy, meta.UpdatedAt, meta.UpdatedBy)
	}
	if s.traits.Has(TraitArchivable) {
		cols = append(cols, "archived_at", "archived_by")
		if meta.ArchivedAt == "" {
			args = append(args, nil, "")
		} else {
			args = append(args, meta.ArchivedAt, meta.ArchivedBy)
		}
	}

	for i := range s.fields {
		f := &s.fields[i]
		fv := rv.Field(f.index)
		if f.readOnly && fv.IsZero() {
			continue
		}
		c, a := sqlValuesForField(f, fv)
		cols = append(cols, c...)
		args = append(args, a...)
	}

	placeholders := strings.TrimSuffix(strings.Repeat("?,", len(cols)), ",")
	stmt := fmt.Sprintf("INSERT INTO %s(%s) VALUES(%s)", s.table, strings.Join(cols, ", "), placeholders)
	res, err := db.Exec(stmt, args...)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

func (s *ResourceSpec[T]) updateRow(db DB, curMeta, newMeta Meta, newVal T, hasTenantCfg bool) (int64, error) {
	rv := reflect.ValueOf(newVal)
	var sets []string
	var args []any

	if s.traits.Has(TraitVersioned) {
		sets = append(sets, "version = ?")
		args = append(args, newMeta.Version)
	}
	if s.traits.Has(TraitOwned) {
		sets = append(sets, "owner_id = ?")
		args = append(args, newMeta.OwnerID)
	}
	if s.traits.Has(TraitOrdered) {
		sets = append(sets, "position = ?")
		args = append(args, newMeta.Position)
	}
	if s.traits.Has(TraitStatus) {
		sets = append(sets, "status = ?")
		args = append(args, newMeta.Status)
	}
	if s.traits.Has(TraitTimestamps) {
		sets = append(sets, "updated_at = ?", "updated_by = ?")
		args = append(args, newMeta.UpdatedAt, newMeta.UpdatedBy)
	}

	for i := range s.fields {
		f := &s.fields[i]
		if f.readOnly || f.hidden {
			continue
		}
		c, a := sqlValuesForField(f, rv.Field(f.index))
		for idx, col := range c {
			sets = append(sets, col+" = ?")
			args = append(args, a[idx])
		}
	}

	if len(sets) == 0 {
		return 1, nil
	}

	where := "id = ?"
	args = append(args, curMeta.ID)
	if s.traits.Has(TraitVersioned) {
		where += " AND version = ?"
		args = append(args, curMeta.Version)
	}
	if s.traits.Has(TraitTenant) && (!hasTenantCfg || curMeta.TenantID != 0) {
		where += " AND tenant_id = ?"
		args = append(args, curMeta.TenantID)
	}

	res, err := db.Exec("UPDATE "+s.table+" SET "+strings.Join(sets, ", ")+" WHERE "+where, args...)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

func sqlValuesForField(f *resourceField, fv reflect.Value) ([]string, []any) {
	switch f.kind {
	case fieldKindString:
		return []string{f.sqlCol}, []any{fv.String()}
	case fieldKindInt, fieldKindID:
		return []string{f.sqlCol}, []any{fv.Int()}
	case fieldKindFloat:
		return []string{f.sqlCol}, []any{fv.Float()}
	case fieldKindBool:
		if fv.Bool() {
			return []string{f.sqlCol}, []any{int64(1)}
		}
		return []string{f.sqlCol}, []any{int64(0)}
	case fieldKindMoney:
		m := fv.Interface().(Money)
		return []string{f.sqlCol + "_amount", f.sqlCol + "_currency"}, []any{m.Amount, m.Currency}
	case fieldKindOptString:
		if fv.IsNil() {
			return []string{f.sqlCol}, []any{nil}
		}
		return []string{f.sqlCol}, []any{fv.Elem().String()}
	case fieldKindOptInt:
		if fv.IsNil() {
			return []string{f.sqlCol}, []any{nil}
		}
		return []string{f.sqlCol}, []any{fv.Elem().Int()}
	case fieldKindOptBool:
		if fv.IsNil() {
			return []string{f.sqlCol}, []any{nil}
		}
		if fv.Elem().Bool() {
			return []string{f.sqlCol}, []any{int64(1)}
		}
		return []string{f.sqlCol}, []any{int64(0)}
	default:
		return nil, nil
	}
}

// ToRowDTO projects meta and val into the list/row Entity shape honoring klar tags and
// omitting hidden and detailOnly fields.
func (s *ResourceSpec[T]) ToRowDTO(meta Meta, val T) Entity[map[string]any] {
	return s.toRowDTO(meta, val)
}

// ToDetailDTO projects meta and val into the detail Entity shape honoring klar tags and
// omitting hidden fields. Use this in custom routes (such as transitions or Conflict
// payloads) so field names and hidden-field filtering match MountResource.
func (s *ResourceSpec[T]) ToDetailDTO(meta Meta, val T) Entity[map[string]any] {
	return s.toDetailDTO(meta, val)
}

func (s *ResourceSpec[T]) toRowDTO(meta Meta, val T) Entity[map[string]any] {
	return s.projectDTO(meta, val, false)
}

func (s *ResourceSpec[T]) toDetailDTO(meta Meta, val T) Entity[map[string]any] {
	return s.projectDTO(meta, val, true)
}

func (s *ResourceSpec[T]) projectDTO(meta Meta, val T, includeDetail bool) Entity[map[string]any] {
	rv := reflect.ValueOf(val)
	fields := make(map[string]any, len(s.fields))
	for i := range s.fields {
		f := &s.fields[i]
		if f.hidden {
			continue
		}
		if !includeDetail && f.detailOnly {
			continue
		}
		fields[f.jsonName] = rv.Field(f.index).Interface()
	}
	return Entity[map[string]any]{Meta: meta, Fields: fields}
}

func (s *ResourceSpec[T]) createChanges(meta Meta, val T) []Change {
	rv := reflect.ValueOf(val)
	var changes []Change
	if s.traits.Has(TraitStatus) && meta.Status != "" {
		changes = append(changes, Change{Field: "status", From: nil, To: meta.Status})
	}
	if s.traits.Has(TraitOwned) && meta.OwnerID != 0 {
		changes = append(changes, Change{Field: "ownerId", From: nil, To: meta.OwnerID})
	}
	for i := range s.fields {
		f := &s.fields[i]
		if f.hidden || f.readOnly {
			continue
		}
		v := rv.Field(f.index).Interface()
		if !reflect.ValueOf(v).IsZero() {
			changes = append(changes, Change{Field: f.jsonName, From: nil, To: v})
		}
	}
	return changes
}

func (s *ResourceSpec[T]) diffChanges(oldMeta Meta, oldVal T, newMeta Meta, newVal T) []Change {
	var changes []Change
	if s.traits.Has(TraitStatus) && oldMeta.Status != newMeta.Status {
		changes = append(changes, Change{Field: "status", From: oldMeta.Status, To: newMeta.Status})
	}
	if s.traits.Has(TraitOwned) && oldMeta.OwnerID != newMeta.OwnerID {
		changes = append(changes, Change{Field: "ownerId", From: oldMeta.OwnerID, To: newMeta.OwnerID})
	}
	if s.traits.Has(TraitOrdered) && oldMeta.Position != newMeta.Position {
		changes = append(changes, Change{Field: "position", From: oldMeta.Position, To: newMeta.Position})
	}
	ov := reflect.ValueOf(oldVal)
	nv := reflect.ValueOf(newVal)
	for i := range s.fields {
		f := &s.fields[i]
		if f.hidden || f.readOnly {
			continue
		}
		a := ov.Field(f.index).Interface()
		b := nv.Field(f.index).Interface()
		if !reflect.DeepEqual(a, b) {
			changes = append(changes, Change{Field: f.jsonName, From: a, To: b})
		}
	}
	return changes
}

func isValidEmail(s string) bool {
	if strings.ContainsAny(s, " \t\r\n") {
		return false
	}
	addr, err := mail.ParseAddress(s)
	if err != nil || addr.Address != s {
		return false
	}
	_, domain, ok := strings.Cut(s, "@")
	return ok && strings.Contains(domain, ".") && !strings.HasPrefix(domain, ".") && !strings.HasSuffix(domain, ".")
}

func lowerCamel(s string) string {
	if s == "" {
		return ""
	}
	runes := []rune(s)
	if len(runes) == 1 {
		return strings.ToLower(s)
	}
	i := 0
	for i < len(runes) && unicode.IsUpper(runes[i]) {
		i++
	}
	if i == 0 {
		return s
	}
	if i == len(runes) {
		return strings.ToLower(s)
	}
	if i > 1 {
		// Acronym prefix like "IDField" -> "idField"
		return strings.ToLower(string(runes[:i-1])) + string(runes[i-1:])
	}
	runes[0] = unicode.ToLower(runes[0])
	return string(runes)
}

func toSnakeCase(s string) string {
	runes := []rune(s)
	var b strings.Builder
	for i, r := range runes {
		if unicode.IsUpper(r) {
			if i > 0 {
				prev := runes[i-1]
				nextLower := i+1 < len(runes) && unicode.IsLower(runes[i+1])
				if unicode.IsLower(prev) || unicode.IsDigit(prev) || (unicode.IsUpper(prev) && nextLower) {
					b.WriteByte('_')
				}
			}
			b.WriteRune(unicode.ToLower(r))
		} else {
			b.WriteRune(r)
		}
	}
	return b.String()
}

func singularizeTable(table string) string {
	if strings.HasSuffix(table, "ies") && len(table) > 3 {
		return table[:len(table)-3] + "y"
	}
	if strings.HasSuffix(table, "s") && len(table) > 1 {
		return table[:len(table)-1]
	}
	return table
}
