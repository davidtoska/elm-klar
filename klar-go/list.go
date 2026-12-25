package klar

import (
	"database/sql"
	"errors"
	"fmt"
	"maps"
	"slices"
	"strconv"
	"strings"

	"github.com/davidtoska/elm-klar/klar-go/internal/probe"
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
	// Joins are the joins only Columns needs: the names a row shows. The list then counts,
	// filters, sorts and skips rows in From alone, and joins only the rows it answers with,
	// so a late page of a large table stays fast. Page and All give the same rows as with
	// the join in From. "" for none.
	//
	//	From:    "orders o",
	//	Joins:   "JOIN customers c ON c.id = o.customer_id LEFT JOIN users u ON u.id = o.owner_id",
	//	Columns: "o.id, o.number, c.name, u.name",
	//
	// A join that Where, Search, In, Tenant or a key of Sorts names stays in From (add it
	// there only when the request filters or sorts by it, if that matters). With Joins a
	// sort sees From alone: one that names a column of Joins, or an alias Columns gives
	// ("count(*) AS total"), is a 500 with SQLite's "no such column", and a name that is
	// both an alias and a column of From is the column. Write such names without double
	// quotes, since SQLite reads a quoted name it does not find as a text. A scalar
	// subquery in Columns does the same work as a join here. Each row of From has exactly
	// one row in Joins: write LEFT JOIN where there may be none, and never a join that
	// finds several; rows dropped or doubled by Joins are an error of the program, answered
	// as a 500. Key is required with Joins and names its table ("o.id"), and Joins holds no ?.
	Joins string
	// FromArgs are the values of the ? in From, in order: a path id or a date range a
	// subquery filters on, which Where cannot reach because it stands outside From.
	FromArgs []any
	// Sorts maps the sort keys the client may ask for to their SQL expressions. An
	// expression may name several columns with commas, "e.last_name, e.first_name", so a
	// sort can use a many-column index; the direction applies to each of them. An
	// expression holds no ASC, DESC or NULLS FIRST/LAST of its own, no ? and no SQL
	// comment: a list with such an expression answers every request with a 500 that names
	// the key. With Joins it names only columns of From, no column of Joins and no alias of
	// Columns.
	Sorts map[string]string
	// Sort is the key of Sorts used when the request names none, and Desc its direction
	// (never a "-" in the key). "" sorts by Key alone; a text that is no key of Sorts is an
	// error of the program, answered as a 500.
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

// LikePattern is the value that makes a LIKE of your own find the rows that contain the text,
// with a % or _ in it read as itself. The SQL names the escape character:
//
//	c.DB.QueryContext(ctx, `SELECT id, name FROM customers WHERE name LIKE ? ESCAPE '\' LIMIT 20`, klar.LikePattern(q))
//
// A list needs only Search, which does this.
func LikePattern(text string) string {
	return "%" + strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(text) + "%"
}

// Search keeps the rows where any of the columns contains the text. An empty text keeps
// every row. For a query that is no list, see [LikePattern].
func (l *List) Search(text string, columns ...string) {
	if text == "" || len(columns) == 0 {
		return
	}
	pattern := LikePattern(text)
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
// List.Joins is not part of cond: a query that needs a column of it adds it after From.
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
	order, shown, err := c.order(l)
	if err != nil {
		return 0, err
	}
	if l.Joins != "" && l.Key == "" {
		return 0, errors.New("klar: List.Joins needs List.Key, the primary key of From (\"o.id\")")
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
	seen := func(string, []any) error { return nil }
	if p := probe.Of(c.R); p != nil && p.List != nil {
		seen = func(query string, args []any) error { return p.List(db.Query, query, args) }
	}
	var total int
	query := "SELECT count(*) FROM " + l.From + cond
	if err := seen(query, args); err != nil {
		return 0, err
	}
	if err := db.QueryRow(query, args...).Scan(&total); err != nil {
		return 0, err
	}
	if limit == 0 {
		return total, nil
	}
	args = append(args, limit, offset)
	query = "SELECT " + l.Columns + " FROM " + l.From + cond + order + " LIMIT ? OFFSET ?"
	if l.Joins != "" {
		// The keys of the page first, from From alone; then the row of each, sorted again.
		// From stands twice, and so do its values.
		keys := "SELECT " + l.Key + " FROM " + l.From + cond + order + " LIMIT ? OFFSET ?"
		// Inside the page query a name From does not have would mean a column of Joins or an
		// alias of Columns (in a WITH too): the wrong rows, sorted anew for each row. So SQLite
		// first compiles, without running it, the key query alone, where such a name is an error.
		plan, err := db.Query("EXPLAIN QUERY PLAN "+keys, args...)
		if err != nil {
			return 0, fmt.Errorf("klar: with List.Joins, Sorts and Key name only columns of List.From: %w", err)
		}
		plan.Close()
		query = "SELECT " + l.Columns + " FROM " + l.From + " " + l.Joins + " WHERE " + l.Key + " IN (" + keys + ")" + shown
		args = append(append([]any{}, l.FromArgs...), args...)
	}
	// Told even when the page is empty, so klartest.Scans sees the plan without any rows.
	if err := seen(query, args); err != nil {
		return 0, err
	}
	if offset >= total {
		return total, nil
	}
	rows, err := db.Query(query, args...)
	if err != nil {
		return 0, err
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		n++
		if err := each(rows); err != nil {
			return 0, err
		}
	}
	if err := rows.Err(); err != nil {
		return 0, err
	}
	if want := min(limit, total-offset); l.Joins != "" && n != want {
		return 0, fmt.Errorf("klar: List.Joins turned %d rows of From into %d; every row needs exactly one (use LEFT JOIN where there may be none)", want, n)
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

// order is the ORDER BY of the request's sort and dir, checked against the list. shown is
// the same order for the outer query of List.Joins: a term that is one bare name would there
// mean an alias of Columns before a column of From, and as an expression it does not.
func (c *Ctx[U]) order(l *List) (order, shown string, err error) {
	for key, expr := range l.Sorts {
		if bad := badSort(expr); bad != "" {
			return "", "", fmt.Errorf("klar: List.Sorts[%q] = %q %s; the request's dir gives the direction", key, expr, bad)
		}
	}
	if _, ok := l.Sorts[l.Sort]; l.Sort != "" && !ok {
		return "", "", fmt.Errorf("klar: List.Sort is %q, which is no key of List.Sorts (%s); a descending default is List.Desc",
			l.Sort, strings.Join(slices.Sorted(maps.Keys(l.Sorts)), ", "))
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
		return "", "", c.params.Err()
	}
	var terms, expressions []string
	for _, expr := range splitTop(l.Sorts[key]) {
		terms = append(terms, expr+" "+dir)
		expressions = append(expressions, "+("+expr+") "+dir)
	}
	if l.Key != "" {
		terms = append(terms, l.Key+" "+dir)
		expressions = append(expressions, l.Key+" "+dir)
	}
	if len(terms) == 0 {
		return "", "", nil
	}
	return " ORDER BY " + strings.Join(terms, ", "), " ORDER BY " + strings.Join(expressions, ", "), nil
}
