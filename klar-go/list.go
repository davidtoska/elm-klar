package klar

import (
	"database/sql"
	"strconv"
	"strings"
)

// List is one paged, sorted, filtered query: the server side of a table. The SQL in it is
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
// scan turns the current row into one item.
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
	key, dir := l.Sort, "ASC"
	if l.Desc {
		dir = "DESC"
	}
	if v := c.Param("sort"); v != "" {
		if _, ok := l.Sorts[v]; !ok {
			return nil, c.Invalid("sort", "Unknown sort key.", "Ukjent sorteringsnøkkel.")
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
		return nil, c.Invalid("dir", "Use asc or desc.", "Bruk asc eller desc.")
	}
	var order []string
	if expr := l.Sorts[key]; expr != "" {
		order = append(order, expr+" "+dir)
	}
	if l.Key != "" {
		order = append(order, l.Key+" "+dir)
	}
	cond := ""
	if len(l.where) > 0 {
		cond = " WHERE " + strings.Join(l.where, " AND ")
	}
	var total int
	if err := c.DB.QueryRow("SELECT count(*) FROM "+l.From+cond, l.args...).Scan(&total); err != nil {
		return nil, err
	}
	query := "SELECT " + l.Columns + " FROM " + l.From + cond
	if len(order) > 0 {
		query += " ORDER BY " + strings.Join(order, ", ")
	}
	args := append(append([]any{}, l.args...), size, (page-1)*size)
	rows, err := c.DB.Query(query+" LIMIT ? OFFSET ?", args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []any{}
	for rows.Next() {
		item, err := scan(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, item)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	return &Page{Items: items, Total: total, Page: page, PageSize: size}, nil
}
