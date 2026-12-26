module Copy.Status exposing (name)

{-| The words of a record's status. The English word is the code itself, except for the two holds of an
order, whose codes say nothing alone; the server sends codes only and never translates them. Pages with their own wording for a few states (invoices, counts, returns,
requests for offers) keep it in their own module.
-}

import Klar.Locale as Locale exposing (Locale)


name : Locale -> String -> String
name locale code =
    Locale.pick locale { en = english code, nb = norwegian code }


english : String -> String
english code =
    case code of
        "hold" ->
            "quality hold"

        "credit" ->
            "credit hold"

        _ ->
            code


norwegian : String -> String
norwegian code =
    case code of
        "accepted" ->
            "akseptert"

        "acknowledged" ->
            "bekreftet"

        "active" ->
            "aktiv"

        "answered" ->
            "besvart"

        "applied" ->
            "utført"

        "approved" ->
            "godkjent"

        "attached" ->
            "lagt ved"

        "authorized" ->
            "godkjent"

        "available" ->
            "tilgjengelig"

        "awaiting approval" ->
            "venter på godkjenning"

        "awaiting customer" ->
            "venter på kunden"

        "awaiting input" ->
            "venter på opplysninger"

        "awaiting review" ->
            "venter på kontroll"

        "awarded" ->
            "tildelt"

        "backlog" ->
            "ikke planlagt"

        "blocked" ->
            "blokkert"

        "cancelled" ->
            "avbrutt"

        "cancelled remainder" ->
            "resten avbestilt"

        "clarification needed" ->
            "må avklares"

        "closed" ->
            "lukket"

        "commercial review" ->
            "til kommersiell vurdering"

        "committed" ->
            "utført"

        "completed" ->
            "fullført"

        "confirmed" ->
            "bekreftet"

        "counted" ->
            "talt"

        "credited" ->
            "kreditert"

        "current" ->
            "gjeldende"

        "declined" ->
            "avslått"

        "delayed" ->
            "forsinket"

        "delivered" ->
            "levert"

        "delivery failed" ->
            "levering mislyktes"

        "disabled" ->
            "av"

        "discontinued" ->
            "utgått"

        "dispatched" ->
            "sendt"

        "disputed" ->
            "bestridt"

        "done" ->
            "ferdig"

        "draft" ->
            "utkast"

        "enabled" ->
            "på"

        "exhausted" ->
            "tomt"

        "expired" ->
            "utløpt"

        "failed" ->
            "mislyktes"

        "fulfilled" ->
            "oppfylt"

        "fulfilling" ->
            "under levering"

        "healthy" ->
            "i orden"

        "in progress" ->
            "pågår"

        "in review" ->
            "til godkjenning"

        "in transit" ->
            "underveis"

        "inspected" ->
            "kontrollert"

        "investigating" ->
            "undersøkes"

        "issued" ->
            "utstedt"

        "matched" ->
            "avstemt"

        "on hold" ->
            "på vent"

        "open" ->
            "åpen"

        "packed" ->
            "pakket"

        "partial" ->
            "delvis utført"

        "partially received" ->
            "delvis mottatt"

        "partially settled" ->
            "delvis oppgjort"

        "paused" ->
            "på pause"

        "picking" ->
            "plukkes"

        "placed" ->
            "bestilt"

        "planned" ->
            "planlagt"

        "planning review" ->
            "til planvurdering"

        "posted" ->
            "bokført"

        "prepared" ->
            "klargjort"

        "published" ->
            "publisert"

        "qualified" ->
            "avklart"

        "quarantined" ->
            "sperret"

        "queued" ->
            "i kø"

        "quoted" ->
            "tilbud laget"

        "read" ->
            "lest"

        "ready" ->
            "klar"

        "received" ->
            "mottatt"

        "rejected" ->
            "avslått"

        "replaced" ->
            "erstattet"

        "requested" ->
            "bedt om"

        "resolved" ->
            "løst"

        "revoked" ->
            "uten tilgang"

        "running" ->
            "kjører"

        "scheduled" ->
            "avtalt"

        "selected" ->
            "valgt"

        "sent" ->
            "sendt"

        "settled" ->
            "oppgjort"

        "staged" ->
            "lastet opp"

        "submitted" ->
            "innsendt"

        "succeeded" ->
            "fullført"

        "superseded" ->
            "erstattet"

        "unread" ->
            "ulest"

        "voided" ->
            "annullert"

        "waiting" ->
            "venter"

        "withdrawn" ->
            "trukket tilbake"

        "not invoiced" ->
            "ikke fakturert"

        "invoiced" ->
            "fakturert"

        "none" ->
            "ingen"

        "shortage" ->
            "mangler varer"

        "supplier delay" ->
            "leverandøren er forsinket"

        "hold" ->
            "kvalitetssperre"

        "credit" ->
            "kredittstopp"

        "customer-approved schedule change" ->
            "ny dato avtalt med kunden"

        _ ->
            code
