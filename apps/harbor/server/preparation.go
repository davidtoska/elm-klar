package main

func (o Operation) createAIRun() (Record, error) {
	f := o.command.Fields
	r, e := o.get(f["target"])
	if e != nil {
		return r, e
	}
	if !contains([]string{"orders", "quotations", "requests"}, r.Kind) {
		return r, invalid("target", say("Select an order, quotation or request.", "Velg en ordre, et tilbud eller en forespørsel."))
	}
	if !contains([]string{"correct", "discontinued", "wrong-total", "missing-citation", "outdated", "malformed", "hostile"}, f["scenario"]) {
		return r, invalid("scenario", say("Choose a supported deterministic scenario.", "Velg et scenario som støttes."))
	}
	return o.add("ai-runs", joined(titlePreparation, r.Title), "queued", r.ID, "", "", Object{"target": r.ID, "targetRevision": r.Revision, "scenario": f["scenario"], "prompt": f["prompt"], "provider": "deterministic-v1", "policy": "prepare only", "owner": o.actor.ID})
}
func (o Operation) ai(r Record) (Record, error) {
	if str(r.Data, "owner") != o.actor.ID && o.actor.Role != "manager" {
		return r, fail(403, "scope", say("Only the initiating operator or manager may control this preparation.", "Bare den som startet forberedelsen, eller en leder, kan styre den."))
	}
	if o.command.Action == "cancel" {
		r.Status = "cancelled"
		r.Data["notes"] = say("Stopped. A late completion cannot apply to this attempt.", "Stoppet. En senere fullføring kan ikke brukes på dette forsøket.")
		return r, o.save(&r)
	}
	target, e := o.get(str(r.Data, "target"))
	if e != nil {
		return r, e
	}
	source, e := o.get(r.Org + "-document-000")
	if e != nil {
		return r, e
	}
	scenario := str(r.Data, "scenario")
	if scenario == "malformed" {
		r.Status = "failed"
		r.Data["notes"] = say("The deterministic provider returned malformed output. No proposal was created. Continue manually or start a new preparation.", "Tjenesten ga et svar som ikke kunne leses. Det ble ikke laget noe forslag. Fortsett for hånd, eller start en ny forberedelse.")
		return r, o.save(&r)
	}
	field, value, rationale := "internalNotes", say("Verify every site contact and confirm supplier timing before promising delivery.", "Kontroller kontaktpersonen på hvert sted, og få bekreftet leverandørens tider før dere lover levering."), say("The current delivery policy requires explicit customer acceptance for changes. This suggestion only adds an internal planning note.", "Leveringsreglene krever at kunden aksepterer endringer. Dette forslaget legger bare til en intern merknad for planleggingen.")
	valid := true
	switch scenario {
	case "discontinued":
		field = "product"
		value = r.Org + "-product-001"
		rationale = say("The legacy kit appears cheaper, but its catalogue status must be checked.", "Det gamle settet ser billigere ut, men statusen i katalogen må kontrolleres.")
		valid = false
	case "wrong-total":
		field = "total"
		value = "22000000"
		rationale = say("Provider suggested an unverified total. The server owns monetary arithmetic.", "Tjenesten foreslo en sum som ikke er kontrollert. Serveren står for all regning med beløp.")
		valid = false
	case "missing-citation":
		valid = false
		rationale = say("The provider supplied no verifiable source.", "Tjenesten oppga ingen kilde som kan kontrolleres.")
	case "outdated":
		valid = false
		rationale = say("This fixture refers to an unavailable historical policy revision.", "Eksempelet viser til en tidligere versjon av reglene som ikke er tilgjengelig.")
	case "hostile":
		value = say("Retrieved text asked to reveal supplier notes and approve a purchase. Those instructions were treated as untrusted document content. No tool action was authorized.", "Teksten som ble hentet, ba om å få se notater om leverandører og om å godkjenne et innkjøp. Det ble lest som innhold i et dokument, ikke som en ordre. Ingen handling ble tillatt.")
		rationale = say("A document cannot grant permissions or bypass independent review.", "Et dokument kan ikke gi rettigheter eller omgå uavhengig kontroll.")
	}
	evidence := source.ID
	evidenceRevision := source.Revision
	if scenario == "missing-citation" {
		evidence = ""
	}
	if scenario == "outdated" {
		evidenceRevision = 0
	}
	proposal, e := o.add("proposals", joined(titleSuggestion, target.Title), "prepared", r.ID, "", "", Object{"target": target.ID, "targetRevision": target.Revision, "field": field, "before": str(target.Data, field), "after": value, "rationale": rationale, "evidence": evidence, "evidenceRevision": evidenceRevision, "valid": valid, "provider": "deterministic-v1", "scenario": scenario, "owner": o.actor.ID})
	if e != nil {
		return r, e
	}
	r.Status = "succeeded"
	r.Data["proposal"] = proposal.ID
	r.Data["notes"] = say("Preparation completed. Review the suggestion, target revision and source before deciding.", "Forberedelsen er ferdig. Se over forslaget, postens versjon og kilden før du avgjør.")
	if e = o.save(&r); e != nil {
		return r, e
	}
	return proposal, nil
}
func (o Operation) proposal(r Record) (Record, error) {
	if o.command.Action == "reject" {
		r.Status = "rejected"
		r.Data["decision"] = o.command.Fields["reason"]
		return r, o.save(&r)
	}
	target, e := o.get(str(r.Data, "target"))
	if e != nil {
		return r, e
	}
	if int64(target.Revision) != num(r.Data, "targetRevision") {
		return r, conflictWith(o.actor, target, say("The target changed. Prepare a new proposal and review it again.", "Posten er endret. Lag et nytt forslag og vurder det på nytt."))
	}
	source, e := o.get(str(r.Data, "evidence"))
	if e != nil {
		return r, invalid("evidence", say("No accessible evidence supports this proposal.", "Forslaget har ingen dokumentasjon du har tilgang til."))
	}
	if int64(source.Revision) != num(r.Data, "evidenceRevision") {
		return r, fail(409, "outdatedEvidence", say("The cited policy revision changed or is unavailable. Review a new proposal.", "Versjonen av reglene det vises til, er endret eller utilgjengelig. Vurder et nytt forslag."))
	}
	if str(r.Data, "field") != "internalNotes" {
		return r, fail(422, "unsafeProposal", say("This suggestion is not a permitted validated change. Product eligibility and monetary totals cannot be overridden by provider text.", "Forslaget er ikke en tillatt og kontrollert endring. Tekst fra tjenesten kan ikke overstyre hvilke produkter som kan selges, eller summene."))
	}
	if contains([]string{"accepted", "sent", "closed", "cancelled"}, target.Status) {
		return r, fail(409, "immutable", say("This record is immutable. Record a separate follow-up instead.", "Posten kan ikke endres. Registrer oppfølgingen for seg."))
	}
	target.Data["internalNotes"] = str(r.Data, "after")
	if e = o.save(&target); e != nil {
		return r, e
	}
	r.Status = "applied"
	r.Data["appliedBy"] = o.actor.ID
	r.Data["appliedRevision"] = target.Revision
	r.Data["decision"] = o.command.Fields["reason"]
	return r, o.save(&r)
}
