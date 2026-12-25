module Copy.Postmortems exposing
    ( addItem
    , approved
    , aria
    , authorColumn
    , back
    , backToOne
    , bodyLabel
    , bulkConfirm
    , bulkQuestion
    , bulkResult
    , cancel
    , causeColumn
    , causeName
    , changed
    , choosePerson
    , closedColumn
    , commentPosted
    , comments
    , confirmTitle
    , conflictBody
    , contents
    , document
    , dueColumn
    , duration
    , edit
    , editTitle
    , exportCsv
    , incidentColumn
    , insertTimeline
    , itemColumn
    , itemRow
    , itemStatusName
    , items
    , itemsHint
    , itemsLead
    , itemsSearch
    , itemsTitle
    , lead
    , markDone
    , mtta
    , newOwner
    , noChoice
    , noItems
    , noReview
    , none
    , notDraft
    , open
    , openItemsColumn
    , openThreads
    , overdue
    , overdueBy
    , ownerColumn
    , pick
    , print
    , priorityColumn
    , priorityName
    , publish
    , publishWaits
    , published
    , publishedColumn
    , quickMine
    , reasonLabel
    , reasonNeeded
    , reassign
    , reject
    , rejectHint
    , rejectReason
    , rejected
    , reopen
    , requestReview
    , review
    , reviewStep
    , reviewers
    , reviewersHint
    , save
    , saved
    , saving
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
    , tileClosed
    , tileOpen
    , tileOverdue
    , title
    , titleColumn
    , ttm
    , useTheirs
    , whatLabel
    , wontfix
    , wontfixTitle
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
    pick l "Open items" "Åpne tiltak"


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


commentPosted : Locale -> String
commentPosted l =
    pick l "Comment posted." "Kommentaren er lagt inn."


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


edit : Locale -> String
edit l =
    pick l "Edit" "Endre"


editTitle : Locale -> String
editTitle l =
    pick l "Edit postmortem" "Endre etteranalyse"


save : Locale -> String
save l =
    pick l "Save" "Lagre"


saved : Locale -> String
saved l =
    pick l "Postmortem saved." "Etteranalysen er lagret."


saving : Locale -> String
saving l =
    pick l "Saved." "Lagret."


bodyLabel : Locale -> String
bodyLabel l =
    pick l "Document" "Dokument"


insertTimeline : Locale -> String
insertTimeline l =
    pick l "Insert timeline" "Sett inn tidslinje"


addItem : Locale -> String
addItem l =
    pick l "Add action item" "Legg til tiltak"


itemsHint : Locale -> String
itemsHint l =
    pick l "What must be done so it does not happen again, by whom and when." "Hva som må gjøres så det ikke skjer igjen, av hvem og når."


notDraft : Locale -> String
notDraft l =
    pick l "Only a draft can be edited. This one is in review or published." "Bare et utkast kan endres. Denne er til gjennomgang eller publisert."


conflictBody : Locale -> String
conflictBody l =
    pick l "Someone else saved this postmortem while you were writing. Your text is still here. Use their version, or copy what you need first." "Noen andre lagret etteranalysen mens du skrev. Teksten din er fortsatt her. Bruk deres versjon, eller kopier det du trenger først."


useTheirs : Locale -> String
useTheirs l =
    pick l "Use their version" "Bruk deres versjon"


backToOne : Locale -> String
backToOne l =
    pick l "Back to the postmortem" "Tilbake til etteranalysen"


itemsTitle : Locale -> String
itemsTitle l =
    pick l "Action items" "Tiltak"


itemsLead : Locale -> String
itemsLead l =
    pick l "What the postmortems asked for: the open ones first, by due date." "Det etteranalysene ba om: de åpne først, etter frist."


itemsSearch : Locale -> String
itemsSearch l =
    pick l "Search action items" "Søk i tiltak"


tileOpen : Locale -> String
tileOpen l =
    pick l "Open" "Åpne"


tileOverdue : Locale -> String
tileOverdue l =
    pick l "Overdue" "Forfalt"


tileClosed : Locale -> String
tileClosed l =
    pick l "Closed in 30 days" "Lukket på 30 dager"


quickMine : Locale -> String
quickMine l =
    pick l "Mine" "Mine"


closedColumn : Locale -> String
closedColumn l =
    pick l "Closed" "Lukket"


markDone : Locale -> String
markDone l =
    pick l "Mark done" "Merk som ferdig"


reopen : Locale -> String
reopen l =
    pick l "Reopen" "Åpne igjen"


{-| What a row of the form is called, before its number: "Action item 2".
-}
itemRow : Locale -> String
itemRow l =
    pick l "Action item" "Tiltak"


whatLabel : Locale -> String
whatLabel l =
    pick l "What should be done" "Hva som skal gjøres"


wontfix : Locale -> String
wontfix l =
    pick l "Won't fix" "Gjøres ikke"


reassign : Locale -> String
reassign l =
    pick l "Reassign" "Gi til en annen"


wontfixTitle : Locale -> String
wontfixTitle l =
    pick l "Why will it not be done?" "Hvorfor blir det ikke gjort?"


reasonLabel : Locale -> String
reasonLabel l =
    pick l "Reason" "Begrunnelse"


newOwner : Locale -> String
newOwner l =
    pick l "New owner" "Ny eier"


choosePerson : Locale -> String
choosePerson l =
    pick l "Choose a person." "Velg en person."


exportCsv : Locale -> String
exportCsv l =
    pick l "Export CSV" "Eksporter CSV"


bulkConfirm : Locale -> String
bulkConfirm l =
    pick l "Change them all" "Endre alle"


changed : Locale -> String
changed l =
    pick l "Action item changed." "Tiltaket er endret."


confirmTitle : Locale -> String
confirmTitle l =
    pick l "Change every match?" "Endre alle treff?"


overdueBy : Locale -> Int -> String
overdueBy l days =
    if days == 1 then
        pick l "1 day overdue" "1 dag for sent"

    else
        pick l (String.fromInt days ++ " days overdue") (String.fromInt days ++ " dager for sent")


{-| What a bulk action did: how many items it changed, by action (`done`, `open`, `assign`).
-}
bulkResult : Locale -> String -> Int -> String
bulkResult l action n =
    let
        count =
            String.fromInt n

        counted =
            if n == 1 then
                pick l "1 action item" "1 tiltak"

            else
                pick l (count ++ " action items") (count ++ " tiltak")
    in
    case action of
        "done" ->
            pick l ("Marked " ++ counted ++ " done.") ("Merket " ++ counted ++ " som ferdig.")

        "open" ->
            pick l ("Reopened " ++ counted ++ ".") ("Åpnet " ++ counted ++ " igjen.")

        _ ->
            pick l ("Gave " ++ counted ++ " to a new owner.") ("Ga " ++ counted ++ " til en ny eier.")


bulkQuestion : Locale -> Int -> String
bulkQuestion l n =
    pick l ("This changes the " ++ String.fromInt n ++ " action items that match the filter.") ("Dette endrer de " ++ String.fromInt n ++ " tiltakene som passer filteret.")
