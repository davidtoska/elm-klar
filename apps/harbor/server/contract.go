package main

// The machine-readable contract is generated from the same action catalogue used
// by the client. It describes this implementation, not the unimplemented SPEC gates.
func contract() Object {
	actions := Object{}
	creates := Object{}
	for _, kind := range resourceKinds {
		actions[kind] = actionCatalog(kind)
		if create, ok := createAction(kind); ok {
			creates[kind] = create
		}
	}
	return Object{
		"version":        "harbor-http-0.1.0",
		"namespace":      "/api/v1",
		"scopePrefix":    "/api/v1/scope/{organization}/{actor}",
		"authentication": Object{"cookie": "harbor_session", "httpOnly": true, "sameSite": "Strict", "lifetimeSeconds": 43200, "demoOnly": true, "mutationHeader": Object{"X-Harbor-Request": "1"}},
		"commandSchema":  Object{"$schema": "https://json-schema.org/draft/2020-12/schema", "type": "object", "additionalProperties": false, "required": []string{"id", "action", "revision", "fields"}, "properties": Object{"id": Object{"type": "string", "minLength": 8, "maxLength": 160}, "action": Object{"type": "string"}, "revision": Object{"type": "integer", "minimum": 0}, "fields": Object{"type": "object", "additionalProperties": Object{"type": "string"}}}},
		"query":          Object{"q": "text in title, number, ID or search text", "sort": "a key of the list", "dir": []string{"asc", "desc"}, "page": "one-based positive integer", "pageSize": "1..200; default 25", "offset": "scrolling lists: 0-based block start", "limit": "scrolling lists: 1..200; default 100", "from": "YYYY-MM-DD", "to": "YYYY-MM-DD", "filters": "status, owner, customer, supplier, warehouse, product, category, parent, currency, flag, late, overdue, expiring; several values comma-separated", "tieBreaker": "id"},
		"routes": []Object{
			{"path": "/session", "methods": []string{"GET", "POST", "DELETE"}, "post": Object{"email": "address", "password": "password", "org": "organization ID"}},
			{"path": "/{kind}", "methods": []string{"GET", "POST"}, "get": "{items,total,page,pageSize,snapshot,create}", "post": "create command; returns Outcome"},
			{"path": "/{kind}/{id}", "methods": []string{"GET"}, "get": "{record,actions,related,history,facts,sections,snapshot}"},
			{"path": "/{kind}/{id}/commands", "methods": []string{"POST"}, "post": "Command; returns Outcome"},
			{"path": "/commands/{id}", "methods": []string{"GET"}, "get": "Outcome for this actor and organization, or 404 not_committed"},
			{"path": "/drafts", "methods": []string{"GET", "POST"}, "post": "{record,action,revision,fields}; actor-private, domain values only"},
			{"path": "/workspace", "methods": []string{"GET"}, "get": "{actor,counts,snapshot,fixture,clock,pollSeconds}"},
			{"path": "/files/{record}/stage", "methods": []string{"POST"}, "post": "multipart file,uploadID,revision; 25 MiB; returns staged attachment Outcome"},
			{"path": "/files/{attachment}", "methods": []string{"GET"}, "get": "authorized attached bytes with attachment disposition"},
			{"path": "/categories", "methods": []string{"GET"}, "get": "{items:[{id,parent,nameEn,nameNb,path,count}],total}; the products list takes branch=<category id>"},
			{"path": "/schedule", "methods": []string{"GET"}, "get": "from,to (at most 42 days),resources: {items,resources:[{id,name,kind,hours,booked,available}],holidays}; delivery.read, not customers"},
			{"path": "/schedule/backlog", "methods": []string{"GET"}, "get": "{items,total}: the work items that wait for a booking"},
			{"path": "/policies/rules", "methods": []string{"GET"}, "get": "{items:[{id,title,revision,enabled,target,role,quorum,rule}],roles,segments,suppliers}; audit.read"},
			{"path": "/policies/count", "methods": []string{"GET"}, "get": "target,rule: {matched,total} over the documents of twelve months; admin.policies"},
			{"path": "/settings/matching", "methods": []string{"GET", "PUT"}, "get": "{pricePercentBp,amountMinor,freightMinor,revision}", "put": "the same; admin.policies"},
			{"path": "/stock-levels", "methods": []string{"GET"}, "get": "{items,total,page,pageSize}; stock.read"},
			{"path": "/batches", "methods": []string{"GET"}, "get": "{items,total,page,pageSize}; stock.read"},
			{"path": "/movements", "methods": []string{"GET"}, "get": "scrolling: {items,total,offset,limit,sum}; stock.read"},
			{"path": "/audit", "methods": []string{"GET"}, "get": "{items,total,page,pageSize}; audit.read"},
			{"path": "/{kind}/{id}/revisions", "methods": []string{"GET"}, "get": "{items:[{revision,actor,action,at,status}],current}; /revisions/{n}: {revision,record} projected for the actor"},
			{"path": "/lookup/{kind}", "methods": []string{"GET"}, "get": "{items:[{id,label,description}]}; q or ids; 25 options"},
			{"path": "/{list}/export.csv", "methods": []string{"GET"}, "get": "every row the list matches, streamed, audited as export.csv; orders, customers, invoices, requests, quotations, purchases, stock-levels, movements, audit"},
			{"path": "/exports", "methods": []string{"GET"}, "get": "captured authorized query CSV, audited; kind query parameter required"},
			{"path": "/audit-events", "methods": []string{"GET"}, "get": "latest 100 internal audit events, optional record query"},
		},
		"outcome":      Object{"record": "result record ID", "kind": "result resource kind", "revision": "committed revision", "message": "acknowledgement", "command": "logical command ID"},
		"error":        Object{"code": "stable machine code", "message": "human explanation", "fields": "field key to problem text", "current": "optional authorized current record on conflict"},
		"transactions": []string{"One business command, all cross-record effects, version snapshots, audit and idempotency outcome commit atomically.", "Receipts split usable and held goods in one transaction.", "Import commit is all-or-nothing. Bulk plans retain per-target validation outcomes and commit the attempt atomically.", "A file is staged before a separate explicit attachment command."},
		"actions":      actions, "creates": creates,
	}
}
