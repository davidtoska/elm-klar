module Copy.Postmortems exposing
    ( approved
    , aria
    , authorColumn
    , back
    , cancel
    , causeColumn
    , causeName
    , comments
    , contents
    , document
    , dueColumn
    , duration
    , incidentColumn
    , itemColumn
    , itemStatusName
    , items
    , lead
    , mtta
    , noChoice
    , noItems
    , noReview
    , none
    , open
    , openItemsColumn
    , openThreads
    , overdue
    , ownerColumn
    , pick
    , print
    , priorityColumn
    , priorityName
    , publish
    , publishWaits
    , published
    , publishedColumn
    , reasonNeeded
    , reject
    , rejectHint
    , rejectReason
    , rejected
    , requestReview
    , review
    , reviewStep
    , reviewers
    , reviewersHint
    , searchPlaceholder
    , send
    , sent
    , services
    , severityColumn
    , start
    , startBody
    , startTitle
    , started
    , statusColumn
    , statusName
    , teamColumn
    , title
    , titleColumn
    , ttm
    )

{-| The words of the postmortem screens (plan X4, X7).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


title : Locale -> String
title l =
    pick l "Postmortems" "Etteranalyser"


lead : Locale -> String
lead l =
    pick l "What each serious incident taught us, and what we do about it." "Hva hver alvorlig hendelse lærte oss, og hva vi gjør med det."


aria : Locale -> String
aria l =
    pick l "Postmortems" "Etteranalyser"


searchPlaceholder : Locale -> String
searchPlaceholder l =
    pick l "Search postmortems" "Søk i etteranalyser"


back : Locale -> String
back l =
    pick l "Back to postmortems" "Tilbake til etteranalyser"


incidentColumn : Locale -> String
incidentColumn l =
    pick l "Incident" "Hendelse"


titleColumn : Locale -> String
titleColumn l =
    pick l "Title" "Tittel"


statusColumn : Locale -> String
statusColumn l =
    pick l "Status" "Status"


causeColumn : Locale -> String
causeColumn l =
    pick l "Root cause" "Rotårsak"


authorColumn : Locale -> String
authorColumn l =
    pick l "Author" "Forfatter"


publishedColumn : Locale -> String
publishedColumn l =
    pick l "Published" "Publisert"


openItemsColumn : Locale -> String
openItemsColumn l =
    pick l "Open action items" "Åpne tiltak"


teamColumn : Locale -> String
teamColumn l =
    pick l "Team" "Team"


severityColumn : Locale -> String
severityColumn l =
    pick l "Severity" "Alvorlighet"


contents : Locale -> String
contents l =
    pick l "Contents" "Innhold"


document : Locale -> String
document l =
    pick l "Document" "Dokument"


duration : Locale -> String
duration l =
    pick l "Duration" "Varighet"


mtta : Locale -> String
mtta l =
    pick l "Time to acknowledge" "Tid til bekreftelse"


ttm : Locale -> String
ttm l =
    pick l "Time to mitigate" "Tid til begrensning"


services : Locale -> String
services l =
    pick l "Affected services" "Berørte tjenester"


review : Locale -> String
review l =
    pick l "Review" "Gjennomgang"


reviewStep : Locale -> String
reviewStep l =
    pick l "Reviewers" "De som går gjennom"


noReview : Locale -> String
noReview l =
    pick l "Nobody has been asked to review it yet." "Ingen er bedt om å gå gjennom den ennå."


requestReview : Locale -> String
requestReview l =
    pick l "Request review" "Be om gjennomgang"


reviewers : Locale -> String
reviewers l =
    pick l "Reviewers" "Hvem skal gå gjennom"


reviewersHint : Locale -> String
reviewersHint l =
    pick l "One person or more. Everyone must approve before it can be published." "Én person eller flere. Alle må godkjenne før den kan publiseres."


send : Locale -> String
send l =
    pick l "Send" "Send"


cancel : Locale -> String
cancel l =
    pick l "Cancel" "Avbryt"


reject : Locale -> String
reject l =
    pick l "Ask for changes" "Be om endringer"


rejectReason : Locale -> String
rejectReason l =
    pick l "What should change?" "Hva bør endres?"


rejectHint : Locale -> String
rejectHint l =
    pick l "Your answer is posted as a comment and the postmortem becomes a draft again." "Svaret ditt blir en kommentar, og etteranalysen blir et utkast igjen."


publish : Locale -> String
publish l =
    pick l "Publish" "Publiser"


publishWaits : Locale -> String
publishWaits l =
    pick l "It can be published when every reviewer has approved it." "Den kan publiseres når alle har godkjent den."


comments : Locale -> String
comments l =
    pick l "Comments" "Kommentarer"


items : Locale -> String
items l =
    pick l "Action items" "Tiltak"


noItems : Locale -> String
noItems l =
    pick l "No action items yet." "Ingen tiltak ennå."


itemColumn : Locale -> String
itemColumn l =
    pick l "Action item" "Tiltak"


ownerColumn : Locale -> String
ownerColumn l =
    pick l "Owner" "Eier"


dueColumn : Locale -> String
dueColumn l =
    pick l "Due" "Frist"


priorityColumn : Locale -> String
priorityColumn l =
    pick l "Priority" "Prioritet"


overdue : Locale -> String
overdue l =
    pick l "Overdue" "Forfalt"


print : Locale -> String
print l =
    pick l "Print" "Skriv ut"


startTitle : Locale -> String
startTitle l =
    pick l "Postmortem" "Etteranalyse"


startBody : Locale -> String
startBody l =
    pick l "The incident is resolved. Write down what happened while it is fresh. The draft starts with the times and the timeline." "Hendelsen er løst. Skriv ned hva som skjedde mens det er ferskt. Utkastet starter med tidene og tidslinjen."


start : Locale -> String
start l =
    pick l "Start postmortem" "Start etteranalyse"


open : Locale -> String
open l =
    pick l "Open postmortem" "Åpne etteranalysen"


sent : Locale -> String
sent l =
    pick l "Review requested." "Gjennomgang er bestilt."


approved : Locale -> String
approved l =
    pick l "You approved it." "Du har godkjent den."


rejected : Locale -> String
rejected l =
    pick l "You asked for changes. It is a draft again." "Du ba om endringer. Den er et utkast igjen."


published : Locale -> String
published l =
    pick l "Published." "Publisert."


started : Locale -> String
started l =
    pick l "Draft created." "Utkastet er opprettet."


none : Locale -> String
none l =
    pick l "None" "Ingen"


reasonNeeded : Locale -> String
reasonNeeded l =
    pick l "Say what should change." "Si hva som bør endres."


noChoice : Locale -> String
noChoice l =
    pick l "Choose at least one person." "Velg minst én person."


statusName : Locale -> String -> String
statusName l status =
    case status of
        "draft" ->
            pick l "Draft" "Utkast"

        "in_review" ->
            pick l "In review" "Til gjennomgang"

        _ ->
            pick l "Published" "Publisert"


causeName : Locale -> String -> String
causeName l cause =
    case cause of
        "deploy" ->
            pick l "Deploy" "Utrulling"

        "capacity" ->
            pick l "Capacity" "Kapasitet"

        "dependency" ->
            pick l "Dependency" "Avhengighet"

        "config" ->
            pick l "Configuration" "Konfigurasjon"

        "external" ->
            pick l "External" "Ekstern"

        _ ->
            pick l "Unknown" "Ukjent"


priorityName : Locale -> String -> String
priorityName l priority =
    case priority of
        "high" ->
            pick l "High" "Høy"

        "medium" ->
            pick l "Medium" "Middels"

        _ ->
            pick l "Low" "Lav"


itemStatusName : Locale -> String -> String
itemStatusName l status =
    case status of
        "open" ->
            pick l "Open" "Åpent"

        "done" ->
            pick l "Done" "Ferdig"

        _ ->
            pick l "Won't fix" "Gjøres ikke"


{-| Why Publish is off while comments are open.
-}
openThreads : Locale -> Int -> String
openThreads l n =
    if n == 1 then
        pick l "Resolve the open comment before it is published." "Løs den åpne kommentaren før den publiseres."

    else
        pick l ("Resolve the " ++ String.fromInt n ++ " open comments before it is published.") ("Løs de " ++ String.fromInt n ++ " åpne kommentarene før den publiseres.")
