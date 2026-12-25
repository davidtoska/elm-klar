module Copy.EventTypes exposing (description, groupName)

{-| What the event types of the webhooks mean. The codes (`document.created`) are the same in every language; the
server sends the groups and the explanations in English, and a type nobody has translated yet keeps them.
-}

import Klar.Locale as Locale exposing (Locale)


groupName : Locale -> String -> String
groupName locale group =
    case group of
        "documents" ->
            Locale.pick locale { nb = "Dokumenter", en = "Documents" }

        "members" ->
            Locale.pick locale { nb = "Medlemmer", en = "Members" }

        "api keys" ->
            Locale.pick locale { nb = "API-nøkler", en = "API keys" }

        "billing" ->
            Locale.pick locale { nb = "Fakturering", en = "Billing" }

        "usage" ->
            Locale.pick locale { nb = "Forbruk", en = "Usage" }

        "webhooks" ->
            Locale.pick locale { nb = "Webhook-endepunkter", en = "Webhook endpoints" }

        _ ->
            group


{-| The explanation of a type, from its code and what the server says about it.
-}
description : Locale -> { a | key : String, description : String } -> String
description locale eventType =
    Locale.pick locale { nb = norwegian eventType.key |> Maybe.withDefault eventType.description, en = eventType.description }


norwegian : String -> Maybe String
norwegian key =
    case key of
        "document.created" ->
            Just "Et dokument ble opprettet."

        "document.updated" ->
            Just "Et dokument ble endret."

        "document.deleted" ->
            Just "Et dokument ble slettet."

        "document.shared" ->
            Just "Et dokument ble delt med noen."

        "export.completed" ->
            Just "En eksport er ferdig og kan lastes ned."

        "member.invited" ->
            Just "Noen ble invitert til organisasjonen."

        "member.joined" ->
            Just "En invitasjon ble godtatt."

        "member.removed" ->
            Just "Et medlem ble deaktivert."

        "member.roleChanged" ->
            Just "Et medlem fikk en annen rolle."

        "apikey.created" ->
            Just "En API-nøkkel ble opprettet."

        "apikey.rotated" ->
            Just "En API-nøkkel ble rotert."

        "apikey.revoked" ->
            Just "En API-nøkkel ble trukket tilbake."

        "invoice.created" ->
            Just "En faktura ble utstedt."

        "invoice.paid" ->
            Just "En faktura ble betalt."

        "invoice.overdue" ->
            Just "En faktura er over forfall."

        "subscription.changed" ->
            Just "Planen eller antall brukerplasser ble endret."

        "usage.threshold" ->
            Just "En forbruksmåler passerte 80 eller 100 prosent."

        "endpoint.disabled" ->
            Just "Et endepunkt ble slått av."

        _ ->
            Nothing
