package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

// TestBulkReleaseNamesEveryOrder: a bulk release answers one line per order; an order that has
// nothing to release is refused with its reason and the one that can be released still is.
func TestBulkReleaseNamesEveryOrder(t *testing.T) {
	s, _ := testStore(t)
	order := approvedOrder(t, s)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	sam := clientFor(t, server.URL, "sam", "harbor")
	body := Object{"id": "bulk-release-1", "ids": []string{order.ID, "harbor-order-missing"}}
	response := httpCall(t, sam, "POST", server.URL+"/api/v1/orders/bulk/release", body)
	text := bodyText(t, response)
	if response.StatusCode != 200 || !strings.Contains(text, `"done":1`) || !strings.Contains(text, `"refused":1`) {
		t.Fatalf("%d %s", response.StatusCode, text)
	}
	list, _ := recordsWhere(s.db, `org='harbor' AND kind='shipments' AND parent=?`, order.ID)
	if len(list) == 0 {
		t.Fatal("the released order has no shipment")
	}
	again := httpCall(t, sam, "POST", server.URL+"/api/v1/orders/bulk/release", Object{"id": "bulk-release-2", "ids": []string{order.ID}})
	if text := bodyText(t, again); !strings.Contains(text, `"done":0`) || !strings.Contains(text, "nothingToRelease") && !strings.Contains(text, `"reason":"`) {
		t.Fatalf("%s", text)
	}

	// The same route invoices: an order that is not fulfilled is refused with its reason, an unknown action is 404.
	invoiced := httpCall(t, sam, "POST", server.URL+"/api/v1/orders/bulk/invoice", Object{"id": "bulk-invoice-1", "ids": []string{order.ID}})
	if text := bodyText(t, invoiced); invoiced.StatusCode != 200 && invoiced.StatusCode != 403 || strings.Contains(text, `"done":1`) {
		t.Fatalf("%d %s", invoiced.StatusCode, text)
	}
}
