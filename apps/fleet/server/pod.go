package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Proof of delivery (plan section 5.5): up to four JPEG, PNG or PDF files of at most 5 MiB on a
// stop, stored once in pod_blobs by their SHA-256 and listed in pod_files.

const (
	maxPodFile  = 5 << 20
	maxPodFiles = 4
	podBodyCap  = 6 << 20
)

// sniff names a file by its first bytes, never by its name or the type the client claims.
func sniff(data []byte) (contentType, kind string) {
	switch {
	case bytes.HasPrefix(data, []byte{0xFF, 0xD8, 0xFF}):
		return "image/jpeg", "photo"
	case bytes.HasPrefix(data, []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n'}):
		return "image/png", "photo"
	case bytes.HasPrefix(data, []byte("%PDF-")):
		return "application/pdf", "document"
	}
	return "", ""
}

// podFileView is one proof file as the run sheet and the order page list it.
type podFileView struct {
	ID          int64  `json:"id"`
	StopID      int64  `json:"stopId"`
	Kind        string `json:"kind"`
	Filename    string `json:"filename"`
	ContentType string `json:"contentType"`
	Size        int    `json:"size"`
	UploadedBy  string `json:"uploadedBy"`
	At          int64  `json:"at"`
	URL         string `json:"url"`
}

func filesOfStop(db querier, stopID int64) ([]podFileView, error) {
	rows, err := db.Query(`SELECT f.id,f.stop_id,f.kind,f.filename,b.content_type,b.size,f.uploaded_by,f.at
		FROM pod_files f JOIN pod_blobs b ON b.sha256=f.sha256 WHERE f.stop_id=? ORDER BY f.id`, stopID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []podFileView{}
	for rows.Next() {
		var f podFileView
		var at string
		if err := rows.Scan(&f.ID, &f.StopID, &f.Kind, &f.Filename, &f.ContentType, &f.Size, &f.UploadedBy, &at); err != nil {
			return nil, err
		}
		f.At, f.URL = millis(at), "/api/pod-files/"+strconv.FormatInt(f.ID, 10)+"/file"
		out = append(out, f)
	}
	return out, rows.Err()
}

// cleanName keeps the base name of an uploaded file, at most 120 characters.
func cleanName(name string) string {
	name = strings.TrimSpace(filepath.Base(strings.ReplaceAll(name, "\\", "/")))
	if name == "" || name == "." || name == "/" {
		name = "proof"
	}
	if r := []rune(name); len(r) > 120 {
		name = string(r[:120])
	}
	return name
}

// podUpload is POST /api/stops/{id}/files: one multipart part named `file`.
func (s *Server) podUpload(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	st, err := loadStop(c.db, c.u, id)
	if err != nil {
		return nil, err
	}
	if st.Status != "pending" && st.Status != "arrived" && c.u.Role == "driver" {
		return nil, wrongState("Stop "+st.Number+" is recorded: its proof can no longer change.", "Stopp "+st.Number+" er registrert: beviset kan ikke lenger endres.")
	}
	var file *klar.Part
	parts := c.Parts()
	for i := range parts {
		if parts[i].Name == "file" {
			if file != nil {
				return nil, fieldProblem("file", "Send one file at a time.", "Send én fil om gangen.")
			}
			file = &parts[i]
		}
	}
	if file == nil || len(file.Body) == 0 {
		return nil, fieldProblem("file", "Choose a file.", "Velg en fil.")
	}
	if len(file.Body) > maxPodFile {
		return nil, fieldProblem("file", "The file is larger than 5 MB.", "Filen er større enn 5 MB.")
	}
	contentType, kind := sniff(file.Body)
	if contentType == "" {
		return nil, fieldProblem("file", "Only JPEG, PNG and PDF files are accepted.", "Bare JPEG-, PNG- og PDF-filer godtas.")
	}
	var count int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM pod_files WHERE stop_id=?", id).Scan(&count); err != nil {
		return nil, err
	}
	if count >= maxPodFiles {
		return nil, fieldProblem("file", "A stop takes at most four files.", "Et stopp tar høyst fire filer.")
	}
	sum := sha256.Sum256(file.Body)
	hash := hex.EncodeToString(sum[:])
	var same int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM pod_files WHERE stop_id=? AND sha256=?", id, hash).Scan(&same); err != nil {
		return nil, err
	}
	if same > 0 {
		return nil, apiError(409, "duplicateFile", "This file is already on the stop.", "Denne filen ligger allerede på stoppet.")
	}
	now := stamp(c.now())
	if _, err := c.db.Exec("INSERT OR IGNORE INTO pod_blobs(sha256,content_type,size,data) VALUES(?,?,?,?)", hash, contentType, len(file.Body), file.Body); err != nil {
		return nil, err
	}
	name := cleanName(file.Filename)
	res, err := c.db.Exec("INSERT INTO pod_files(stop_id,order_id,kind,filename,sha256,uploaded_by,at) VALUES(?,?,?,?,?,?,?)", id, st.OrderID, kind, name, hash, c.u.Name, now)
	if err != nil {
		return nil, err
	}
	fileID, _ := res.LastInsertId()
	c.audit("pod.upload", "stop", id, "Added proof "+name+" to stop "+st.Number, nil)
	files, err := filesOfStop(c.db, id)
	if err != nil {
		return nil, err
	}
	c.Status = http.StatusCreated
	for _, f := range files {
		if f.ID == fileID {
			return f, nil
		}
	}
	return nil, nil
}

// podDelete is DELETE /api/files/{id}. A driver may delete until the stop is recorded; afterwards
// only a manager may, and that opens missingProof (plan section 5.5).
func (s *Server) podDelete(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var stopID int64
	var hash string
	if err := c.db.QueryRow("SELECT stop_id,sha256 FROM pod_files WHERE id=?", id).Scan(&stopID, &hash); err != nil {
		return nil, notFound()
	}
	st, err := loadStop(c.db, c.u, stopID)
	if err != nil {
		return nil, err
	}
	recorded := st.Status != "pending" && st.Status != "arrived"
	if recorded && c.u.Role != "manager" && c.u.Role != "admin" {
		return nil, apiError(403, "forbidden", "Only a manager may remove proof after the stop is recorded.", "Bare en leder kan fjerne bevis etter at stoppet er registrert.")
	}
	if _, err := c.db.Exec("DELETE FROM pod_files WHERE id=?", id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec("DELETE FROM pod_blobs WHERE sha256=? AND NOT EXISTS(SELECT 1 FROM pod_files WHERE sha256=?)", hash, hash); err != nil {
		return nil, err
	}
	if recorded {
		if _, _, err := openException(c.db, "missingProof", excRefs{OrderID: st.OrderID, StopID: st.ID}, c.now()); err != nil {
			return nil, err
		}
	}
	c.audit("pod.delete", "stop", stopID, "Removed proof from stop "+st.Number, nil)
	return nil, nil
}
