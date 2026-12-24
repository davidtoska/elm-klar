package main

import (
	"bytes"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"net/http"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// stageFile answers POST P/files/{id}/stage (klar-go App.Upload, its uploadID is the
// Idempotency-Key): the file is kept staged on the target until a person attaches it.
func (s *Store) stageFile(c *klar.Ctx[*Member]) (any, error) {
	a, targetID := c.User.Actor, c.R.PathValue("id")
	if e := requireRole(a, "sales", "commercial", "procurement", "warehouse", "planner", "quality", "finance", "manager", "customer", "supplier"); e != nil {
		return nil, e
	}
	var file *klar.Part
	values := map[string]string{}
	for _, p := range c.Parts() {
		if p.Name == "file" && p.Filename != "" && file == nil {
			part := p
			file = &part
		} else if p.Filename == "" {
			values[p.Name] = string(p.Body)
		}
	}
	if file == nil {
		return nil, invalid("file", say("Select one file.", "Velg én fil."))
	}
	body := file.Body
	if len(body) == 0 || len(body) > 25<<20 {
		return nil, invalid("file", say("Choose a nonempty file up to 25 MiB.", "Velg en fil med innhold, på høyst 25 MiB."))
	}
	uploadID := values["uploadID"]
	if len(uploadID) < 8 || len(uploadID) > 160 || strings.ContainsAny(uploadID, "/\\ ") {
		return nil, invalid("uploadID", say("A stable upload ID is required.", "Opplastingen må ha en fast id."))
	}
	revision, e := strconv.Atoi(values["revision"])
	if e != nil {
		return nil, invalid("revision", say("The reviewed record revision is required.", "Oppgi versjonen av posten du så på."))
	}
	tx := c.DB
	var active int
	if e = tx.QueryRow(`SELECT active,role,scope FROM memberships WHERE org=? AND actor=?`, a.Org, a.ID).Scan(&active, &a.Role, &a.Scope); e != nil || active != 1 {
		return nil, fail(403, "revoked", say("Workspace access was revoked during upload.", "Tilgangen til arbeidsområdet ble trukket tilbake under opplastingen."))
	}
	if e := requireRole(a, "sales", "commercial", "procurement", "warehouse", "planner", "quality", "finance", "manager", "customer", "supplier"); e != nil {
		return nil, e
	}
	target, e := authorized(tx, a, targetID)
	if e != nil {
		return nil, e
	}
	if target.Revision != revision {
		return nil, fail(409, "conflict", say("The target changed during upload. Review it before uploading again.", "Posten ble endret under opplastingen. Se på den før du laster opp igjen."))
	}
	id := a.Org + "-" + a.ID + "-upload-" + uploadID
	var prior []byte
	e = tx.QueryRow(`SELECT body FROM files WHERE id=? AND org=?`, id, a.Org).Scan(&prior)
	if e == nil {
		if !bytes.Equal(prior, body) {
			return nil, fail(422, "idempotencyKeyReused", say("This upload identity already has different content.", "Denne opplastings-id-en har alt et annet innhold."))
		}
		return Outcome{Record: id, Kind: "attachments", Revision: 1, Message: say("The existing staged upload was recovered.", "Filen som alt var lastet opp, ble hentet fram igjen."), Command: uploadID}, nil
	}
	if e != sql.ErrNoRows {
		return nil, e
	}
	hash := sha256.Sum256(body)
	name := file.Filename
	contentType := file.Type
	attachment := Record{ID: id, Org: a.Org, Kind: "attachments", Title: name, Status: "staged", Customer: target.Customer, Supplier: target.Supplier, CreatedBy: a.ID, Data: Object{"target": target.ID, "targetRevision": revision, "size": len(body), "sha256": hex.EncodeToString(hash[:]), "contentType": contentType, "notes": say("Staged only. Review and attach explicitly; uploaded content is never executed.", "Bare lastet opp. Se over filen og legg den ved selv; innholdet blir aldri kjørt.")}}
	if !canRead(Actor{Org: a.Org, Role: "customer", Scope: target.Customer}, target) {
		attachment.Customer = ""
	}
	if !canRead(Actor{Org: a.Org, Role: "supplier", Scope: target.Supplier}, target) {
		attachment.Supplier = ""
	}
	if e = insertRecord(tx, &attachment); e != nil {
		return nil, e
	}
	if _, e = tx.Exec(`INSERT INTO files VALUES(?,?,?,?,?,?,?,?)`, id, a.Org, id, name, contentType, body, a.ID, now()); e != nil {
		return nil, e
	}
	if e = appendAudit(tx, a, uploadID, "stage-upload", attachment, "Staged "+name); e != nil {
		return nil, e
	}
	return Outcome{Record: id, Kind: "attachments", Revision: 1, Message: say("File staged. Attach it after reviewing the target and evidence.", "Filen er lastet opp. Legg den ved når du har sett over posten og filen."), Command: uploadID}, nil
}

func (o Operation) attachment(r Record) (Record, error) {
	if r.CreatedBy != o.actor.ID {
		return r, fail(403, "owner", say("Only the uploader may decide this staged upload.", "Bare den som lastet opp filen, kan avgjøre hva som skjer med den."))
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
		return r, conflictWith(o.actor, target, say("The target record changed. Discard this staging and upload against the reviewed revision.", "Posten er endret. Forkast denne filen og last den opp på nytt mot versjonen du har sett på."))
	}
	r.Parent = target.ID
	r.Status = "attached"
	r.Data["evidence"] = o.command.Fields["reason"]
	return r, o.save(&r)
}

func (s *Server) downloadFile(r *http.Request, a Actor, id string) (any, error) {
	attachment, e := authorized(s.store.db, a, id)
	if e != nil || attachment.Status != "attached" {
		return nil, fail(404, "notFound", say("File unavailable.", "Filen er ikke tilgjengelig."))
	}
	if _, e = authorized(s.store.db, a, attachment.Parent); e != nil {
		return nil, e
	}
	var name string
	var body []byte
	e = s.store.db.QueryRow(`SELECT name,body FROM files WHERE org=? AND id=?`, a.Org, id).Scan(&name, &body)
	if e != nil {
		return nil, fail(404, "notFound", say("File unavailable.", "Filen er ikke tilgjengelig."))
	}
	return klar.File{Name: name, Type: "application/octet-stream", Body: body}, nil
}
