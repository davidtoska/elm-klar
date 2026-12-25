module Copy.Webhooks exposing
    ( allEvents
    , allTypesLabel
    , behaviourHint
    , behaviourLabel
    , behaviourName
    , cancelLabel
    , colEvents
    , colLastDelivery
    , colStatus
    , colSuccess
    , colUrl
    , created
    , deleteLabel
    , deleteMessage
    , deleteQuestion
    , deleted
    , descLabel
    , disableLabel
    , disabledReason
    , doneLabel
    , drawerEditTitle
    , drawerNewTitle
    , emptyAction
    , emptyText
    , emptyTitle
    , enableLabel
    , eventsCount
    , leaveQuestion
    , limitLine
    , listIntro
    , neverDelivered
    , saveLabel
    , saved
    , secretIntro
    , secretLabel
    , secretLost
    , secretTitle
    , simulatedNote
    , statusChanged
    , statusName
    , tableLabel
    , title
    , typesLabel
    , urlHint
    , urlLabel
    )

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


title : Locale -> String
title locale =
    Locale.pick locale { nb = "Webhook-endepunkter", en = "Webhook endpoints" }


tableLabel : Locale -> String
tableLabel locale =
    title locale


listIntro : Locale -> String
listIntro locale =
    Locale.pick locale
        { nb = "Endepunktene som får hendelser fra Fjordbase. Mottakerne er simulerte: ingenting forlater denne maskinen."
        , en = "The endpoints that receive events from Fjordbase. The receivers are simulated: nothing leaves this machine."
        }


limitLine : Locale -> Int -> Int -> String
limitLine locale used limit =
    Locale.pick locale
        { nb = Format.int locale used ++ " av " ++ Format.int locale limit ++ " endepunkter"
        , en = Format.int locale used ++ " of " ++ Format.int locale limit ++ " endpoints"
        }


colUrl : Locale -> String
colUrl locale =
    Locale.pick locale { nb = "Adresse", en = "URL" }


colEvents : Locale -> String
colEvents locale =
    Locale.pick locale { nb = "Hendelser", en = "Events" }


colStatus : Locale -> String
colStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


colSuccess : Locale -> String
colSuccess locale =
    Locale.pick locale { nb = "Suksess, 7 dager", en = "Success, 7 days" }


colLastDelivery : Locale -> String
colLastDelivery locale =
    Locale.pick locale { nb = "Siste levering", en = "Last delivery" }


neverDelivered : Locale -> String
neverDelivered locale =
    Locale.pick locale { nb = "Ingen leveringer", en = "No deliveries" }


allEvents : Locale -> String
allEvents locale =
    Locale.pick locale { nb = "Alle hendelser", en = "All events" }


eventsCount : Locale -> Int -> String
eventsCount locale n =
    Locale.pick locale
        { nb =
            if n == 1 then
                "1 hendelsestype"

            else
                Format.int locale n ++ " hendelsestyper"
        , en =
            if n == 1 then
                "1 event type"

            else
                Format.int locale n ++ " event types"
        }


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "enabled" ->
            Locale.pick locale { nb = "På", en = "Enabled" }

        _ ->
            Locale.pick locale { nb = "Av", en = "Disabled" }


{-| The reason a disabled endpoint carries; the server stores a code.
-}
disabledReason : Locale -> String -> String
disabledReason locale reason =
    case reason of
        "failures" ->
            Locale.pick locale { nb = "Slått av automatisk etter 72 timer med feil", en = "Disabled automatically after 72 hours of failures" }

        "gone" ->
            Locale.pick locale { nb = "Slått av automatisk: mottakeren svarte 410 Gone", en = "Disabled automatically: the receiver answered 410 Gone" }

        _ ->
            Locale.pick locale { nb = "Slått av for hånd", en = "Disabled by hand" }


{-| The same question as the rest of the app asks before a page with unsaved input is left.
-}
leaveQuestion : Locale -> { question : String, message : String, consequences : List String, confirm : String }
leaveQuestion locale =
    { question = Locale.pick locale { nb = "Lukke uten å lagre?", en = "Close without saving?" }
    , message = Locale.pick locale { nb = "Det du har skrevet, går tapt.", en = "What you have written is lost." }
    , consequences = []
    , confirm = Locale.pick locale { nb = "Lukk uten å lagre", en = "Close without saving" }
    }


emptyTitle : Locale -> String
emptyTitle locale =
    Locale.pick locale { nb = "Ingen endepunkter ennå", en = "No endpoints yet" }


emptyText : Locale -> String
emptyText locale =
    Locale.pick locale
        { nb = "Legg til et endepunkt for å få hendelser som document.created og invoice.paid."
        , en = "Add an endpoint to receive events such as document.created and invoice.paid."
        }


emptyAction : Locale -> String
emptyAction locale =
    Locale.pick locale { nb = "Nytt endepunkt", en = "New endpoint" }


drawerNewTitle : Locale -> String
drawerNewTitle locale =
    emptyAction locale


drawerEditTitle : Locale -> String
drawerEditTitle locale =
    Locale.pick locale { nb = "Endre endepunkt", en = "Edit endpoint" }


urlLabel : Locale -> String
urlLabel locale =
    Locale.pick locale { nb = "Adresse", en = "URL" }


urlHint : Locale -> String
urlHint locale =
    Locale.pick locale { nb = "Må starte med https:// (eller http://localhost). Adressen kalles aldri.", en = "Must start with https:// (or http://localhost). The address is never called." }


descLabel : Locale -> String
descLabel locale =
    Locale.pick locale { nb = "Beskrivelse", en = "Description" }


typesLabel : Locale -> String
typesLabel locale =
    Locale.pick locale { nb = "Hendelsestyper", en = "Event types" }


allTypesLabel : Locale -> String
allTypesLabel locale =
    Locale.pick locale { nb = "Alle hendelsestyper", en = "All event types" }


behaviourLabel : Locale -> String
behaviourLabel locale =
    Locale.pick locale { nb = "Demo: slik svarer mottakeren", en = "Demo: how the receiver answers" }


behaviourHint : Locale -> String
behaviourHint locale =
    Locale.pick locale { nb = "Mottakeren er simulert. Dette valget styrer svarene.", en = "The receiver is simulated. This choice controls its answers." }


simulatedNote : Locale -> String
simulatedNote locale =
    Locale.pick locale
        { nb = "Mottakeren er simulert: leveringene går aldri ut av denne maskinen."
        , en = "The receiver is simulated: deliveries never leave this machine."
        }


behaviourName : Locale -> String -> String
behaviourName locale behaviour =
    case behaviour of
        "flaky" ->
            Locale.pick locale { nb = "Ustabil (30 % feil 500)", en = "Flaky (30 % error 500)" }

        "slow" ->
            Locale.pick locale { nb = "Treg (halvparten tidsavbrudd)", en = "Slow (half time out)" }

        "down" ->
            Locale.pick locale { nb = "Nede (tilkobling avvist)", en = "Down (connection refused)" }

        "gone" ->
            Locale.pick locale { nb = "Borte (410 Gone)", en = "Gone (410 Gone)" }

        _ ->
            Locale.pick locale { nb = "Frisk (200 OK)", en = "Healthy (200 OK)" }


saveLabel : Locale -> String
saveLabel locale =
    Locale.pick locale { nb = "Lagre", en = "Save" }


cancelLabel : Locale -> String
cancelLabel locale =
    Locale.pick locale { nb = "Avbryt", en = "Cancel" }


doneLabel : Locale -> String
doneLabel locale =
    Locale.pick locale { nb = "Ferdig", en = "Done" }


created : Locale -> String -> String
created locale host =
    Locale.pick locale { nb = "Endepunktet " ++ host ++ " er laget.", en = "The endpoint " ++ host ++ " was created." }


saved : Locale -> String -> String
saved locale host =
    Locale.pick locale { nb = "Endepunktet " ++ host ++ " er lagret.", en = "The endpoint " ++ host ++ " was saved." }


deleted : Locale -> String -> String
deleted locale host =
    Locale.pick locale { nb = "Endepunktet " ++ host ++ " er slettet.", en = "The endpoint " ++ host ++ " was deleted." }


statusChanged : Locale -> String -> String -> String
statusChanged locale host status =
    Locale.pick locale
        { nb =
            "Endepunktet "
                ++ host
                ++ " er slått "
                ++ (if status == "enabled" then
                        "på."

                    else
                        "av."
                   )
        , en = "The endpoint " ++ host ++ " was " ++ status ++ "."
        }


enableLabel : Locale -> String
enableLabel locale =
    Locale.pick locale { nb = "Slå på", en = "Enable" }


disableLabel : Locale -> String
disableLabel locale =
    Locale.pick locale { nb = "Slå av", en = "Disable" }


deleteLabel : Locale -> String
deleteLabel locale =
    Locale.pick locale { nb = "Slett", en = "Delete" }


deleteQuestion : Locale -> String -> String
deleteQuestion locale host =
    Locale.pick locale { nb = "Slette " ++ host ++ "?", en = "Delete " ++ host ++ "?" }


deleteMessage : Locale -> String
deleteMessage locale =
    Locale.pick locale
        { nb = "Endepunktet og alle leveringene til det slettes. Dette kan ikke angres."
        , en = "The endpoint and all its deliveries are deleted. This cannot be undone."
        }


secretTitle : Locale -> String
secretTitle locale =
    Locale.pick locale { nb = "Signeringshemmeligheten din", en = "Your signing secret" }


secretIntro : Locale -> String
secretIntro locale =
    Locale.pick locale
        { nb = "Kopier hemmeligheten nå. Den vises bare denne ene gangen og kan ikke hentes igjen."
        , en = "Copy the secret now. It is shown only this once and cannot be fetched again."
        }


secretLabel : Locale -> String
secretLabel locale =
    Locale.pick locale { nb = "Signeringshemmelighet", en = "Signing secret" }


secretLost : Locale -> String
secretLost locale =
    Locale.pick locale
        { nb = "Hemmeligheten ble laget, men svaret som viser den, kom aldri frem, og den vises bare én gang. Roter hemmeligheten på siden til endepunktet for å få en ny."
        , en = "The secret was made, but the answer that shows it never arrived, and it is shown only once. Roll the secret on the endpoint's page to get a new one."
        }
