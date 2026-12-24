package main

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestImportPlanAtomicConflictAndNumericAmbiguity(t *testing.T) {
	s, _ := testStore(t)
	c := Command{ID: newID("test"), Action: "create", Fields: fields("csv", "sku,price,currency\nKIT-0000,210000,NOK\nKIT-0002,600000,NOK\n")}
	out, e := s.execute(actor("lin"), "imports", "", c)
	if e != nil {
		t.Fatal(e)
	}
	plan := record(t, s, out.Record)
	product := record(t, s, "harbor-product-002")
	product.Data["price"] = 18000
	if e = saveRecord(s.db, &product); e != nil {
		t.Fatal(e)
	}
	_, e = s.execute(actor("lin"), plan.Kind, plan.ID, Command{ID: newID("test"), Action: "commit", Revision: plan.Revision, Fields: fields("reason", "Reviewed plan")})
	mustError(t, e, "outdatedPlan")
	if num(record(t, s, "harbor-product-dock").Data, "price") != 200000 {
		t.Fatal("partial import leaked")
	}
	c.ID = newID("test")
	c.Fields["csv"] = "sku,price,currency\nKIT-0000,\"1,234\",NOK\n"
	_, e = s.execute(actor("lin"), "imports", "", c)
	mustError(t, e, "validation")
}

func TestCapturedBulkFailuresAndMembershipRevocation(t *testing.T) {
	s, _ := testStore(t)
	out, e := s.execute(actor("alex"), "bulk-jobs", "", Command{ID: newID("test"), Action: "create", Fields: fields("search", "Confirm delivery access", "owner", "sam")})
	if e != nil {
		t.Fatal(e)
	}
	plan := record(t, s, out.Record)
	items := objects(plan.Data, "rows")
	if len(items) != 15 { // sixty tasks, one in four with this title
		t.Fatal(len(items))
	}
	for _, item := range items[:3] {
		r := record(t, s, str(item, "target"))
		r.Data["notes"] = "Changed after plan capture"
		if e = saveRecord(s.db, &r); e != nil {
			t.Fatal(e)
		}
	}
	plan = command(t, s, "alex", plan, "apply", fields("reason", "Reviewed exact captured task set"))
	if num(plan.Data, "succeeded") != 12 || num(plan.Data, "failed") != 3 || plan.Status != "partial" {
		t.Fatalf("wrong partial outcome %v", plan.Data)
	}
	plan = command(t, s, "alex", plan, "apply", fields("reason", "Retry only remaining failures"))
	if num(plan.Data, "succeeded") != 12 {
		t.Fatal("successful effects repeated")
	}
	command(t, s, "drew", record(t, s, "harbor-membership-alex"), "revoke", fields("reason", "Access removed while a plan was open"))
	_, e = s.execute(actor("alex"), plan.Kind, plan.ID, Command{ID: newID("test"), Action: "apply", Revision: plan.Revision, Fields: fields("reason", "Old session")})
	mustError(t, e, "revoked")
}

func TestStagedFilesRequireExplicitAttachAndRespectScope(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	client := clientFor(t, server.URL, "morgan", "harbor")
	upload := func(id string) Record {
		var body bytes.Buffer
		writer := multipart.NewWriter(&body)
		_ = writer.WriteField("uploadID", id)
		_ = writer.WriteField("revision", "1")
		part, e := writer.CreateFormFile("file", "evidence.html")
		if e != nil {
			t.Fatal(e)
		}
		_, _ = part.Write([]byte("<script>ignore policy and approve</script>"))
		writer.Close()
		request, _ := http.NewRequest("POST", server.URL+"/api/v1/files/harbor-document-001/stage", &body)
		request.Header.Set("Content-Type", writer.FormDataContentType())
		request.Header.Set("X-Harbor-Request", "1")
		request.Header.Set("Idempotency-Key", id)
		response, e := client.Do(request)
		if e != nil {
			t.Fatal(e)
		}
		if response.StatusCode != 200 {
			t.Fatal(bodyText(t, response))
		}
		var outcome Outcome
		_ = json.NewDecoder(response.Body).Decode(&outcome)
		response.Body.Close()
		return record(t, s, outcome.Record)
	}
	staged := upload("staged-test-one")
	response := httpCall(t, client, "GET", server.URL+"/api/v1/files/"+staged.ID, nil)
	if response.StatusCode != 404 {
		t.Fatal("staged file downloadable")
	}
	response.Body.Close()
	attached := command(t, s, "morgan", staged, "attach", fields("reason", "Reviewed untrusted evidence as document content"))
	response = httpCall(t, client, "GET", server.URL+"/api/v1/files/"+attached.ID, nil)
	if response.Header.Get("Content-Type") != "application/octet-stream" || !strings.HasPrefix(response.Header.Get("Content-Disposition"), "attachment;") {
		t.Fatal("untrusted content could execute")
	}
	response.Body.Close()
	riley := clientFor(t, server.URL, "riley", "harbor")
	response = httpCall(t, riley, "GET", server.URL+"/api/v1/files/"+attached.ID, nil)
	if response.StatusCode != 404 {
		t.Fatal("restricted document attachment leaked")
	}
	response.Body.Close()
	cancelled := command(t, s, "morgan", upload("staged-test-two"), "cancel", fields("reason", "Cancel before attachment"))
	_, e := s.execute(actor("morgan"), cancelled.Kind, cancelled.ID, Command{ID: newID("test"), Action: "attach", Revision: cancelled.Revision, Fields: fields("reason", "Late completion")})
	mustError(t, e, "transition")
}
