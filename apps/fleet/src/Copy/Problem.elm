module Copy.Problem exposing (change, refused, reported, waiting, word)

{-| The texts of a reported problem, the driver's "your route changed" and the recordings that
wait for the network (D2), in Norwegian and English.
-}

import Api.Problem exposing (Change)
import Copy exposing (pick)
import Klar.Locale exposing (Locale)


change : Locale -> Change -> String
change locale c =
    let
        order =
            c.orderNumber ++ ", " ++ c.name

        stop n =
            pick locale "stopp " "stop " ++ String.fromInt n
    in
    case c.kind of
        "added" ->
            pick locale ("Nytt stopp: " ++ order ++ ", som " ++ stop c.seq ++ ".") ("New stop: " ++ order ++ ", as " ++ stop c.seq ++ ".")

        "removed" ->
            pick locale ("Tatt av ruten: " ++ order ++ ".") ("Taken off the route: " ++ order ++ ".")

        "vehicle" ->
            pick locale ("Du kjører nå " ++ c.name ++ ".") ("You now drive " ++ c.name ++ ".")

        _ ->
            pick locale
                (order ++ " er nå " ++ stop c.seq ++ ", den var " ++ stop c.before ++ ".")
                (order ++ " is now " ++ stop c.seq ++ ", it was " ++ stop c.before ++ ".")


reported : Locale -> String -> String
reported locale number =
    pick locale
        ("Et problem er meldt på ruten (" ++ number ++ "). Sentralen arbeider med det.")
        ("A problem is reported on this route (" ++ number ++ "). Dispatch is working on it.")


waiting : Locale -> List String -> String
waiting locale numbers =
    pick locale "Lagret her og sendes når du har dekning: " "Kept here and sent when you are online: " ++ String.join ", " numbers ++ "."


refused : Locale -> String -> String -> String
refused locale number message =
    pick locale
        ("Registreringen av " ++ number ++ " ble avvist: " ++ message ++ " Åpne stoppet og registrer det på nytt.")
        ("The recording of " ++ number ++ " was refused: " ++ message ++ " Open the stop and record it again.")


word : Locale -> String -> String
word locale name =
    case name of
        "report" ->
            pick locale "Meld et problem" "Report a problem"

        "reportIntro" ->
            pick locale "Sentralen får beskjed med en gang og finner noen som kan ta stoppene." "Dispatch is told at once and finds someone to take the stops."

        "what" ->
            pick locale "Hva har skjedd?" "What has happened?"

        "breakdown" ->
            pick locale "Kjøretøyet har stoppet" "The vehicle broke down"

        "accident" ->
            pick locale "Ulykke" "Accident"

        "cannotContinue" ->
            pick locale "Kan ikke fortsette" "Cannot continue"

        "note" ->
            pick locale "Notat" "Note"

        "noteHint" ->
            pick locale "Hvor du er, og hva du trenger." "Where you are, and what you need."

        "send" ->
            pick locale "Meld til sentralen" "Tell dispatch"

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        "changed" ->
            pick locale "Ruten din er endret" "Your route changed"

        "seen" ->
            pick locale "Sett" "Seen"

        "unseen" ->
            pick locale "Ikke sett av sjåføren ennå" "Not yet seen by the driver"

        "sendNow" ->
            pick locale "Send nå" "Send now"

        "waitingTitle" ->
            pick locale "Venter på nett" "Waiting for the network"

        "stopWaiting" ->
            pick locale "Dette stoppet er registrert og venter på å bli sendt." "This stop is recorded and waits to be sent."

        "refusedTitle" ->
            pick locale "Ikke registrert" "Not recorded"

        "dismiss" ->
            pick locale "Lukk" "Dismiss"

        "problemTitle" ->
            pick locale "Problem på ruten" "Problem on the route"

        "openQueue" ->
            pick locale "Åpne avvikene" "Open the exceptions"

        other ->
            other
