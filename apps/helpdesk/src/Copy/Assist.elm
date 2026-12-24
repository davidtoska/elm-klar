module Copy.Assist exposing (..)

{-| The texts of the simulated assistant (S35): the tab, the banner, the proposals' titles
and the one line of the inbox.
-}

import Copy exposing (p)
import Klar.Locale exposing (Locale)


detailsTab : Locale -> String
detailsTab l =
    p l "Detaljer" "Details"


assistantTab : Locale -> String
assistantTab l =
    p l "Assistent" "Assistant"


sideTabs : Locale -> String
sideTabs l =
    p l "Sidekolonnen" "Side column"


banner : Locale -> String
banner l =
    p l "Simulert assistent: regelbasert, kjører på denne tjeneren og bruker ingen ekstern tjeneste." "Simulated assistant: rule-based, runs on this server, calls no outside service."


reviewLabel : Locale -> String
reviewLabel l =
    p l "Forslag fra assistenten" "Assistant proposals"


generate : Locale -> String
generate l =
    p l "Lag forslag" "Propose"


generateAgain : Locale -> String
generateAgain l =
    p l "Lag nye forslag" "Propose again"


approveAll : Locale -> String
approveAll l =
    p l "Godkjenn alle" "Approve all"


nothing : Locale -> String
nothing l =
    p l "Ingen forslag å vurdere. Trykk «Lag forslag» for å la assistenten se på saken." "No proposals to review. Choose Propose to let the assistant look at the ticket."


nothingToSay : Locale -> String
nothingToSay l =
    p l "Assistenten har ingenting å foreslå: saken har allerede det den ville foreslått." "The assistant has nothing to propose: the ticket already has what it would suggest."


stale : Locale -> String
stale l =
    p l "Saken er endret etter at forslagene ble laget. Lag nye forslag før du vurderer dem." "The ticket changed after these proposals were made. Propose again before you review them."


staleAfterSave : Locale -> String
staleAfterSave l =
    p l "Noen endret saken mens du vurderte. Ingenting ble lagret. Lag nye forslag." "Someone changed the ticket while you were reviewing. Nothing was saved. Propose again."


applied : Locale -> String
applied l =
    p l "Beslutningene er lagret." "Decisions saved."


history : Locale -> String
history l =
    p l "Tidligere beslutninger" "Earlier decisions"


approvedBy : Locale -> String -> String -> String
approvedBy l who what =
    p l (who ++ " godkjente: " ++ what) (who ++ " approved: " ++ what)


rejectedBy : Locale -> String -> String -> String -> String
rejectedBy l who what reason =
    p l (who ++ " avslo: " ++ what ++ " (" ++ reason ++ ")") (who ++ " rejected: " ++ what ++ " (" ++ reason ++ ")")


kind : Locale -> String -> String
kind l k =
    case k of
        "queue" ->
            p l "Kø" "Queue"

        "priority" ->
            p l "Prioritet" "Priority"

        "topic" ->
            p l "Kontaktårsak" "Contact reason"

        "tags" ->
            p l "Merker" "Tags"

        "reply" ->
            p l "Svar til kunden" "Reply to the customer"

        _ ->
            k


macroSource : Locale -> String -> String
macroSource l name =
    p l ("Makro: " ++ name) ("Macro: " ++ name)


articleSource : Locale -> String -> String
articleSource l title =
    p l ("Artikkel: " ++ title) ("Article: " ++ title)


ticketSource : Locale -> Int -> String -> String
ticketSource l id subject =
    p l ("Sak #" ++ String.fromInt id ++ " " ++ subject) ("Ticket #" ++ String.fromInt id ++ " " ++ subject)


hintLine : Locale -> String -> String
hintLine l text =
    p l ("Assistenten foreslår: " ++ text) ("The assistant suggests: " ++ text)


openAssistant : Locale -> String
openAssistant l =
    p l "Åpne assistenten" "Open the assistant"


chatLabel : Locale -> String
chatLabel l =
    p l "Spør assistenten om saken" "Ask the assistant about the ticket"


chatHint : Locale -> String
chatHint l =
    p l
        "Den kan oppsummere saken, finne lignende saker, lage et utkast til svar og forklare SLA-en. Bare du ser samtalen."
        "It can summarise the ticket, find similar tickets, draft a reply and explain the SLA. Only you see the conversation."


chatAuthor : Locale -> String
chatAuthor l =
    p l "Simulert assistent" "Simulated assistant"


useAsReply : Locale -> String
useAsReply l =
    p l "Bruk som svar" "Use as reply"


stoppedAnswer : Locale -> String
stoppedAnswer l =
    p l "Du stoppet svaret her." "You stopped the answer here."
