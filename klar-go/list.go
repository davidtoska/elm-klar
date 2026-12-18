package klar

import (
	"database/sql"
	"fmt"
	"math"
	"strconv"
	"strings"
)

// List is one sorted, filtered query, paged by Page or read whole by All: the server side
// of a table. The SQL in it is
// written by the programmer; text from the request reaches the database only as an
// argument, and a sort key only through Sorts. A ? may stand in From (its value in
// FromArgs) and in a condition (its value given to Where), nowhere else: not in Columns
// or Sorts.
//
//	l := klar.List{
//		Columns: "o.id, o.number, c.name",
//		From:    "orders o JOIN customers c ON c.id = o.customer_id",
//		Sorts:   map[string]string{"number": "o.number", "customer": "c.name"},
//		Sort:    "number", Key: "o.id",
//	}
//	l.Search(c.Param("q"), "o.number", "c.name")
//	return c.Page(&l, scanOrder)
type List struct {
	Columns string // what one row selects
	From    string // the tables and joins, or a subquery: "(SELECT ...) t"
	// FromArgs are the values of the ? in From, in order: a path id or a date range a
	// subquery filters on, which Where cannot reach because it stands outside From.
	FromArgs []any
	// Sorts maps the sort keys the client may ask for to their SQL expressions. An
	// expression may name several columns with commas, "e.last_name, e.first_name", so a
	// sort can use a many-column index; the direction applies to each of them. An
	// expression holds no ASC, DESC or NULLS FIRST/LAST of its own, no ? and no SQL
	// comment: a list with such an expression answers every request with a 500 that names
	// the key.
	Sorts map[string]string
	// Sort is the key used when the request names none, and Desc its direction.
	Sort string
	Desc bool
	// Key is the primary key. Every order ends with it, so paging is stable when the
	// sorted values are equal.
	Key string
	// Tenant is the column that holds a row's tenant, "o.tenant_id", in an application
	// with tenants (Config.Tenant). Page and All then keep only the rows of the request's
	// tenant (Ctx.Tenant). They keep every row only when Config.Tenant itself answered 0
	// for a signed-in request (a staff page over all tenants), so one handler serves the
	// tenant route and the platform route. On any other request (a Public route, an
	// application without Config.Tenant) a list with Tenant is a 500. It filters the list;
	// a lookup by id still needs its own "AND tenant_id = ?".
	Tenant string
	// PageSize is the page size of Page when the request names none, and MaxPageSize the
	// largest pageSize a request may ask for. MaxPageSize is 200 when 0; PageSize is 25
	// when 0, or MaxPageSize when that is smaller. A PageSize above the maximum is an
	// error of the program, answered as a 500.
	PageSize, MaxPageSize int

	where []string
	args  []any
}

// Where keeps the rows that meet a condition. Conditions add up with AND.
func (l *List) Where(condition string, args ...any) {
	l.where = append(l.where, condition)
	l.args = append(l.args, args...)
}

// Search keeps the rows where any of the columns contains the text. An empty text keeps
// every row.
func (l *List) Search(text string, columns ...string) {
	if text == "" || len(columns) == 0 {
		return
	}
	pattern := "%" + strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(text) + "%"
	parts := make([]string, len(columns))
	args := make([]any, len(columns))
	for i, col := range columns {
		parts[i] = col + ` LIKE ? ESCAPE '\'`
		args[i] = pattern
	}
	l.Where("("+strings.Join(parts, " OR ")+")", args...)
}

// In keeps the rows whose column is one of the values. No values keeps every row, as a
// filter nobody has set.
func In[T any](l *List, column string, values []T) {
	if len(values) == 0 {
		return
	}
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	l.Where(column+" IN ("+strings.TrimSuffix(strings.Repeat("?,", len(values)), ",")+")", args...)
}

// Page is the answer of a list: one page of items and the number of rows in all.
type Page struct {
	Items    any `json:"items"`
	Total    int `json:"total"`
	Page     int `json:"page"`
	PageSize int `json:"pageSize"`
}

// Page runs a list for the request. It reads page (from 1), pageSize (1 to
// List.MaxPageSize, List.PageSize when absent), sort and dir (asc or desc) from the query;
// a value that does not read is a 422 that names every parameter of the request that did
// not read (see Values). A reader's error the handler did not return (Values, Ints, Date,
// Bool) still refuses the list with that 422. scan turns the current row into one item.
// The total and the items are one consistent read.
func (c *Ctx[U]) Page(l *List, scan func(*sql.Rows) (any, error)) (*Page, error) {
	size, most := l.PageSize, l.MaxPageSize
	if most == 0 {
		most = 200
	}
	if size == 0 {
		size = min(25, most)
	}
	if size < 1 || most < 1 || size > most {
		return nil, fmt.Errorf("klar: List.PageSize %d does not fit in 1 to List.MaxPageSize %d", size, most)
	}
	page := 1
	if v := c.Param("page"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 {
			c.badParam("page", "Must be 1 or more.", "Må være 1 eller mer.")
		} else {
			page = n
		}
	}
	if v := c.Param("pageSize"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > most {
			m := strconv.Itoa(most)
			c.badParam("pageSize", "Must be 1 to "+m+".", "Må være 1 til "+m+".")
		} else {
			size = n
		}
	}
	if (page - 1) > math.MaxInt/size {
		c.badParam("page", "Page number is too large.", "Sidetallet er for stort.")
		page = 1
	}
	items := []any{}
	total, err := c.run(l, size, (page-1)*size, func(rows *sql.Rows) error {
		item, err := scan(rows)
		items = append(items, item)
		return err
	})
	if err != nil {
		return nil, err
	}
	return &Page{Items: items, Total: total, Page: page, PageSize: size}, nil
}

// maxAll is the most rows Ctx.All reads at once.
const maxAll = 100000

// All runs a list for the request without paging: an export, a count of what a bulk
// action would change, the ids it would change. It reads sort and dir as Page does (page
// and pageSize are not read), refuses as Page does a request whose parameters did not read
// (even a reader's error the handler did not return), calls each for at most limit rows in that order, and
// returns the number of rows that match in all, so total > limit tells that rows were
// left out. A limit of 0 only counts. The count and the rows are one consistent read.
// each reads only its row; collect what you need and act after All returns. An error from
// each ends All and is its error, so a Problem reaches the client. each may be nil only
// when limit is 0. A limit outside 0 to 100 000, or a nil each with a limit, is an error
// of the program, answered as a 500.
func (c *Ctx[U]) All(l *List, limit int, each func(*sql.Rows) error) (total int, err error) {
	if limit < 0 || limit > maxAll {
		return 0, fmt.Errorf("klar: All takes a limit of 0 to %d, got %d", maxAll, limit)
	}
	if each == nil && limit > 0 {
		return 0, fmt.Errorf("klar: All needs each for a limit of %d; nil is only for 0", limit)
	}
	return c.run(l, limit, 0, each)
}

// Filter is the WHERE of a list as Page and All run it, for another query over the same
// rows: a count per status beside the page, a board, a report. cond is "" or " WHERE ..."
// with the list's conditions and its tenant (List.Tenant), and args are its values; the
// values of From come first, so the query is
//
//	cond, args, err := c.Filter(&l)
//	if err != nil {
//		return nil, err
//	}
//	rows, err := c.DB.Query("SELECT i.status, count(*) FROM "+l.From+cond+" GROUP BY i.status", args...)
//
// args hold the values of From, then of the conditions, then the tenant: a ? the query
// has before From (in its select list) takes its value before args, and one after cond
// after them. cond holds only what List.Where, Search and In and List.Tenant put there.
// Filter does not read sort, dir, page or pageSize, so a summary route need not take
// them; like Page it refuses a request whose parameters did not read (see Values). A list
// with Tenant on a request without one is an error, as in Page.
func (c *Ctx[U]) Filter(l *List) (cond string, args []any, err error) {
	if c.params != nil {
		return "", nil, c.params.Err()
	}
	// Each condition stands in parentheses, so an OR in one cannot reach past the AND.
	var where []string
	for _, w := range l.where {
		where = append(where, "("+w+")")
	}
	largs := l.args
	tenant, err := c.tenantRows(l)
	if err != nil {
		return "", nil, err
	}
	if tenant != "" {
		where = append(where, tenant)
		largs = append(largs[:len(largs):len(largs)], c.tenant)
	}
	if len(where) > 0 {
		cond = " WHERE " + strings.Join(where, " AND ")
	}
	// The ? of From come before those of the conditions, as they stand in the SQL.
	return cond, append(append([]any{}, l.FromArgs...), largs...), nil
}

// run counts the rows of a list and calls each for at most limit of them from offset, in
// the request's sort, all in one read transaction (a change is one already).
func (c *Ctx[U]) run(l *List, limit, offset int, each func(*sql.Rows) error) (int, error) {
	order, err := c.order(l)
	if err != nil {
		return 0, err
	}
	cond, args, err := c.Filter(l)
	if err != nil {
		return 0, err
	}
	db := c.DB
	if d, ok := db.(*sql.DB); ok {
		// ReadOnly makes modernc issue a deferred begin, so the DSN's _txlock=immediate does
		// not take the write lock for every list read: never simplify this to Begin().
		tx, err := d.BeginTx(c.R.Context(), &sql.TxOptions{ReadOnly: true})
		if err != nil {
			return 0, err
		}
		defer tx.Rollback()
		db = tx
	}
	var total int
	if err := db.QueryRow("SELECT count(*) FROM "+l.From+cond, args...).Scan(&total); err != nil {
		return 0, err
	}
	if limit == 0 || offset >= total {
		return total, nil
	}
	args = append(args, limit, offset)
	rows, err := db.Query("SELECT "+l.Columns+" FROM "+l.From+cond+order+" LIMIT ? OFFSET ?", args...)
	if err != nil {
		return 0, err
	}
	defer rows.Close()
	for rows.Next() {
		if err := each(rows); err != nil {
			return 0, err
		}
	}
	if err := rows.Err(); err != nil {
		return 0, err
	}
	return total, nil
}

// splitTop splits a sort expression at its commas outside parentheses and quotes, so
// "a, coalesce(b, c)" is two terms; empty terms are dropped.
func splitTop(expr string) []string {
	var out []string
	depth, start := 0, 0
	var quote byte
	for i := 0; i <= len(expr); i++ {
		if i < len(expr) {
			ch := expr[i]
			switch {
			case quote != 0:
				if ch == quote {
					quote = 0
				}
				continue
			case ch == '\'' || ch == '"' || ch == '`':
				quote = ch
				continue
			case ch == '[':
				quote = ']'
				continue
			case ch == '(':
				depth++
				continue
			case ch == ')':
				depth--
				continue
			case ch != ',' || depth > 0:
				continue
			}
		}
		if term := strings.TrimSpace(expr[start:i]); term != "" {
			out = append(out, term)
		}
		start = i + 1
	}
	return out
}

// badSort tells what is wrong with a sort expression, or "" when nothing is.
func badSort(expr string) string {
	if strings.Contains(expr, "--") || strings.Contains(expr, "/*") {
		return "holds an SQL comment"
	}
	if strings.Contains(expr, "?") {
		return "holds a ?"
	}
	for _, term := range splitTop(expr) {
		words := strings.Fields(strings.ToUpper(term))
		last := words[len(words)-1]
		if last == "ASC" || last == "DESC" || (len(words) > 1 && words[len(words)-2] == "NULLS") {
			return "ends in its own direction"
		}
	}
	return ""
}

// order is the ORDER BY of the request's sort and dir, checked against the list.
func (c *Ctx[U]) order(l *List) (string, error) {
	for key, expr := range l.Sorts {
		if bad := badSort(expr); bad != "" {
			return "", fmt.Errorf("klar: List.Sorts[%q] = %q %s; the request's dir gives the direction", key, expr, bad)
		}
	}
	key, dir := l.Sort, "ASC"
	if l.Desc {
		dir = "DESC"
	}
	if v := c.Param("sort"); v != "" {
		if _, ok := l.Sorts[v]; ok {
			key = v
		} else {
			c.badParam("sort", "Unknown sort key.", "Ukjent sorteringsnøkkel.")
		}
	}
	switch strings.ToLower(c.Param("dir")) {
	case "":
	case "asc":
		dir = "ASC"
	case "desc":
		dir = "DESC"
	default:
		c.badParam("dir", "Use asc or desc.", "Bruk asc eller desc.")
	}
	if c.params != nil {
		// Every parameter of the request that did not read, these and the handler's own.
		return "", c.params.Err()
	}
	var order []string
	for _, expr := range splitTop(l.Sorts[key]) {
		order = append(order, expr+" "+dir)
	}
	if l.Key != "" {
		order = append(order, l.Key+" "+dir)
	}
	if len(order) == 0 {
		return "", nil
	}
	return " ORDER BY " + strings.Join(order, ", "), nil
}
