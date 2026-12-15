package main

import (
	"bytes"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"fmt"
	"io"
	"mime"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"
)

func (s *Server) stageFile(w http.ResponseWriter, r *http.Request, a Actor, targetID string) {
	if e := requireRole(a, "sales", "commercial", "procurement", "warehouse", "planner", "quality", "finance", "manager", "customer", "supplier"); e != nil {
		respondError(w, e)
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, (25<<20)+(1<<20))
	if e := r.ParseMultipartForm(1 << 20); e != nil {
		respondError(w, invalid("file", "The upload is invalid or exceeds 25 MiB."))
		return
	}
	defer r.MultipartForm.RemoveAll()
	file, header, e := r.FormFile("file")
	if e != nil {
		respondError(w, invalid("file", "Select one file."))
		return
	}
	defer file.Close()
	body, e := io.ReadAll(io.LimitReader(file, (25<<20)+1))
	if e != nil {
		respondError(w, e)
		return
	}
	if len(body) == 0 || len(body) > 25<<20 {
		respondError(w, invalid("file", "Choose a nonempty file up to 25 MiB."))
		return
	}
	uploadID := r.FormValue("uploadID")
	if len(uploadID) < 8 || len(uploadID) > 160 || strings.ContainsAny(uploadID, "/\\ ") {
		respondError(w, invalid("uploadID", "A stable upload ID is required."))
		return
	}
	revision, e := strconv.Atoi(r.FormValue("revision"))
	if e != nil {
		respondError(w, invalid("revision", "The reviewed record revision is required."))
		return
	}
	tx, e := s.store.db.Begin()
	if e != nil {
		respondError(w, e)
		return
	}
	defer tx.Rollback()
	var active int
	if e = tx.QueryRow(`SELECT active,role,scope FROM memberships WHERE org=? AND actor=?`, a.Org, a.ID).Scan(&active, &a.Role, &a.Scope); e != nil || active != 1 {
		respondError(w, fail(403, "revoked", "Workspace access was revoked during upload."))
		return
	}
	if e := requireRole(a, "sales", "commercial", "procurement", "warehouse", "planner", "quality", "finance", "manager", "customer", "supplier"); e != nil {
		respondError(w, e)
		return
	}
	target, e := authorized(tx, a, targetID)
	if e != nil {
		respondError(w, e)
		return
	}
	if target.Revision != revision {
		respondError(w, fail(409, "conflict", "The target changed during upload. Review it before uploading again."))
		return
	}
	id := a.Org + "-" + a.ID + "-upload-" + uploadID
	var prior []byte
	e = tx.QueryRow(`SELECT body FROM files WHERE id=? AND org=?`, id, a.Org).Scan(&prior)
	if e == nil {
		if !bytes.Equal(prior, body) {
			respondError(w, fail(422, "idempotencyKeyReused", "This upload identity already has different content."))
			return
		}
		respond(w, 200, Outcome{Record: id, Kind: "attachments", Revision: 1, Message: "The existing staged upload was recovered.", Command: uploadID})
		return
	}
	if e != sql.ErrNoRows {
		respondError(w, e)
		return
	}
	hash := sha256.Sum256(body)
	name := filepath.Base(strings.ReplaceAll(header.Filename, "\\", "/"))
	contentType := header.Header.Get("Content-Type")
	attachment := Record{ID: id, Org: a.Org, Kind: "attachments", Title: name, Status: "staged", Customer: target.Customer, Supplier: target.Supplier, CreatedBy: a.ID, Data: Object{"target": target.ID, "targetRevision": revision, "size": len(body), "sha256": hex.EncodeToString(hash[:]), "contentType": contentType, "notes": "Staged only. Review and attach explicitly; uploaded content is never executed."}}
	if !canRead(Actor{Org: a.Org, Role: "customer", Scope: target.Customer}, target) {
		attachment.Customer = ""
	}
	if !canRead(Actor{Org: a.Org, Role: "supplier", Scope: target.Supplier}, target) {
		attachment.Supplier = ""
	}
	if e = insertRecord(tx, &attachment); e != nil {
		respondError(w, e)
		return
	}
	if _, e = tx.Exec(`INSERT INTO files VALUES(?,?,?,?,?,?,?,?)`, id, a.Org, id, name, contentType, body, a.ID, now()); e != nil {
		respondError(w, e)
		return
	}
	if e = appendAudit(tx, a, uploadID, "stage-upload", attachment, "Staged "+name); e != nil {
		respondError(w, e)
		return
	}
	if e = tx.Commit(); e != nil {
		respondError(w, e)
		return
	}
	respond(w, 200, Outcome{Record: id, Kind: "attachments", Revision: 1, Message: "File staged. Attach it after reviewing the target and evidence.", Command: uploadID})
}

func (o Operation) attachment(r Record) (Record, error) {
	if r.CreatedBy != o.actor.ID {
		return r, fail(403, "owner", "Only the uploader may decide this staged upload.")
	}
	if o.command.Action == "cancel" {
		if _, e := o.db.Exec(`DELETE FROM files WHERE org=? AND id=?`, r.Org, r.ID); e != nil {
			return r, e
		}
		r.Status = "cancelled"
		return r, o.save(&r)
	}
	target, e := o.get(str(r.Data, "target"))
	if e != nil {
		return r, e
	}
	if int64(target.Revision) != num(r.Data, "targetRevision") {
		return r, conflictWith(o.actor, target, "The target record changed. Discard this staging and upload against the reviewed revision.")
	}
	r.Parent = target.ID
	r.Status = "attached"
	r.Data["evidence"] = o.command.Fields["reason"]
	return r, o.save(&r)
}

func (s *Server) downloadFile(w http.ResponseWriter, r *http.Request, a Actor, id string) {
	attachment, e := authorized(s.store.db, a, id)
	if e != nil || attachment.Status != "attached" {
		respondError(w, fail(404, "notFound", "File unavailable."))
		return
	}
	if _, e = authorized(s.store.db, a, attachment.Parent); e != nil {
		respondError(w, e)
		return
	}
	var name string
	var body []byte
	e = s.store.db.QueryRow(`SELECT name,body FROM files WHERE org=? AND id=?`, a.Org, id).Scan(&name, &body)
	if e != nil {
		respondError(w, fail(404, "notFound", "File unavailable."))
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": name}))
	w.Header().Set("Content-Length", fmt.Sprint(len(body)))
	_, _ = w.Write(body)
}

func (s *Server) file(w http.ResponseWriter, r *http.Request, a Actor, parts []string) {
	if r.Method == "GET" && len(parts) == 2 {
		s.downloadFile(w, r, a, parts[1])
		return
	}
	if r.Method == "POST" && len(parts) == 3 && parts[2] == "stage" {
		s.stageFile(w, r, a, parts[1])
		return
	}
	respondError(w, fail(405, "methodNotAllowed", "Unsupported file operation."))
}
