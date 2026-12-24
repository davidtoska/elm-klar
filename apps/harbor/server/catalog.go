package main

import (
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// Field is one input of a business action. Type says which control the client draws; the
// wire value stays a string (money in integer minor units, a date as YYYY-MM-DD, an instant
// as RFC 3339 with its offset, a percentage in basis points), so a command's body does not
// depend on the control.
type Field struct {
	Key        string   `json:"key"`
	Label      string   `json:"label"`
	Hint       string   `json:"hint"`
	Value      string   `json:"value"`
	Required   bool     `json:"required"`
	Multiline  bool     `json:"multiline"`
	Options    []Option `json:"options"`
	Type       string   `json:"type"`
	Currency   string   `json:"currency,omitempty"`
	LookupKind string   `json:"lookupKind,omitempty"`
	Min        *int64   `json:"min,omitempty"`
	Max        *int64   `json:"max,omitempty"`
}

// fieldTypes are the controls a field may declare (plan section 6).
var fieldTypes = []string{"text", "multiline", "markdown", "integer", "quantity", "money", "percentBp", "date", "dateTime", "choice", "lookup", "json"}

func (f Field) is(t string) Field {
	f.Type = t
	if t == "multiline" || t == "markdown" {
		f.Multiline = true
	}
	return f
}

// money declares an amount in minor units; an empty currency is the record's own (fillFields).
func (f Field) money(currency string) Field {
	f.Type = "money"
	f.Currency = currency
	return f
}
func (f Field) lookup(kind string) Field {
	f.Type = "lookup"
	f.LookupKind = kind
	return f
}

// Text is a catalogue text in both languages; an empty Norwegian text falls back to English
// (the old entries until H33).
type Text struct{ En, Nb string }

func text(en, nb string) Text { return Text{en, nb} }

type Option struct {
	Value string `json:"value"`
	Label string `json:"label"`
}
type Action struct {
	ID          string   `json:"id"`
	Label       string   `json:"label"`
	Description string   `json:"description"`
	Fields      []Field  `json:"fields"`
	Roles       []string `json:"-"`
	States      []string `json:"-"`
	// Norwegian label and description; empty on the entries made before H11.
	LabelNb       string `json:"-"`
	DescriptionNb string `json:"-"`
}

// entry is the catalogue constructor from H11 on: label and description in both languages.
func entry(id string, label, description Text, roles, states string, fields ...Field) Action {
	a := action(id, label.En, description.En, roles, states, fields...)
	a.LabelNb, a.DescriptionNb = label.Nb, description.Nb
	return a
}

// inLanguage returns the action with its texts in the language asked for ("nb" or "en").
func (a Action) inLanguage(language string) Action {
	if language == "nb" && a.LabelNb != "" {
		a.Label = a.LabelNb
		if a.DescriptionNb != "" {
			a.Description = a.DescriptionNb
		}
	}
	return a
}

func field(key, label, hint string) Field {
	return Field{Key: key, Label: label, Hint: hint, Required: true, Options: []Option{}}
}
func optional(key, label, hint string) Field {
	f := field(key, label, hint)
	f.Required = false
	return f
}
func multiline(key, label, hint string) Field {
	f := field(key, label, hint)
	f.Multiline = true
	return f
}
func action(id, label, description, roles, states string, fields ...Field) Action {
	return Action{ID: id, Label: label, Description: description, Roles: strings.Fields(roles), States: strings.Split(states, "|"), Fields: append([]Field{}, fields...)}
}

// reasonCodeField is the lost reason of a rejected or declined quotation (H14), one of lostReasonCodes.
var reasonCodeField = field("reasonCode", "Reason code", "Price, delivery date, chose competitor, no decision or other.").is("choice")

var lostReasonCodes = []string{"price", "delivery date", "chose competitor", "no decision", "other"}

var reasonField = multiline("reason", "Reason and evidence", "Explain the decision. This becomes part of the audit history.").is("multiline")
var quantityField = field("quantity", "Quantity", "Whole units; no fractional kits.").is("quantity")
var dateField = field("due", "Delivery date", "A calendar date; it does not shift with your time zone.").is("date")

func actionCatalog(kind string) []Action {
	switch kind {
	case "attachments":
		return []Action{
			action("attach", "Attach reviewed upload", "Associate this staged file with the exact record revision reviewed. A cancelled upload cannot attach later.", "sales commercial procurement warehouse planner quality finance manager customer supplier", "staged", reasonField),
			action("cancel", "Discard staged upload", "Remove the staged file bytes. The cancellation remains in history.", "sales commercial procurement warehouse planner quality finance manager customer supplier", "staged", reasonField),
		}
	case "memberships":
		return membershipActions()
	case "bulk-jobs":
		return []Action{action("apply", "Apply captured reassignment", "Process exactly the reviewed task identities. Changed or inaccessible tasks fail individually; successful effects are not repeated.", "planner manager", "prepared|partial", reasonField), action("cancel", "Cancel remaining work", "Already completed assignments remain in history.", "planner manager", "prepared|partial", reasonField)}
	case "customers":
		return customerActions()
	case "products":
		return productActions()
	case "policies":
		return policyActions()
	case "requests":
		return []Action{
			action("edit", "Edit request", "Preserve the original in version history; explicitly save your interpretation.", "sales customer", "received|qualified|clarification needed", field("title", "Title", "").is("text"), field("quantity", "Quantity", "").is("quantity"), dateField, multiline("notes", "Requirements", "Keep uncertainties explicit.").is("multiline")),
			action("qualify", "Qualify request", "Confirm that the customer, product, quantity and date are understood.", "sales", "received|clarification needed", reasonField),
			action("quote", "Prepare quotation", "Create a draft with a stable line for each delivery site. Original request and price snapshot are retained.", "sales", "received|qualified", field("discount", "Line discount (%)", "Applied before rounding each line.").is("percentBp")),
		}
	case "quotations":
		return []Action{
			action("edit-line", "Edit quotation line", "Changing a reviewed draft invalidates its previous review. Sent and accepted offers are immutable.", "sales", "draft|rejected|in review|approved", field("line", "Line", "Choose the site line.").is("choice"), quantityField, field("price", "Unit price", "").money(""), field("discount", "Discount (%)", "0 to 100.").is("percentBp")),
			entry("set-lines", text("Save lines", "Lagre linjer"), text("Replace the lines. Every line is checked at once; a change after review returns the quotation to draft.", "Erstatt linjene. Alle linjer kontrolleres samtidig; en endring etter kontroll setter tilbudet tilbake til utkast."), "sales", "draft|rejected|in review|approved", field("lines", "Lines (JSON)", "[{id,product,site,quantity,price,discount,due}]").is("json")),
			entry("edit-header", text("Edit header", "Rediger hode"), text("Valid until, payment terms and a note. A change after review returns the quotation to draft.", "Gyldig til, betalingsbetingelser og en merknad. En endring etter kontroll setter tilbudet tilbake til utkast."), "sales", "draft|rejected|in review|approved", field("validUntil", "Valid until", "").is("date"), field("paymentTerms", "Payment terms (days)", "").is("integer"), optional("note", "Note", "").is("multiline")),
			entry("new-revision", text("New revision", "Ny revisjon"), text("Copy this offer into a new draft; this revision stays as it was sent.", "Kopier tilbudet til et nytt utkast; denne revisjonen forblir slik den ble sendt."), "sales", "sent|rejected"),
			action("submit", "Request independent review", "Validate every line and site contact, then submit the exact current content.", "sales", "draft|rejected"),
			entry("ask-change", text("Ask for a change", "Be om endring"), text("Send the offer back to the preparer with your message. It returns to draft and nothing is accepted.", "Send tilbudet tilbake til den som lagde det, med meldingen din. Det settes tilbake til utkast og ingenting er akseptert."), "customer", "sent", multiline("message", "What should change", "Say what you need different; the preparer reads this next to the draft.").is("multiline")),
			entry("approve", text("Approve quotation", "Godkjenn tilbud"), text("Approve only this revision. The preparer cannot approve their own quotation.", "Godkjenn bare denne revisjonen. Den som laget tilbudet, kan ikke godkjenne det selv."), "commercial manager", "in review", reasonField),
			entry("reject", text("Return for correction", "Returner for retting"), text("Retain this decision and request changes from the preparer.", "Behold denne avgjørelsen og be den som laget tilbudet, om endringer."), "commercial manager", "in review", reasonCodeField, reasonField),
			entry("decline", text("Record decline", "Registrer avslag"), text("The customer declined this offer. Keep the reason code for the lost-quotation view.", "Kunden takket nei til tilbudet. Behold årsakskoden for visningen av tapte tilbud."), "sales customer", "sent", reasonCodeField, optional("reason", "Reason and evidence", "Required with the code Other.").is("multiline")),
			action("send", "Share offer with customer", "Expose the approved revision in the customer portal. No real email is sent.", "sales commercial", "approved"),
			action("accept", "Accept this offer", "Create one confirmed order and reserve available eligible stock atomically. Shortages remain explicit.", "customer system", "sent", reasonField),
		}
	case "orders":
		return append(orderActions(),
			action("rfq", "Request supplier offers", "Invite the selected synthetic suppliers to quote the shortage. Each supplier sees only its own request.", "procurement", "confirmed|fulfilling", quantityField, field("suppliers", "Invited supplier IDs", "Comma-separated IDs from the supplier catalogue.").is("text"), dateField),
			action("choose-offer", "Choose supplier offer", "Validate product, quantity, minimum order, charges and delivery date before creating a purchase draft.", "procurement", "confirmed|fulfilling", field("offer", "Supplier offer", "Choose an offer from this order's comparison.").is("choice"), quantityField, reasonField),
			action("change", "Propose a delivery change", "Prepare a site-specific change for independent commercial and planning review, then customer acceptance.", "sales planner", "confirmed|fulfilling", field("line", "Delivery line", "Choose the location whose promise changes.").is("choice"), quantityField, dateField, reasonField),
			entry("release", text("Release to warehouse", "Frigi til lager"), text("Create a delivery for every fully reserved line that has none. Lines for one site and day share a delivery number.", "Opprett en leveranse for hver fullt reservert linje som ikke har en. Linjer til samme sted og dag får samme leveringsnummer."), "warehouse planner manager", "confirmed|fulfilling"),
			action("reserve", "Allocate available stock", "Allocate only the eligible outstanding quantity. Held and already reserved stock are excluded.", "sales warehouse planner", "confirmed|fulfilling"),
			action("purchase", "Purchase shortage", "Create a purchase draft for the remaining shortage, linked to this order.", "procurement", "confirmed|fulfilling", field("supplier", "Supplier", "Select a supplier.").lookup("suppliers"), quantityField, field("cost", "Unit cost", "Original currency is retained.").money(""), dateField),
			action("shipment", "Prepare shipment", "Prepare a site-specific quantity and accepted delivery date. Other planned shipments count against the same line and date allocation.", "warehouse planner", "confirmed|fulfilling", field("line", "Delivery line", "Choose the location to supply.").is("choice"), quantityField, optional("due", "Shipment delivery date", "Leave blank for the original promise. A later date requires accepted site-specific terms.").is("date")),
			action("project", "Plan installation", "Create an installation project and dependency-aware tasks for this order.", "planner", "confirmed|fulfilling|fulfilled"),
			action("invoice", "Issue customer invoice", "Invoice the accepted net goods total once, after all goods have delivery evidence.", "finance", "fulfilled"),
			action("cancel-remainder", "Cancel unfulfilled remainder", "Release remaining reservations. Delivered goods and historical movements remain intact.", "sales commercial", "confirmed|fulfilling", reasonField),
		)
	case "purchases":
		return []Action{
			action("cancel-remainder", "Cancel remaining purchase", "Keep receipts and the original placement. Queue an explicit simulated cancellation for the unreceived quantity.", "procurement manager", "placed|acknowledged|delayed|partially received", reasonField),
			entry("set-lines", text("Save lines", "Lagre linjer"), text("Replace the lines of the draft. Every line is checked at once.", "Erstatt linjene i utkastet. Alle linjer kontrolleres samtidig."), "procurement", "draft", field("lines", "Lines (JSON)", "[{id,product,quantity,cost,due}]").is("json")),
			action("submit", "Request purchase approval", "The steps of the purchase policies decide, in order; the requester cannot decide any of them.", "procurement", "draft"),
			entry("approve", text("Approve purchase", "Godkjenn innkjøp"), text("The requester cannot approve their own purchase. Only a seat of the current step can decide it.", "Den som ba om innkjøpet, kan ikke godkjenne det selv. Bare en plass i det gjeldende trinnet kan avgjøre det."), "manager finance", "awaiting approval", reasonField),
			entry("reject", text("Return for correction", "Returner for retting"), text("The purchase goes back to a draft and the requester is told why. Only a seat of the current step can decide it.", "Innkjøpet blir et utkast igjen, og den som ba om det, får vite hvorfor. Bare en plass i det gjeldende trinnet kan avgjøre det."), "manager finance", "awaiting approval", reasonField),
			action("place", "Place purchase", "Atomically store the placement and one durable simulated outbound message.", "procurement", "approved"),
			action("acknowledge", "Acknowledge purchase", "Confirm the supplier commitment using this exact purchase revision.", "supplier system", "placed", dateField),
			action("delay", "Report supplier delay", "Preserve the original promise and flag the affected order.", "supplier procurement system", "placed|acknowledged|partially received|delayed", dateField, reasonField),
			entry("receive-lines", text("Receive by line", "Motta per linje"), text("Post one receipt for several lines: a usable batch per line and a quarantined one for damaged units. Damaged units need evidence; a receipt far above the order needs a manager's reason.", "Bokfør ett mottak for flere linjer: ett brukbart parti per linje og ett karantenert for skadde enheter. Skader krever dokumentasjon; mottak langt over bestillingen krever en leders begrunnelse."), "warehouse manager", "placed|acknowledged|partially received|delayed", field("lines", "Lines (JSON)", "[{line,received,damaged,bin}]").is("json"), optional("evidence", "Evidence (JSON)", "Ids of files staged on this purchase.").is("json"), optional("bin", "Bin", "Bin for the whole receipt.").is("text"), optional("warehouse", "Warehouse", "Where the goods physically arrived; the purchase's own warehouse when it has one.").lookup("warehouses"), optional("reason", "Note and reason", "Required above the tolerance.").is("multiline")),
			entry("receive", text("Receive goods", "Motta varer"), text("Post a receipt and separate usable and quarantined batches in one transaction.", "Bokfør mottaket og skill brukbare og karantenerte partier i én transaksjon."), "warehouse", "placed|acknowledged|partially received|delayed", quantityField, optional("damaged", "Damaged quantity", "Included in received quantity. Requires evidence when nonzero.").is("quantity"), field("warehouse", "Warehouse", "Where the goods physically arrived.").lookup("warehouses"), reasonField),
		}
	case "rfqs":
		return []Action{action("offer", "Submit supplier offer", "Retain original price, currency, shipping charge, minimum quantity and delivery promise.", "supplier procurement", "open", field("price", "Unit price", "").money(""), field("currency", "Currency", "NOK or EUR").is("choice"), optional("shipping", "Shipping charge", "A missing optional charge is explicitly zero.").money(""), field("minimum", "Minimum order quantity", "Whole units.").is("quantity"), quantityField, dateField, reasonField)}
	case "order-changes":
		return []Action{
			action("commercial-review", "Approve commercial consequence", "Review this exact change independently of its proposer.", "commercial manager", "commercial review", reasonField),
			action("planning-review", "Approve delivery plan", "Confirm the operational consequence before asking the customer.", "planner manager", "planning review", reasonField),
			action("accept", "Accept revised delivery", "Apply this exact approved change to the original order revision. The original promise remains in history.", "customer", "awaiting customer", reasonField),
			action("reject", "Reject proposed change", "Keep the original commitment and this decision.", "commercial planner manager customer", "commercial review|planning review|awaiting customer", reasonField),
		}
	case "stock":
		return []Action{
			action("split-hold", "Quarantine part of batch", "Split the inspected quantity into a held batch with balancing ledger movements. Affected reservations follow the held units.", "quality", "available", quantityField, reasonField),
			action("hold", "Quarantine batch", "Exclude all remaining units from allocation and dispatch. Existing affected reservations stay visible.", "quality", "available", reasonField),
			action("release", "Release batch", "Release held units only after an explicit quality decision.", "quality", "quarantined", reasonField),
			action("transfer", "Dispatch warehouse transfer", "Post a negative source movement now; destination stock becomes available only on receipt.", "warehouse", "available", quantityField, field("warehouse", "Destination warehouse", "Must differ from the source warehouse.").lookup("warehouses"), reasonField),
			action("adjust", "Record stock count", "Post a new movement for the signed difference; never rewrite previous movements.", "warehouse quality", "available|quarantined", field("difference", "Count difference", "Signed whole units, e.g. -2 or 3.").is("integer"), reasonField),
		}
	case "transfers":
		return []Action{action("receive", "Receive transfer", "Make the transferred quantity available at the destination exactly once.", "warehouse", "in transit", reasonField)}
	case "shipments":
		return []Action{
			entry("start-pick", text("Start picking", "Start plukking"), text("Move the delivery to picking and list the reserved batches, oldest first.", "Sett leveransen i plukking og list de reserverte partiene, eldste først."), "warehouse", "planned"),
			action("pack", "Confirm picked quantity", "Pick the prepared quantity; blocked or insufficient reservations reject the entire action. Picks below the quantity need a short-pick choice.", "warehouse", "planned|picking", reasonField, optional("picks", "Picks (JSON)", "[{batch,quantity}]").is("json"), optional("short", "Short pick", "backorder: plan the rest as a new delivery.").is("text")),
			action("dispatch", "Dispatch goods", "Consume eligible reservations and append stock movements atomically.", "warehouse", "packed", reasonField),
			action("deliver", "Record delivery evidence", "Confirm delivery at this site. Late older events cannot regress this state.", "warehouse planner customer system", "dispatched|delivery failed", reasonField),
			action("fail-delivery", "Report failed delivery", "Preserve dispatched goods and leave the site quantity outstanding.", "warehouse planner customer", "dispatched", reasonField),
			action("retry-delivery", "Reschedule delivery", "Retain failure evidence and record the new date.", "planner", "delivery failed", dateField, reasonField),
			action("return", "Request return", "Request no more than the delivered quantity not already returned.", "customer quality", "delivered", quantityField, reasonField),
		}
	case "returns":
		return []Action{
			action("authorize", "Authorize return", "Confirm evidence before asking for goods back.", "quality", "requested", reasonField),
			action("receive", "Receive returned goods", "Store returned goods in quarantine pending inspection.", "warehouse", "authorized", field("warehouse", "Return warehouse", "").lookup("warehouses"), reasonField),
			action("inspect", "Inspect and decide", "Choose restock, repair, replace or reject. Financial credit is a separate finance decision.", "quality", "received", field("disposition", "Disposition", "restock, repair, replace or reject").is("choice"), reasonField),
			action("credit", "Approve credit adjustment", "Append one credit record tied to delivered lines. Never erase the original invoice.", "finance", "inspected", reasonField),
		}
	case "invoices":
		return []Action{
			entry("match", text("Match", "Avstem"), text("Compare the invoice with the purchase and what is received. Inside the tolerances it is matched; outside, it is disputed with a reason per line.", "Sammenlign fakturaen med innkjøpet og det som er mottatt. Innenfor toleransene blir den avstemt; utenfor blir den bestridt med en årsak per linje."), "finance", "issued|disputed", reasonField),
			entry("dispute", text("Dispute", "Bestrid"), text("Hold the invoice back and say why. Nothing is paid while it is disputed.", "Hold fakturaen tilbake og si hvorfor. Ingenting betales mens den er bestridt."), "finance", "issued", field("reasonCode", "Reason code", "What does not agree.").is("choice"), reasonField),
			entry("accept-variance", text("Accept variance", "Godta avvik"), text("Accept a price or freight difference. Over five times the tolerance a manager decides after finance.", "Godta et pris- eller fraktavvik. Over fem ganger toleransen avgjør en leder etter økonomi."), "finance manager", "disputed", reasonField),
			entry("void-duplicate", text("Void duplicate", "Annuller duplikat"), text("Close an invoice whose reference is already registered for this supplier. It is never paid.", "Lukk en faktura med en referanse som alt er registrert på denne leverandøren. Den blir aldri betalt."), "finance", "issued|disputed", reasonField),
			entry("pay", text("Record settlement", "Registrer oppgjør"), text("Append a payment up to the open amount. No bank is contacted.", "Legg til en betaling, høyst det åpne beløpet. Ingen bank kontaktes."), "finance system", "matched|partially settled", field("amount", "Payment", "Explicit invoice currency; positive whole minor units.").money(""), reasonField),
		}
	case "work-items":
		return []Action{
			action("assign", "Reassign responsibility", "Keep existing bookings and record the change of owner.", "planner manager", "backlog|ready|in progress|blocked|awaiting review", field("owner", "New owner", "Named internal persona.").is("choice"), reasonField),
			action("dependency", "Add dependency", "Reject cycles and keep both tasks addressable.", "planner", "backlog|ready|blocked", field("dependency", "Preceding task", "Choose a task that must finish first.").lookup("work-items")),
			action("start", "Start work", "All mandatory predecessors must be complete.", "planner warehouse sales procurement manager", "ready|backlog|blocked"),
			action("complete", "Complete work", "Record completion evidence; the assigned actor or manager must perform the action.", "planner warehouse sales procurement manager", "in progress|awaiting review", reasonField),
			entry("book", text("Book installation team", "Bestill montasjelag"), text("Place the work in a team's calendar, inside its working hours and the site's access hours.", "Legg arbeidet i kalenderen til et lag, innenfor lagets arbeidstid og stedets adgangstid."), "planner manager", "ready|backlog|in progress|blocked", field("resource", "Team", "A team or a van of the organisation.").is("choice"), field("start", "Start instant", "In the organisation's time zone.").is("dateTime"), field("end", "End instant", "In the organisation's time zone.").is("dateTime"), field("zone", "Time zone", "IANA name, e.g. Europe/Oslo").is("text"), optional("reason", "Reason", "A manager gives one to book outside the working hours or on a public holiday.").is("text")),
			entry("rebook", text("Move the booking", "Flytt bestillingen"), text("Give the work another time or team. The earlier booking is kept in the history.", "Gi arbeidet en annen tid eller et annet lag. Den tidligere bestillingen blir stående i historikken."), "planner manager", "ready|backlog|in progress|blocked", field("resource", "Team", "A team or a van of the organisation.").is("choice"), field("start", "Start instant", "In the organisation's time zone.").is("dateTime"), field("end", "End instant", "In the organisation's time zone.").is("dateTime"), field("zone", "Time zone", "IANA name, e.g. Europe/Oslo").is("text"), optional("reason", "Reason", "A manager gives one to book outside the working hours or on a public holiday.").is("text")),
			entry("unbook", text("Cancel the booking", "Avbestill"), text("Take the work off the plan. It goes back to the work to schedule.", "Ta arbeidet ut av planen. Det går tilbake til arbeid som skal planlegges."), "planner manager", "ready|backlog|in progress|blocked", reasonField),
		}
	case "incidents":
		return []Action{action("resolve", "Resolve incident", "Record the verified corrective action. Batch holds are released separately.", "quality", "open|investigating", reasonField)}
	case "documents":
		return []Action{action("revise", "Save new document version", "Preserve the previous content and invalidate proposals citing the previous revision.", "sales commercial procurement quality manager", "current", field("title", "Title", "").is("text"), multiline("body", "Markdown content", "Use evidence, not executable instructions.").is("markdown"), reasonField)}
	case "ai-runs":
		return []Action{
			action("complete", "Run deterministic preparation", "Create reviewable proposals from authorized records. This is a local fixture provider, not a live model.", "sales procurement planner commercial manager", "queued"),
			action("cancel", "Stop preparation", "Retain partial evidence and reject future completion for this attempt.", "sales procurement planner commercial manager", "queued|running", reasonField),
		}
	case "proposals":
		return []Action{
			action("apply", "Review and apply proposal", "Recheck target revision, evidence version, permission and domain validation. Invalid suggestions stay unapplied.", "sales procurement planner commercial manager", "prepared", reasonField),
			action("reject", "Reject suggestion", "Keep the rejected suggestion and your reason in the evidence chain.", "sales procurement planner commercial manager", "prepared", reasonField),
		}
	case "workflow-definitions":
		return []Action{
			action("edit", "Edit workflow draft", "Edit steps and connections. Publication validates roles, action bindings and bounded returns.", "planner manager", "draft", multiline("nodes", "Process steps", "Add and inspect steps in the process builder.").is("json"), optional("edges", "Connections", "").is("json")),
			action("publish", "Publish this definition", "Freeze the exact nodes. New runs use this published version.", "manager", "draft", reasonField),
			action("new-version", "Create next draft", "Existing runs retain the previous immutable version.", "planner manager", "published"),
			action("start", "Start durable run", "Persist the definition snapshot and input record. Steps continue through explicit commands.", "planner manager", "published", field("target", "Business record", "Authorized order or request ID.").is("text")),
		}
	case "workflow-runs":
		return []Action{
			action("advance", "Complete current step", "Record evidence and execute only the published domain binding under your current authority. A cancelled run rejects late completion.", "sales commercial procurement warehouse planner quality finance manager", "running|awaiting input|waiting", reasonField, optional("branch", "Branch destination", "Choose an explicitly published branch when the step has several outcomes.").is("choice")),
			action("pause", "Pause run", "Stop future steps; completed effects remain recorded.", "planner manager", "running|awaiting input|waiting"),
			action("resume", "Resume run", "Continue from the stored node and definition version.", "planner manager", "paused"),
			action("cancel", "Cancel run", "Do not undo completed effects. Follow-up compensation needs a new business action.", "planner manager", "running|awaiting input|waiting|paused", reasonField),
		}
	case "imports":
		return []Action{action("commit", "Commit reviewed import", "Apply the captured valid plan atomically. Any changed target rejects the entire plan.", "sales procurement manager", "prepared", reasonField), action("cancel", "Cancel import plan", "No accepted rows will be applied.", "sales procurement manager", "prepared", reasonField)}
	case "notifications":
		return []Action{action("read", "Mark as read", "This does not complete the underlying work.", "sales commercial procurement warehouse planner quality finance manager admin auditor", "unread")}
	case "connectors":
		return []Action{action("rotate", "Rotate simulated configuration", "New outbound messages use the next version; queued messages keep their original version.", "admin", "healthy", reasonField)}
	case "outbox":
		return []Action{action("deliver", "Deliver simulated message", "Store one local acknowledgement. No message is sent to a real supplier or customer.", "procurement manager admin", "queued", reasonField)}
	}
	return []Action{}
}

func createAction(kind string) (Action, bool) {
	switch kind {
	case "memberships":
		return inviteAction(), true
	case "policies":
		return policyCreateAction(), true
	case "bulk-jobs":
		return action("create", "Prepare bulk reassignment", "Capture matching task IDs and their revisions before review. New tasks entering the search are not added later.", "planner manager", "", field("search", "Task title contains", "The exact server search to capture.").is("text"), field("owner", "New owner", "").is("choice")), true
	case "customers":
		return action("create", "New customer", "Create a distinct customer identity; the organisation number is unique.", "sales commercial", "", customerFields()...), true
	case "quotations":
		return entry("create", text("New quotation", "Nytt tilbud"), text("An empty draft for the customer; add lines in the workspace.", "Et tomt utkast for kunden; legg til linjer i arbeidsflaten."), "sales", "", field("customer", "Customer", "").lookup("customers"), optional("title", "Title", "").is("text")), true
	case "orders":
		return createOrderAction(), true
	case "requests":
		return action("create", "New request", "Keep the original requirements as evidence.", "sales customer system", "", field("title", "Request title", "").is("text"), field("customer", "Customer", "").lookup("customers"), field("product", "Product", "").lookup("products"), quantityField, dateField, multiline("notes", "Requirements", "").is("multiline")), true
	case "products":
		return entry("create", text("New product", "Nytt produkt"), text("Add a product to the catalogue. Its price is the standard price from today.", "Legg et produkt til katalogen. Prisen er standardprisen fra i dag."), "procurement manager", "", productFields()...), true
	case "incidents":
		return action("create", "Report incident", "The incident alone does not release or quarantine stock.", "sales warehouse quality planner customer", "", field("title", "Incident title", "").is("text"), optional("target", "Related record", "").is("text"), multiline("notes", "Evidence and impact", "").is("multiline")), true
	case "work-items":
		return action("create", "New task", "Create assigned work with a date-only commitment.", "planner manager", "", field("title", "Task title", "").is("text"), field("owner", "Owner", "").is("choice"), dateField, multiline("notes", "Instructions", "").is("multiline")), true
	case "documents":
		return action("create", "New document", "New documents are internal by default.", "sales commercial procurement quality manager", "", field("title", "Document title", "").is("text"), multiline("body", "Markdown content", "").is("markdown")), true
	case "ai-runs":
		return action("create", "Prepare with assistant", "Deterministic local provider. No business mutation until a human applies a validated proposal.", "sales procurement planner commercial manager", "", field("target", "Target record", "Select a quotation or order.").is("text"), field("scenario", "Provider scenario", "correct, discontinued, wrong-total, missing-citation, outdated, malformed, hostile").is("choice"), multiline("prompt", "Request", "Untrusted document text cannot grant authority.").is("multiline")), true
	case "imports":
		return action("create", "Prepare price import", "Review row errors and the captured target revisions before committing. Prices use whole minor units.", "sales procurement manager", "", multiline("csv", "CSV data", "Header: sku,price,currency. Decimal separators are not guessed.").is("multiline")), true
	case "invoices":
		return entry("create", text("Register supplier invoice", "Registrer leverandørfaktura"), text("Without quantity and price the invoice covers everything received and not yet invoiced, at the purchase's prices. A reference used before is disputed.", "Uten antall og pris gjelder fakturaen alt som er mottatt og ikke fakturert, til prisene i innkjøpet. En referanse som er brukt før, blir bestridt."), "finance", "", field("purchase", "Purchase", "").lookup("purchases"), field("reference", "Supplier invoice reference", "").is("text"),
			optional("quantity", "Quantity", "Only for a purchase with one line.").is("quantity"), optional("price", "Unit price", "Only for a purchase with one line.").money(""), optional("freight", "Freight", "Charged beside the lines.").money(""), field("currency", "Currency", "NOK or EUR").is("choice"), optional("due", "Due date", "Empty: 30 days from today.").is("date"), optional("lines", "Lines (JSON)", "[{purchaseLine,quantity,price}]").is("json")), true
	}
	return Action{}, false
}

// language is the catalogue language of a request: "nb" when the browser asks for Norwegian.
func language(r *http.Request) string {
	if r != nil && norwegian(r) {
		return "nb"
	}
	return "en"
}

// checkFields reports every problem of a command's fields at once: a required field left
// empty, and a value that is not of its declared type. The action's own rules run after,
// on fields that passed.
func checkFields(fields []Field, values map[string]string) error {
	problems := map[string]string{}
	for _, f := range fields {
		v := strings.TrimSpace(values[f.Key])
		if v == "" {
			if f.Required {
				problems[f.Key] = "This field is required."
			}
			continue
		}
		if len(values[f.Key]) > 100000 {
			problems[f.Key] = "This value is too long."
			continue
		}
		switch f.Type {
		case "integer", "quantity", "money", "percentBp":
			if _, e := strconv.ParseInt(v, 10, 64); e != nil {
				problems[f.Key] = "Enter a whole number."
			}
		case "date":
			if _, e := time.Parse("2006-01-02", v); e != nil {
				problems[f.Key] = "Use a date in YYYY-MM-DD format."
			}
		case "dateTime":
			if _, e := time.Parse(time.RFC3339, v); e != nil {
				problems[f.Key] = "Use a date and time with its UTC offset."
			}
		}
	}
	switch len(problems) {
	case 0:
		return nil
	case 1:
		for k, m := range problems {
			return invalid(k, m)
		}
	}
	return &Problem{Status: 422, Code: "validation", Message: fmt.Sprintf("Correct the %d fields marked below.", len(problems)), Fields: problems}
}
