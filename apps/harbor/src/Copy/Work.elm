module Copy.Work exposing (..)

{-| The words of My work and of the discussion on an order or an offer (H26).
-}

import Copy exposing (counted)
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


work : Locale -> String
work locale =
    pick locale "My work" "Mitt arbeid"


intro : Locale -> String
intro locale =
    pick locale "What waits for you, one by one. Move with J and K." "Det som venter på deg, én om gangen. Flytt med J og K."


queue : Locale -> String
queue locale =
    pick locale "Waiting for you" "Venter på deg"


empty : Locale -> String
empty locale =
    pick locale "Nothing waits for you now." "Ingenting venter på deg nå."


more : Locale -> String
more locale =
    pick locale "There is more than the queue shows. The rest comes as you finish these." "Det er mer enn køen viser. Resten kommer når du blir ferdig med disse."


{-| Why a record is in the queue.
-}
why : Locale -> String -> String
why locale code =
    case code of
        "approve" ->
            pick locale "To approve" "Til godkjenning"

        "send" ->
            pick locale "Approved, to send" "Godkjent, skal sendes"

        "asked" ->
            pick locale "The customer asks for a change" "Kunden ber om en endring"

        "change" ->
            pick locale "New delivery day to approve" "Ny leveringsdag til godkjenning"

        "task" ->
            pick locale "Your task" "Din oppgave"

        "late" ->
            pick locale "Late from supplier" "Forsinket fra leverandør"

        "place" ->
            pick locale "Approved, to place" "Godkjent, skal bestilles"

        "take-in" ->
            pick locale "Return to receive" "Retur som skal mottas"

        "to-credit" ->
            pick locale "Return to credit" "Retur som skal krediteres"

        "failed" ->
            pick locale "Failed delivery" "Mislykket levering"

        "short" ->
            pick locale "Short this week" "Mangler denne uken"

        "return" ->
            pick locale "Open return" "Åpen retur"

        "count" ->
            pick locale "To count" "Skal telles"

        "post-count" ->
            pick locale "Count to approve" "Telling til godkjenning"

        "incident" ->
            pick locale "Open incident" "Åpent avvik"

        "credit" ->
            pick locale "Credit hold" "Kredittstopp"

        "disputed" ->
            pick locale "Disputed invoice" "Omtvistet faktura"

        "shortage" ->
            pick locale "Shortage" "Mangel"

        "hold" ->
            pick locale "On hold" "På vent"

        _ ->
            code


age : Locale -> Int -> String
age locale days =
    if days == 0 then
        pick locale "Today" "I dag"

    else if days == 1 then
        pick locale "1 day" "1 dag"

    else
        pick locale (String.fromInt days ++ " days") (String.fromInt days ++ " dager")


waited : Locale -> String
waited locale =
    pick locale "Has waited" "Har ventet"


reason : Locale -> String
reason locale =
    pick locale "Why it is here" "Hvorfor den er her"


party : Locale -> String
party locale =
    pick locale "Customer or supplier" "Kunde eller leverandør"


amount : Locale -> String
amount locale =
    pick locale "Amount" "Beløp"


due : Locale -> String
due locale =
    pick locale "Date" "Dato"


approve : Locale -> String
approve locale =
    pick locale "Approve" "Godkjenn"


reject : Locale -> String
reject locale =
    pick locale "Return for correction" "Returner for retting"


open : Locale -> String
open locale =
    pick locale "Open" "Åpne"


{-| The reason the audit log keeps for an approval with one key.
-}
approvedReason : Locale -> String
approvedReason locale =
    pick locale "Approved from My work" "Godkjent fra Mitt arbeid"


approved : Locale -> String -> String
approved locale number =
    pick locale ("Approved " ++ number ++ ".") ("Godkjente " ++ number ++ ".")


{-| "Already decided by Noor 10:42"
-}
alreadyDecided : Locale -> { by : String, at : String, action : String } -> String
alreadyDecided locale outcome =
    pick locale
        ("Already decided by " ++ outcome.by ++ " " ++ outcome.at ++ ": " ++ outcome.action)
        ("Allerede avgjort av " ++ outcome.by ++ " " ++ outcome.at ++ ": " ++ outcome.action)


formOpen : Locale -> String
formOpen locale =
    pick locale "Save or close the open form before you go on to another item." "Lagre eller lukk det åpne skjemaet før du går videre."


mark : Locale -> String
mark locale =
    pick locale "Tick several approvals to approve them together." "Kryss av flere godkjenninger for å godkjenne dem samlet."


decided : Locale -> String
decided locale =
    pick locale "Already decided" "Allerede avgjort"


approveMarked : Locale -> String
approveMarked locale =
    pick locale "Approve selected" "Godkjenn valgte"


onlyApprovals : Locale -> String
onlyApprovals locale =
    pick locale "Some of these are not for you to approve." "Noen av disse er ikke til godkjenning hos deg."


oneKind : Locale -> String
oneKind locale =
    pick locale "Select quotations or purchases, not both." "Velg tilbud eller innkjøp, ikke begge deler."


approveAsk : Locale -> Int -> String -> String
approveAsk locale count total =
    pick locale
        ("Approve " ++ counted count "item" "items" ++ ", " ++ total ++ " in total? Each is approved for itself: one that somebody changed meanwhile is refused and stays.")
        ("Godkjenne " ++ counted count "sak" "saker" ++ ", " ++ total ++ " til sammen? Hver sak godkjennes for seg: en som noen har endret i mellomtiden, avvises og blir stående.")


results : Locale -> { done : Int, refused : Int } -> String
results locale count =
    pick locale
        (String.fromInt count.done ++ " approved, " ++ String.fromInt count.refused ++ " refused")
        (String.fromInt count.done ++ " godkjent, " ++ String.fromInt count.refused ++ " avvist")


discussion : Locale -> String
discussion locale =
    pick locale "Discussion" "Diskusjon"


internal : Locale -> String
internal locale =
    pick locale "Internal" "Internt"


internalHint : Locale -> String
internalHint locale =
    pick locale "Only people at Harbor Supply see this." "Bare ansatte i Harbor Supply ser dette."


shared : Locale -> String
shared locale =
    pick locale "Shared with customer" "Delt med kunden"


sharedHint : Locale -> String -> String
sharedHint locale customer =
    pick locale (customer ++ " reads this in the customer portal.") (customer ++ " leser dette i kundeportalen.")


messages : Locale -> String
messages locale =
    pick locale "Messages with Harbor Supply" "Meldinger med Harbor Supply"


shareTitle : Locale -> String -> String
shareTitle locale customer =
    pick locale ("Share this with " ++ customer ++ "?") ("Dele dette med " ++ customer ++ "?")


shareMessage : Locale -> String -> String
shareMessage locale customer =
    pick locale
        ("Everybody with access to the portal of " ++ customer ++ " can read the comment. You are asked once; later shared comments are posted directly.")
        ("Alle med tilgang til portalen til " ++ customer ++ " kan lese kommentaren. Du blir spurt én gang; senere delte kommentarer legges ut direkte.")


shareConfirm : Locale -> String
shareConfirm locale =
    pick locale "Share comment" "Del kommentaren"
