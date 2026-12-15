package klar

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"
)

// List is one sorted, filtered query, paged by Page or read whole by All: the server side
// of a table. The SQL in it is
// written by the programmer; text from the request reaches the database only as an
// argument, and a sort key only through Sorts.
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
	From    string // the tables and joins
	// Sorts maps the sort keys the client may ask for to their SQL expressions.
	Sorts map[string]string
	// Sort is the key used when the request names none, and Desc its direction.
	Sort string
	Desc bool
	// Key is the primary key. Every order ends with it, so paging is stable when the
	// sorted values are equal.
	Key string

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

// Page runs a list for the request. It reads page (from 1), pageSize (1 to 200, 25 when
// absent), sort and dir (asc or desc) from the query; a value that does not read is a 422.
// scan turns the current row into one item. The total and the items are one consistent
// read.
func (c *Ctx[U]) Page(l *List, scan func(*sql.Rows) (any, error)) (*Page, error) {
	page, size := 1, 25
	if v := c.Param("page"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 {
			return nil, c.Invalid("page", "Must be 1 or more.", "Må være 1 eller mer.")
		}
		page = n
	}
	if v := c.Param("pageSize"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > 200 {
			return nil, c.Invalid("pageSize", "Must be 1 to 200.", "Må være 1 til 200.")
		}
		size = n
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
// and pageSize are not read), calls each for at most limit rows in that order, and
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

// run counts the rows of a list and calls each for at most limit of them from offset, in
// the request's sort, all in one read transaction (a change is one already).
func (c *Ctx[U]) run(l *List, limit, offset int, each func(*sql.Rows) error) (int, error) {
	order, err := c.order(l)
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
	cond := ""
	if len(l.where) > 0 {
		cond = " WHERE " + strings.Join(l.where, " AND ")
	}
	var total int
	if err := db.QueryRow("SELECT count(*) FROM "+l.From+cond, l.args...).Scan(&total); err != nil {
		return 0, err
	}
	if limit == 0 || offset >= total {
		return total, nil
	}
	args := append(append([]any{}, l.args...), limit, offset)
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

// order is the ORDER BY of the request's sort and dir, checked against the list.
func (c *Ctx[U]) order(l *List) (string, error) {
	key, dir := l.Sort, "ASC"
	if l.Desc {
		dir = "DESC"
	}
	if v := c.Param("sort"); v != "" {
		if _, ok := l.Sorts[v]; !ok {
			return "", c.Invalid("sort", "Unknown sort key.", "Ukjent sorteringsnøkkel.")
		}
		key = v
	}
	switch strings.ToLower(c.Param("dir")) {
	case "":
	case "asc":
		dir = "ASC"
	case "desc":
		dir = "DESC"
	default:
		return "", c.Invalid("dir", "Use asc or desc.", "Bruk asc eller desc.")
	}
	var order []string
	if expr := l.Sorts[key]; expr != "" {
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
