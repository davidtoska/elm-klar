package klar

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"unicode/utf8"
)

const attachmentsSchema = `
CREATE TABLE IF NOT EXISTS klar_attachments(
  id INTEGER PRIMARY KEY,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  entity TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  filename TEXT NOT NULL,
  content_type TEXT NOT NULL,
  size INTEGER NOT NULL,
  sha256 TEXT NOT NULL,
  user_id INTEGER NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS klar_attachments_entity ON klar_attachments(tenant_id, entity, entity_id, created_at, id);
CREATE INDEX IF NOT EXISTS klar_attachments_sha ON klar_attachments(sha256);
`

const defaultAttachmentMaxBytes int64 = 10 << 20 // 10 MiB

// AttachmentConfig configures content-addressed attachment storage and routes.
type AttachmentConfig struct {
	Dir             string
	MaxBytes        int64
	AllowedTypes    []string // e.g. ["image/png", "application/pdf", "image/*"]; empty allows any
	ReadPermission  string
	WritePermission string
}

// Attachment is the metadata of one stored file attached to an entity record.
type Attachment struct {
	ID          int64  `json:"id"`
	Entity      string `json:"entity"`
	EntityID    string `json:"entityId"`
	Filename    string `json:"filename"`
	ContentType string `json:"contentType"`
	Size        int64  `json:"size"`
	SHA256      string `json:"sha256"`
	UserID      int64  `json:"userId"`
	CreatedAt   string `json:"createdAt"`
}

// EnableAttachments creates klar_attachments, ensures cfg.Dir exists, and
// registers tenant-scoped, audited, content-addressed attachment routes:
//   - POST /api/attachments/{entity}/{id} (multipart upload via App.Upload)
//   - GET /api/attachments/{entity}/{id}
//   - GET /api/attachments/{id}/download (returns klar.File)
//   - DELETE /api/attachments/{id}
func (a *App[U]) EnableAttachments(cfg AttachmentConfig) error {
	if strings.TrimSpace(cfg.Dir) == "" {
		return fmt.Errorf("klar: EnableAttachments requires AttachmentConfig.Dir")
	}
	if cfg.ReadPermission == "" || cfg.WritePermission == "" {
		return fmt.Errorf("klar: EnableAttachments requires ReadPermission and WritePermission")
	}
	if cfg.MaxBytes <= 0 {
		cfg.MaxBytes = defaultAttachmentMaxBytes
	}
	baseDir, err := filepath.Abs(cfg.Dir)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(baseDir, 0o700); err != nil {
		return err
	}
	if _, err := a.db.Exec(attachmentsSchema); err != nil {
		return err
	}

	a.Upload("POST /api/attachments/{entity}/{id}", cfg.WritePermission, cfg.MaxBytes, func(c *Ctx[U]) (any, error) {
		entity := c.R.PathValue("entity")
		entityID := c.R.PathValue("id")
		if !isValidSQLIdent(entity) {
			return nil, c.NotFound()
		}
		if _, err := auditID(entityID); err != nil {
			return nil, c.NotFound()
		}

		var file Part
		for _, p := range c.Parts() {
			if p.Filename != "" {
				if p.Name == "file" {
					file = p
					break
				}
				if file.Filename == "" {
					file = p
				}
			}
		}
		if file.Filename == "" || len(file.Body) == 0 {
			return nil, c.Invalid("file", "Choose a file.", "Velg en fil.")
		}

		detected := http.DetectContentType(file.Body)
		mediaType, _, err := mime.ParseMediaType(detected)
		if err != nil || mediaType == "" {
			mediaType = "application/octet-stream"
		}
		if len(cfg.AllowedTypes) > 0 && !attachmentTypeAllowed(mediaType, cfg.AllowedTypes) {
			return nil, c.Invalid("file", "This file type is not allowed.", "Denne filtypen er ikke tillatt.")
		}

		sumBytes := sha256.Sum256(file.Body)
		sumHex := hex.EncodeToString(sumBytes[:])
		if _, err := casBlobPath(baseDir, sumHex); err != nil {
			return nil, err
		}

		safeName := sanitizeAttachmentName(file.Filename)
		now := stamp(c.Now())
		size := int64(len(file.Body))
		res, err := c.DB.Exec(
			`INSERT INTO klar_attachments(tenant_id, entity, entity_id, filename, content_type, size, sha256, user_id, created_at)
			 VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			c.Tenant(), entity, entityID, safeName, mediaType, size, sumHex, c.userID, now,
		)
		if err != nil {
			return nil, err
		}
		id, err := res.LastInsertId()
		if err != nil {
			return nil, err
		}
		if err := c.Audit("attachment.upload", entity, entityID, "Uploaded "+safeName, map[string]any{
			"attachmentId": id,
			"filename":     safeName,
			"size":         size,
			"sha256":       sumHex,
		}); err != nil {
			return nil, err
		}
		created, err := writeCASBlob(baseDir, sumHex, file.Body)
		if err != nil {
			return nil, err
		}
		if created {
			c.OnRefusal(func() error {
				var remaining int
				if err := c.DB.QueryRow(`SELECT COUNT(*) FROM klar_attachments WHERE sha256 = ?`, sumHex).Scan(&remaining); err != nil {
					return err
				}
				if remaining == 0 {
					return removeCASBlob(baseDir, sumHex)
				}
				return nil
			})
		}
		c.Status = http.StatusCreated
		return Attachment{
			ID:          id,
			Entity:      entity,
			EntityID:    entityID,
			Filename:    safeName,
			ContentType: mediaType,
			Size:        size,
			SHA256:      sumHex,
			UserID:      c.userID,
			CreatedAt:   now,
		}, nil
	})

	a.Route("GET /api/attachments/{entity}/{id}", cfg.ReadPermission, func(c *Ctx[U]) (any, error) {
		entity := c.R.PathValue("entity")
		entityID := c.R.PathValue("id")
		if !isValidSQLIdent(entity) {
			return nil, c.NotFound()
		}
		if _, err := auditID(entityID); err != nil {
			return nil, c.NotFound()
		}
		rows, err := c.DB.Query(
			`SELECT id, entity, entity_id, filename, content_type, size, sha256, user_id, created_at
			 FROM klar_attachments
			 WHERE tenant_id = ? AND entity = ? AND entity_id = ?
			 ORDER BY created_at ASC, id ASC`,
			c.Tenant(), entity, entityID,
		)
		if err != nil {
			return nil, err
		}
		defer rows.Close()

		items := []Attachment{}
		for rows.Next() {
			var att Attachment
			if err := rows.Scan(&att.ID, &att.Entity, &att.EntityID, &att.Filename, &att.ContentType, &att.Size, &att.SHA256, &att.UserID, &att.CreatedAt); err != nil {
				return nil, err
			}
			items = append(items, att)
		}
		if err := rows.Err(); err != nil {
			return nil, err
		}
		return map[string]any{"items": items}, nil
	})

	a.Route("GET /api/attachments/{id}/download", cfg.ReadPermission, func(c *Ctx[U]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		var att Attachment
		err = c.DB.QueryRow(
			`SELECT id, entity, entity_id, filename, content_type, size, sha256, user_id, created_at
			 FROM klar_attachments
			 WHERE id = ? AND tenant_id = ?`,
			id, c.Tenant(),
		).Scan(&att.ID, &att.Entity, &att.EntityID, &att.Filename, &att.ContentType, &att.Size, &att.SHA256, &att.UserID, &att.CreatedAt)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, c.NotFound()
		}
		if err != nil {
			return nil, err
		}
		p, err := casBlobPath(baseDir, att.SHA256)
		if err != nil {
			return nil, err
		}
		data, err := os.ReadFile(p)
		if err != nil {
			if errors.Is(err, os.ErrNotExist) {
				return nil, c.NotFound()
			}
			return nil, err
		}
		return File{Name: att.Filename, Type: att.ContentType, Body: data}, nil
	})

	a.Route("DELETE /api/attachments/{id}", cfg.WritePermission, func(c *Ctx[U]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		var att Attachment
		err = c.DB.QueryRow(
			`SELECT id, entity, entity_id, filename, content_type, size, sha256, user_id, created_at
			 FROM klar_attachments
			 WHERE id = ? AND tenant_id = ?`,
			id, c.Tenant(),
		).Scan(&att.ID, &att.Entity, &att.EntityID, &att.Filename, &att.ContentType, &att.Size, &att.SHA256, &att.UserID, &att.CreatedAt)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, c.NotFound()
		}
		if err != nil {
			return nil, err
		}
		if _, err := c.DB.Exec(`DELETE FROM klar_attachments WHERE id = ? AND tenant_id = ?`, id, c.Tenant()); err != nil {
			return nil, err
		}
		if err := c.Audit("attachment.delete", att.Entity, att.EntityID, "Deleted "+att.Filename, map[string]any{
			"attachmentId": id,
			"filename":     att.Filename,
		}); err != nil {
			return nil, err
		}
		digest := att.SHA256
		c.OnCommit(func() {
			var remaining int
			if err := a.db.QueryRow(`SELECT COUNT(*) FROM klar_attachments WHERE sha256 = ?`, digest).Scan(&remaining); err == nil && remaining == 0 {
				_ = removeCASBlob(baseDir, digest)
			}
		})
		c.Status = http.StatusNoContent
		return nil, nil
	})

	return nil
}

// casBlobPath validates that sum is strictly 64 lowercase hexadecimal characters
// and returns <baseDir>/<sum[:2]>/<sum>, ensuring path traversal is impossible.
func casBlobPath(baseDir, sum string) (string, error) {
	if len(sum) != 64 {
		return "", fmt.Errorf("klar: invalid sha256 digest length")
	}
	for i := 0; i < 64; i++ {
		c := sum[i]
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) {
			return "", fmt.Errorf("klar: invalid sha256 digest")
		}
	}
	cleanBase := filepath.Clean(baseDir)
	target := filepath.Join(cleanBase, sum[:2], sum)
	rel, err := filepath.Rel(cleanBase, target)
	if err != nil || strings.HasPrefix(rel, "..") || filepath.IsAbs(rel) {
		return "", fmt.Errorf("klar: attachment path escapes storage directory")
	}
	return target, nil
}

// writeCASBlob writes data to its content-addressed path via a temporary file and
// atomic rename. If the digest already exists on disk, the write is deduplicated
// and created is false.
func writeCASBlob(baseDir, sum string, data []byte) (created bool, err error) {
	target, err := casBlobPath(baseDir, sum)
	if err != nil {
		return false, err
	}
	if _, err := os.Stat(target); err == nil {
		return false, nil
	}
	shardDir := filepath.Dir(target)
	if err := os.MkdirAll(shardDir, 0o700); err != nil {
		return false, err
	}
	tmp, err := os.CreateTemp(shardDir, ".tmp-*")
	if err != nil {
		return false, err
	}
	tmpName := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpName)
		}
	}()
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return false, err
	}
	if err := tmp.Close(); err != nil {
		return false, err
	}
	if err := os.Rename(tmpName, target); err != nil {
		return false, err
	}
	cleanup = false
	return true, nil
}

// removeCASBlob deletes an unreferenced content-addressed blob from disk and
// removes its parent shard directory if empty.
func removeCASBlob(baseDir, sum string) error {
	target, err := casBlobPath(baseDir, sum)
	if err != nil {
		return err
	}
	if err := os.Remove(target); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	_ = os.Remove(filepath.Dir(target))
	return nil
}

// sanitizeAttachmentName strips directory components, control characters, and
// leading dots from a user-supplied filename so it is safe as a download label.
func sanitizeAttachmentName(name string) string {
	name = strings.ReplaceAll(name, "\\", "/")
	if i := strings.LastIndexByte(name, '/'); i >= 0 {
		name = name[i+1:]
	}
	var b strings.Builder
	for _, r := range name {
		if r < 0x20 || r == 0x7f || r == '/' || r == '\\' {
			continue
		}
		b.WriteRune(r)
	}
	clean := strings.TrimSpace(b.String())
	clean = strings.TrimLeft(clean, ".")
	if len(clean) > 255 {
		clean = truncateUTF8Bytes(clean, 255)
	}
	if clean == "" {
		return "file"
	}
	return clean
}

func truncateUTF8Bytes(s string, maxBytes int) string {
	if len(s) <= maxBytes {
		return s
	}
	n := 0
	for idx, r := range s {
		rl := utf8.RuneLen(r)
		if idx+rl > maxBytes {
			break
		}
		n = idx + rl
	}
	return s[:n]
}

// safeDispositionFilename strips path separators and control characters from a
// Content-Disposition filename so mime.FormatMediaType never falls back to inline.
func safeDispositionFilename(name string) string {
	name = strings.ReplaceAll(name, "\\", "/")
	if i := strings.LastIndexByte(name, '/'); i >= 0 {
		name = name[i+1:]
	}
	var b strings.Builder
	for _, r := range name {
		if r < 0x20 || r == 0x7f || r == '/' || r == '\\' {
			continue
		}
		b.WriteRune(r)
	}
	clean := truncateUTF8Bytes(strings.TrimSpace(b.String()), 255)
	if clean == "" {
		return "download"
	}
	return clean
}

func attachmentTypeAllowed(mediaType string, allowed []string) bool {
	mediaType = strings.ToLower(strings.TrimSpace(mediaType))
	for _, pat := range allowed {
		pat = strings.ToLower(strings.TrimSpace(pat))
		if pat == "" {
			continue
		}
		if pat == mediaType {
			return true
		}
		if strings.HasSuffix(pat, "/*") && strings.HasPrefix(mediaType, strings.TrimSuffix(pat, "*")) {
			return true
		}
	}
	return false
}
