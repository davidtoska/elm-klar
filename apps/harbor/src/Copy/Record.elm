module Copy.Record exposing (choosePurchase, command, download, historyNote, invoiceLinesHint, invoicePrice, invoiceQuantity, noAction, noRelated, noteTitle, outcomeText, outcomeUnknown, revisionOf, summary, tryAnother, unfinishedProcess, upload)

{-| Texts of the generic list and record page and of the action form they share.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


unfinishedProcess : Locale -> String
unfinishedProcess locale =
    pick locale "You can save the draft as it is. The points under the drawing must be put right before it can be published." "Du kan lagre utkastet slik det er. Punktene under tegningen må rettes før det kan publiseres."


tryAnother : Locale -> Bool -> String
tryAnother locale canCreate =
    if canCreate then
        pick locale "Try another search, or create the first one." "Prøv et annet søk, eller opprett den første."

    else
        pick locale "What comes is shown here. If you searched, try another word." "Det som kommer, vises her. Har du søkt, kan du prøve et annet ord."


download : Locale -> String
download locale =
    pick locale "Download attachment" "Last ned vedlegget"


upload : Locale -> String
upload locale =
    pick locale "Upload evidence" "Last opp dokumentasjon"


summary : Locale -> String
summary locale =
    pick locale "Record summary" "Sammendrag"


noAction : Locale -> String
noAction locale =
    pick locale "There is nothing for you to do here now." "Det er ikke noe for deg å gjøre her nå."


noRelated : Locale -> String
noRelated locale =
    pick locale "Nothing yet." "Ingenting ennå."


historyNote : Locale -> String
historyNote locale =
    pick locale "The last 100 things that were done" "De siste 100 tingene som er gjort"


outcomeUnknown : Locale -> String
outcomeUnknown locale =
    pick locale "Outcome unknown" "Ukjent resultat"


outcomeText : Locale -> String
outcomeText locale =
    pick locale "The server may have committed this command. Reconcile its identity before starting another business action." "Serveren kan ha lagret det du sendte. Kontroller resultatet før du starter en ny handling."


revisionOf : Locale -> Int -> String
revisionOf locale n =
    pick locale "Revision " "Revisjon " ++ String.fromInt n


command : Locale -> String -> String
command locale id =
    pick locale "Command " "Kommando " ++ id


choosePurchase : Locale -> String
choosePurchase locale =
    pick locale "Choose the purchase first; its lines come here." "Velg innkjøpet først; linjene kommer her."


invoiceLinesHint : Locale -> String
invoiceLinesHint locale =
    pick locale "Filled in with what is received and not yet invoiced, at the price of the purchase. Write what stands on the invoice; 0 leaves a line out." "Fylt ut med det som er mottatt og ikke fakturert, til prisen i innkjøpet. Skriv det som står på fakturaen; 0 utelater linjen."


invoiceQuantity : Locale -> String -> Int -> String
invoiceQuantity locale product received =
    pick locale (product ++ ", quantity (" ++ String.fromInt received ++ " received)") (product ++ ", antall (" ++ String.fromInt received ++ " mottatt)")


invoicePrice : Locale -> String -> String
invoicePrice locale product =
    pick locale (product ++ ", unit price") (product ++ ", enhetspris")


{-| The heading of a long text kept on a record, by its key.
-}
noteTitle : Locale -> String -> String
noteTitle locale key =
    case key of
        "body" ->
            pick locale "Document" "Dokument"

        "notes" ->
            pick locale "Working notes" "Merknader"

        "rationale" ->
            pick locale "Why this was suggested" "Hvorfor dette ble foreslått"

        "evidence" ->
            pick locale "Source evidence" "Dokumentasjon"

        "deliveryEvidence" ->
            pick locale "Delivery evidence" "Leveringsbevis"

        "holdReason" ->
            pick locale "Quality hold" "Kvalitetssperre"

        "inspection" ->
            pick locale "Inspection evidence" "Hva kontrollen viste"

        "decision" ->
            pick locale "Review decision" "Avgjørelse"

        "internalNotes" ->
            pick locale "Internal notes" "Interne merknader"

        _ ->
            key
