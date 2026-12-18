package klar

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"fmt"
	"io"
	"strings"
)

var utf8BOM = []byte{0xEF, 0xBB, 0xBF}

// csvSafeCell neutralizes spreadsheet formula injection (CSV/Excel/Calc) by
// prefixing values that start with '=', '+', '-', '@', '\t', '\r', or '\n',
// or whose leading whitespace is followed by '=', '+', '-', or '@', with a
// single apostrophe.
func csvSafeCell(s string) string {
	if len(s) == 0 {
		return s
	}
	switch s[0] {
	case '=', '+', '-', '@', '\t', '\r', '\n':
		return "'" + s
	}
	if trimmed := strings.TrimLeft(s, " \t\r\n"); len(trimmed) > 0 {
		switch trimmed[0] {
		case '=', '+', '-', '@':
			return "'" + s
		}
	}
	return s
}

func csvSafeRow(row []string) []string {
	out := make([]string, len(row))
	for i, cell := range row {
		out[i] = csvSafeCell(cell)
	}
	return out
}

// CSVExport builds a UTF-8 CSV file with a byte-order mark for Excel compatibility
// and formula-injection neutralization on every header and data cell.
func CSVExport(filename string, headers []string, rows [][]string) File {
	if filename == "" {
		filename = "export.csv"
	}
	var buf bytes.Buffer
	buf.Write(utf8BOM)
	w := csv.NewWriter(&buf)
	if len(headers) > 0 {
		_ = w.Write(csvSafeRow(headers))
	}
	for _, row := range rows {
		_ = w.Write(csvSafeRow(row))
	}
	w.Flush()
	return File{
		Name: filename,
		Type: "text/csv; charset=utf-8",
		Body: buf.Bytes(),
	}
}

// ExportListCSV runs a klar.List through Ctx.All up to limit rows, converts each
// row with rowFn, and returns a safe CSV download File.
func ExportListCSV[U Account](c *Ctx[U], l *List, filename string, headers []string, limit int, rowFn func(*sql.Rows) ([]string, error)) (File, error) {
	if rowFn == nil && limit > 0 {
		return File{}, fmt.Errorf("klar: ExportListCSV needs rowFn for a limit of %d", limit)
	}
	var collected [][]string
	var each func(*sql.Rows) error
	if limit > 0 {
		each = func(rows *sql.Rows) error {
			rec, err := rowFn(rows)
			if err != nil {
				return err
			}
			collected = append(collected, rec)
			return nil
		}
	}
	if _, err := c.All(l, limit, each); err != nil {
		return File{}, err
	}
	return CSVExport(filename, headers, collected), nil
}

// CSVImportRow is one parsed and validated row in a two-phase CSV import preview.
type CSVImportRow struct {
	Row    int               `json:"row"`
	Data   any               `json:"data,omitempty"`
	Errors map[string]string `json:"errors,omitempty"`
}

// CSVImportPreview is the result of phase 1 of a two-phase CSV import: headers,
// counts, and per-row parsed values or validation errors for user review before
// committing.
type CSVImportPreview struct {
	Headers    []string       `json:"headers"`
	TotalRows  int            `json:"totalRows"`
	ValidRows  int            `json:"validRows"`
	ErrorCount int            `json:"errorCount"`
	Rows       []CSVImportRow `json:"rows"`
}

// defaultMaxImportRows is used when ParseCSVImport is called with maxRows <= 0.
const defaultMaxImportRows = 10000

// maxCSVImportBytes bounds the size of a CSV stream read by ParseCSVImport.
const maxCSVImportBytes int64 = 10 << 20 // 10 MiB

// ParseCSVImport parses a CSV stream (stripping any leading UTF-8 BOM) and runs
// validate on every data row so the caller can preview parsed records and field
// errors before committing. rowNum passed to validate is the 1-based data row
// index. Returning a non-empty error map marks that row invalid.
func ParseCSVImport(r io.Reader, maxRows int, validate func(rowNum int, row map[string]string) (any, map[string]string)) (*CSVImportPreview, error) {
	if r == nil {
		return nil, fmt.Errorf("klar: ParseCSVImport reader is nil")
	}
	if maxRows <= 0 {
		maxRows = defaultMaxImportRows
	}
	raw, err := io.ReadAll(io.LimitReader(r, maxCSVImportBytes+1))
	if err != nil {
		return nil, err
	}
	if int64(len(raw)) > maxCSVImportBytes {
		return nil, fail(422, "invalidCSV", fmt.Sprintf("CSV exceeds maximum size of %d bytes.", maxCSVImportBytes))
	}
	raw = bytes.TrimPrefix(raw, utf8BOM)

	cr := csv.NewReader(bytes.NewReader(raw))
	cr.FieldsPerRecord = -1

	headerRec, err := cr.Read()
	if err == io.EOF {
		return nil, fail(422, "invalidCSV", "CSV has no header row.")
	}
	if err != nil {
		return nil, fail(422, "invalidCSV", fmt.Sprintf("CSV header is invalid: %v", err))
	}
	headers := make([]string, len(headerRec))
	seen := make(map[string]bool, len(headerRec))
	for i, h := range headerRec {
		h = strings.TrimSpace(h)
		if h == "" {
			return nil, fail(422, "invalidCSV", fmt.Sprintf("CSV header column %d is empty.", i+1))
		}
		if seen[h] {
			return nil, fail(422, "invalidCSV", fmt.Sprintf("Duplicate CSV header %q.", h))
		}
		seen[h] = true
		headers[i] = h
	}

	preview := &CSVImportPreview{
		Headers: headers,
		Rows:    []CSVImportRow{},
	}

	rowNum := 0
	for {
		rec, err := cr.Read()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, fail(422, "invalidCSV", fmt.Sprintf("CSV parse error at row %d: %v", rowNum+1, err))
		}
		if isBlankCSVRecord(rec) {
			continue
		}
		rowNum++
		if rowNum > maxRows {
			return nil, fail(422, "invalidCSV", fmt.Sprintf("CSV exceeds maximum of %d rows.", maxRows))
		}
		rowMap := make(map[string]string, len(headers))
		for i, h := range headers {
			if i < len(rec) {
				rowMap[h] = rec[i]
			} else {
				rowMap[h] = ""
			}
		}
		var data any = rowMap
		var rowErrs map[string]string
		if validate != nil {
			data, rowErrs = validate(rowNum, rowMap)
		}
		entry := CSVImportRow{Row: rowNum}
		if len(rowErrs) > 0 {
			entry.Errors = rowErrs
			preview.ErrorCount++
		} else {
			entry.Data = data
			preview.ValidRows++
		}
		preview.Rows = append(preview.Rows, entry)
	}
	preview.TotalRows = rowNum
	return preview, nil
}

func isBlankCSVRecord(rec []string) bool {
	for _, cell := range rec {
		if strings.TrimSpace(cell) != "" {
			return false
		}
	}
	return true
}
