package klar

import (
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestHistoryReadAndRoute(t *testing.T) {
	h := newHarness(t)
	if err := h.app.EnableHistory(func(entity string) string {
		if entity == "order" {
			return "order.read"
		}
		return ""
	}); err != nil {
		t.Fatal(err)
	}

	h.signIn("ada@example.com")
	// Create an order with audit changes.
	created := h.call("POST", "/api/orders", `{"number":"O-99","customer":"Fjord","audit":true}`, "Idempotency-Key", "hist-1")
	created.expect(t, 201, "")
	orderID := int64(created.json["id"].(float64))

	// Fetch history for that order.
	res := h.call("GET", fmt.Sprintf("/api/history/order/%d", orderID), "")
	res.expect(t, 200, "")
	items := res.json["items"].([]any)
	if len(items) != 1 {
		t.Fatalf("expected 1 history entry, got %d: %s", len(items), res.body)
	}
	entry := items[0].(map[string]any)
	if entry["action"] != "order.create" || entry["userName"] != "Ada" {
		t.Fatalf("unexpected history entry: %v", entry)
	}
	changes := entry["changes"].([]any)
	if len(changes) != 1 || changes[0].(map[string]any)["field"] != "number" {
		t.Fatalf("unexpected history changes: %v", changes)
	}

	// Unknown entity returns 404.
	h.call("GET", "/api/history/secret/1", "").expect(t, 404, "notFound")

	// Viewer lacks order.read -> 403.
	h.signIn("vera@example.com")
	h.call("GET", fmt.Sprintf("/api/history/order/%d", orderID), "").expect(t, 403, "forbidden")

	// Direct ReadHistory tenant isolation.
	if _, err := h.app.DB().Exec(
		`INSERT INTO klar_audit(at, user_id, user_name, tenant_id, action, entity, entity_id, summary, detail, idempotency_key)
		 VALUES('2026-12-15T10:00:00Z', 1, 'Ada', 10, 'thing.edit', 'thing', 5, 'T10 edit', '{"changes":[{"field":"name","from":"A","to":"B"}]}', '')`,
	); err != nil {
		t.Fatal(err)
	}
	if _, err := h.app.DB().Exec(
		`INSERT INTO klar_audit(at, user_id, user_name, tenant_id, action, entity, entity_id, summary, detail, idempotency_key)
		 VALUES('2026-12-15T10:01:00Z', 2, 'Carl', 20, 'thing.edit', 'thing', 5, 'T20 edit', '{}', '')`,
	); err != nil {
		t.Fatal(err)
	}
	t10, err := ReadHistory(h.app.DB(), 10, "thing", 5, 10)
	if err != nil {
		t.Fatal(err)
	}
	if len(t10) != 1 || t10[0].Summary != "T10 edit" || len(t10[0].Changes) != 1 {
		t.Fatalf("tenant 10 history mismatch: %+v", t10)
	}
}

func TestCommentsLifecycleThreadingAndPermissions(t *testing.T) {
	h := newHarness(t)
	// admin has all perms; clerk has all except order.delete; viewer has none.
	if err := h.app.EnableComments(SignedIn, "order.write", "order.delete"); err != nil {
		t.Fatal(err)
	}

	// Carl (clerk) creates a comment.
	h.signIn("carl@example.com")
	c1 := h.call("POST", "/api/comments/order/1", `{"body":"First note"}`, "Idempotency-Key", "cm-1")
	c1.expect(t, 201, "")
	c1ID := int64(c1.json["id"].(float64))

	// Body over 10,000 chars rejected with 422.
	tooLong := strings.Repeat("a", 10001)
	h.call("POST", "/api/comments/order/1", fmt.Sprintf(`{"body":%q}`, tooLong), "Idempotency-Key", "cm-long").expect(t, 422, "validation")

	// Reply with parentId on same entity succeeds.
	c2 := h.call("POST", "/api/comments/order/1", fmt.Sprintf(`{"body":"Reply to first","parentId":%d}`, c1ID), "Idempotency-Key", "cm-2")
	c2.expect(t, 201, "")

	// Reply referencing parentId on DIFFERENT entity is rejected with 422.
	h.call("POST", "/api/comments/order/2", fmt.Sprintf(`{"body":"Cross entity","parentId":%d}`, c1ID), "Idempotency-Key", "cm-cross").expect(t, 422, "validation")

	// Author (Carl) can edit own comment.
	edited := h.call("PATCH", fmt.Sprintf("/api/comments/%d", c1ID), `{"body":"First note edited"}`, "Idempotency-Key", "cm-edit-1")
	edited.expect(t, 200, "")
	if edited.json["body"] != "First note edited" || edited.json["editedAt"] == nil {
		t.Fatalf("unexpected edited comment: %s", edited.body)
	}

	// Another user (Ada, even admin) cannot PATCH Carl's comment (author only).
	h.signIn("ada@example.com")
	h.call("PATCH", fmt.Sprintf("/api/comments/%d", c1ID), `{"body":"Hijack"}`, "Idempotency-Key", "cm-edit-2").expect(t, 403, "forbidden")

	// Ada (moderator with order.delete) CAN soft-delete Carl's comment.
	del := h.call("DELETE", fmt.Sprintf("/api/comments/%d", c1ID), "", "Idempotency-Key", "cm-del-1")
	del.expect(t, 204, "")

	// Deleted comment cannot be edited (409).
	h.signIn("carl@example.com")
	h.call("PATCH", fmt.Sprintf("/api/comments/%d", c1ID), `{"body":"Revive"}`, "Idempotency-Key", "cm-edit-3").expect(t, 409, "commentDeleted")

	// Listing keeps deleted node redacted and keeps reply intact.
	list := h.call("GET", "/api/comments/order/1", "")
	list.expect(t, 200, "")
	items := list.json["items"].([]any)
	if len(items) != 2 {
		t.Fatalf("expected 2 comments in thread, got %d", len(items))
	}
	first := items[0].(map[string]any)
	if first["deleted"] != true || first["body"] != "" {
		t.Fatalf("deleted comment should be redacted: %v", first)
	}
	second := items[1].(map[string]any)
	if int64(second["parentId"].(float64)) != c1ID {
		t.Fatalf("reply lost parentId: %v", second)
	}

	// Non-author without moderatePerm cannot delete someone else's comment.
	h.signIn("ada@example.com")
	c3 := h.call("POST", "/api/comments/order/1", `{"body":"Ada comment"}`, "Idempotency-Key", "cm-3")
	c3.expect(t, 201, "")
	c3ID := int64(c3.json["id"].(float64))

	h.signIn("carl@example.com")
	h.call("DELETE", fmt.Sprintf("/api/comments/%d", c3ID), "", "Idempotency-Key", "cm-del-forbid").expect(t, 403, "forbidden")
}

func TestAttachmentsCASDedupTraversalAndDownload(t *testing.T) {
	// Path traversal defense on casBlobPath.
	dir := t.TempDir()
	for _, bad := range []string{"", "../etc/passwd", strings.Repeat("A", 64), strings.Repeat("g", 64), "../../" + strings.Repeat("a", 58)} {
		if _, err := casBlobPath(dir, bad); err == nil {
			t.Errorf("casBlobPath(%q): expected error", bad)
		}
	}
	if got := sanitizeAttachmentName(`../../dir\evil` + "\x00" + `.png`); got != "evil.png" {
		t.Fatalf("sanitizeAttachmentName = %q, want evil.png", got)
	}

	h := newHarness(t)
	attDir := filepath.Join(t.TempDir(), "cas")
	if err := h.app.EnableAttachments(AttachmentConfig{
		Dir:             attDir,
		MaxBytes:        1 << 20,
		AllowedTypes:    []string{"image/png", "text/plain"},
		ReadPermission:  "order.read",
		WritePermission: "order.write",
	}); err != nil {
		t.Fatal(err)
	}

	h.signIn("ada@example.com")
	pngBytes := "\x89PNG\r\n\x1a\nFAKEPNGDATA12345"

	// Upload PNG with path-traversal filename; filename gets sanitized.
	body1, ctype1 := multipartBody(t, part{name: "file", filename: "../../receipt.png", ctype: "image/png", body: pngBytes})
	up1 := h.call("POST", "/api/attachments/order/1", body1, "Content-Type", ctype1, "Idempotency-Key", "att-1")
	up1.expect(t, 201, "")
	if up1.json["filename"] != "receipt.png" || up1.json["contentType"] != "image/png" {
		t.Fatalf("unexpected upload response: %s", up1.body)
	}
	att1ID := int64(up1.json["id"].(float64))
	sha1 := up1.json["sha256"].(string)

	// Upload identical content again on another entity -> deduplicated on disk.
	body2, ctype2 := multipartBody(t, part{name: "file", filename: "copy.png", ctype: "image/png", body: pngBytes})
	up2 := h.call("POST", "/api/attachments/order/2", body2, "Content-Type", ctype2, "Idempotency-Key", "att-2")
	up2.expect(t, 201, "")
	if up2.json["sha256"].(string) != sha1 {
		t.Fatalf("expected identical sha256 for deduplicated content")
	}

	// Verify file exists at <attDir>/<sha[:2]>/<sha>.
	blobPath := filepath.Join(attDir, sha1[:2], sha1)
	diskBytes, err := os.ReadFile(blobPath)
	if err != nil || string(diskBytes) != pngBytes {
		t.Fatalf("CAS blob mismatch: err=%v, got=%q", err, string(diskBytes))
	}

	// Disallowed content type (PDF) rejected with 422.
	pdfBytes := "%PDF-1.7\n1 0 obj\n<<>>\nendobj\n"
	bodyPDF, ctypePDF := multipartBody(t, part{name: "file", filename: "doc.pdf", ctype: "application/pdf", body: pdfBytes})
	h.call("POST", "/api/attachments/order/1", bodyPDF, "Content-Type", ctypePDF, "Idempotency-Key", "att-pdf").expect(t, 422, "validation")

	// List attachments on order 1.
	list := h.call("GET", "/api/attachments/order/1", "")
	list.expect(t, 200, "")
	if len(list.json["items"].([]any)) != 1 {
		t.Fatalf("expected 1 attachment, got %s", list.body)
	}

	// Download attachment returns klar.File.
	dl := h.call("GET", fmt.Sprintf("/api/attachments/%d/download", att1ID), "")
	if dl.status != http.StatusOK || dl.body != pngBytes || dl.header.Get("Content-Type") != "image/png" {
		t.Fatalf("download mismatch: status=%d ct=%q len=%d", dl.status, dl.header.Get("Content-Type"), len(dl.body))
	}

	// Delete attachment removes DB record, leaves CAS intact for deduplicated copy.
	h.call("DELETE", fmt.Sprintf("/api/attachments/%d", att1ID), "", "Idempotency-Key", "att-del-1").expect(t, 204, "")
	h.call("GET", fmt.Sprintf("/api/attachments/%d/download", att1ID), "").expect(t, 404, "notFound")
	att2ID := int64(up2.json["id"].(float64))
	dl2 := h.call("GET", fmt.Sprintf("/api/attachments/%d/download", att2ID), "")
	if dl2.status != http.StatusOK || dl2.body != pngBytes {
		t.Fatalf("deduplicated copy should still download: status=%d", dl2.status)
	}
	if _, err := os.Stat(blobPath); err != nil {
		t.Fatalf("deduplicated CAS blob should still exist while referenced: %v", err)
	}

	// Deleting the last reference removes the unreferenced CAS blob from disk.
	h.call("DELETE", fmt.Sprintf("/api/attachments/%d", att2ID), "", "Idempotency-Key", "att-del-2").expect(t, 204, "")
	if _, err := os.Stat(blobPath); !os.IsNotExist(err) {
		t.Fatalf("expected unreferenced CAS blob to be deleted, stat err=%v", err)
	}

	// Invalid entity names are rejected with 404 on both GET and POST.
	h.call("GET", "/api/attachments/bad;entity/1", "").expect(t, 404, "notFound")
	h.call("GET", "/api/attachments/123bad/1", "").expect(t, 404, "notFound")
	bodyBad, ctypeBad := multipartBody(t, part{name: "file", filename: "ok.txt", ctype: "text/plain", body: "hello"})
	h.call("POST", "/api/attachments/bad;entity/1", bodyBad, "Content-Type", ctypeBad, "Idempotency-Key", "att-bad-ent").expect(t, 404, "notFound")

	// Failed DB insert does not leave an orphaned CAS blob on disk.
	if _, err := h.app.DB().Exec(`
		CREATE TRIGGER fail_att_insert BEFORE INSERT ON klar_attachments
		WHEN NEW.filename = 'abort.txt'
		BEGIN SELECT RAISE(ABORT, 'simulated db failure'); END;
	`); err != nil {
		t.Fatal(err)
	}
	orphanContent := "orphan-check-unique-payload-987654321"
	bodyOrphan, ctypeOrphan := multipartBody(t, part{name: "file", filename: "abort.txt", ctype: "text/plain", body: orphanContent})
	failRes := h.call("POST", "/api/attachments/order/1", bodyOrphan, "Content-Type", ctypeOrphan, "Idempotency-Key", "att-orphan")
	if failRes.status != http.StatusInternalServerError {
		t.Fatalf("expected 500 on aborted insert, got %d: %s", failRes.status, failRes.body)
	}
	entries, err := os.ReadDir(attDir)
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 0 {
		t.Fatalf("expected no orphaned CAS files/dirs after failed insert, found %d entries", len(entries))
	}
}

func TestTagsCRUDEntityAssignmentAndTenantIsolation(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	if err := app.EnableTags("thing.read", "thing.write"); err != nil {
		t.Fatal(err)
	}
	if err := app.EnableComments("thing.read", "thing.write", "thing.write"); err != nil {
		t.Fatal(err)
	}
	if err := app.EnableAttachments(AttachmentConfig{
		Dir:             filepath.Join(t.TempDir(), "tcas"),
		MaxBytes:        1 << 20,
		ReadPermission:  "thing.read",
		WritePermission: "thing.write",
	}); err != nil {
		t.Fatal(err)
	}

	// Sign in as owner of tenant 1 (kari@example.com).
	h.signIn("kari@example.com")

	t1 := h.call("POST", "/api/tags", `{"name":"Urgent","color":"#ef4444"}`, "Idempotency-Key", "tag-1")
	t1.expect(t, 201, "")
	tag1ID := int64(t1.json["id"].(float64))

	t2 := h.call("POST", "/api/tags", `{"name":"VIP","color":"#3b82f6"}`, "Idempotency-Key", "tag-2")
	t2.expect(t, 201, "")
	tag2ID := int64(t2.json["id"].(float64))

	// Duplicate tag name in same tenant -> 409.
	h.call("POST", "/api/tags", `{"name":"Urgent","color":"#000"}`, "Idempotency-Key", "tag-dup").expect(t, 409, "duplicateTag")

	// Attach tags to thing 1 atomically.
	set1 := h.call("PUT", "/api/tags/thing/1", fmt.Sprintf(`{"tagIds":[%d,%d,%d]}`, tag1ID, tag2ID, tag1ID), "Idempotency-Key", "tag-set-1")
	set1.expect(t, 200, "")
	if len(set1.json["items"].([]any)) != 2 {
		t.Fatalf("expected 2 deduplicated tags, got %s", set1.body)
	}

	// Replace tags with just tag2.
	set2 := h.call("PUT", "/api/tags/thing/1", fmt.Sprintf(`{"tagIds":[%d]}`, tag2ID), "Idempotency-Key", "tag-set-2")
	set2.expect(t, 200, "")
	items := set2.json["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["name"] != "VIP" {
		t.Fatalf("expected only VIP tag after replace: %s", set2.body)
	}

	// Create comment and attachment in tenant 1.
	cm1 := h.call("POST", "/api/comments/thing/1", `{"body":"Tenant 1 secret"}`, "Idempotency-Key", "t1-cm")
	cm1.expect(t, 201, "")
	cm1ID := int64(cm1.json["id"].(float64))

	bodyA, ctypeA := multipartBody(t, part{name: "file", filename: "secret.txt", ctype: "text/plain", body: "tenant 1 bytes"})
	att1 := h.call("POST", "/api/attachments/thing/1", bodyA, "Content-Type", ctypeA, "Idempotency-Key", "t1-att")
	att1.expect(t, 201, "")
	att1ID := int64(att1.json["id"].(float64))

	// Switch to tenant 2 owner (vera@example.com): complete tenant isolation!
	h.signIn("vera@example.com")

	// Tenant 2 sees 0 tags from tenant 1 and can reuse the name "Urgent".
	list2 := h.call("GET", "/api/tags", "")
	list2.expect(t, 200, "")
	if len(list2.json["items"].([]any)) != 0 {
		t.Fatalf("tenant 2 saw tenant 1 tags: %s", list2.body)
	}
	h.call("POST", "/api/tags", `{"name":"Urgent","color":"#000"}`, "Idempotency-Key", "t2-tag").expect(t, 201, "")

	// Tenant 2 cannot attach tenant 1's tag ID.
	h.call("PUT", "/api/tags/thing/1", fmt.Sprintf(`{"tagIds":[%d]}`, tag1ID), "Idempotency-Key", "t2-steal-tag").expect(t, 422, "validation")

	// Tenant 2 cannot see or delete tenant 1's comment or attachment.
	cmList2 := h.call("GET", "/api/comments/thing/1", "")
	cmList2.expect(t, 200, "")
	if len(cmList2.json["items"].([]any)) != 0 {
		t.Fatalf("tenant 2 saw tenant 1 comments: %s", cmList2.body)
	}
	h.call("DELETE", fmt.Sprintf("/api/comments/%d", cm1ID), "", "Idempotency-Key", "t2-del-cm").expect(t, 404, "notFound")
	h.call("GET", fmt.Sprintf("/api/attachments/%d/download", att1ID), "").expect(t, 404, "notFound")
	h.call("DELETE", fmt.Sprintf("/api/attachments/%d", att1ID), "", "Idempotency-Key", "t2-del-att").expect(t, 404, "notFound")

	// Switch back to tenant 1: delete tag2 and verify entity_tags cleaned up.
	h.signIn("kari@example.com")
	h.call("DELETE", fmt.Sprintf("/api/tags/%d", tag2ID), "", "Idempotency-Key", "t1-del-tag").expect(t, 204, "")
	afterDel := h.call("GET", "/api/tags/thing/1", "")
	afterDel.expect(t, 200, "")
	if len(afterDel.json["items"].([]any)) != 0 {
		t.Fatalf("expected 0 tags on thing/1 after deleting tag: %s", afterDel.body)
	}
}
