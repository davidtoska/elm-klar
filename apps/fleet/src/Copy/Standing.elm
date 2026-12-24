module Copy.Standing exposing (made, rule, summary, word)

{-| The texts of the standing orders (D3), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Date as Date
import Klar.Locale exposing (Locale)
import Klar.Recurrence as Recurrence


{-| The rule text as a sentence in the person's language; the text itself when it cannot be read.
-}
rule : Locale -> String -> String -> String
rule locale startOn rrule =
    case Date.fromIso startOn |> Maybe.map (\start -> Recurrence.fromRRule { start = start } rrule) of
        Just (Ok parsed) ->
            Recurrence.describe locale parsed

        _ ->
            rrule


made : Locale -> List String -> String
made locale numbers =
    case numbers of
        [] ->
            pick locale "Lagret. Ingen nye ordrer de neste 14 dagene." "Saved. No new orders in the next 14 days."

        [ one ] ->
            pick locale ("Lagret. Ordre " ++ one ++ " er opprettet.") ("Saved. Order " ++ one ++ " is made.")

        _ ->
            pick locale
                ("Lagret. " ++ String.fromInt (List.length numbers) ++ " ordrer er opprettet for de neste 14 dagene.")
                ("Saved. " ++ String.fromInt (List.length numbers) ++ " orders are made for the next 14 days.")


{-| What each delivery holds, and how many orders there are so far.
-}
summary : Locale -> { window : String, parcels : Int, weight : String, orders : Int } -> String
summary locale s =
    pick locale
        (s.window ++ " · " ++ String.fromInt s.parcels ++ " kolli · " ++ s.weight ++ " · " ++ count s.orders "ordre" "ordrer" ++ " opprettet")
        (s.window ++ " · " ++ count s.parcels "parcel" "parcels" ++ " · " ++ s.weight ++ " · " ++ count s.orders "order made" "orders made")


count : Int -> String -> String -> String
count n one many =
    String.fromInt n
        ++ " "
        ++ (if n == 1 then
                one

            else
                many
           )


word : Locale -> String -> String
word locale name =
    case name of
        "title" ->
            pick locale "Faste ordrer" "Standing orders"

        "one" ->
            pick locale "Fast ordre" "Standing order"

        "new" ->
            pick locale "Ny fast ordre" "New standing order"

        "editTitle" ->
            pick locale "Endre fast ordre" "Change standing order"

        "none" ->
            pick locale "Ingen faste ordrer" "No standing orders"

        "noneBody" ->
            pick locale "En fast ordre blir til en ordre for hver dag i regelen, 14 dager fram." "A standing order becomes an order for each day of its rule, 14 days ahead."

        "next" ->
            pick locale "Neste" "Next"

        "noMore" ->
            pick locale "Ingen flere datoer. Lagre den på nytt for 26 nye uker." "No more dates. Save it again for 26 more weeks."

        "stopped" ->
            pick locale "Stoppet" "Stopped"

        "active" ->
            pick locale "Aktiv" "Active"

        "edit" ->
            pick locale "Endre" "Change"

        "stop" ->
            pick locale "Stopp" "Stop"

        "resume" ->
            pick locale "Start igjen" "Start again"

        "generate" ->
            pick locale "Opprett ordrene" "Make the orders"

        "address" ->
            pick locale "Leveres til" "Deliver to"

        "repeats" ->
            pick locale "Gjentas" "Repeats"

        "windowFrom" ->
            pick locale "Vindu fra" "Window from"

        "windowTo" ->
            pick locale "Vindu til" "Window to"

        "windowShort" ->
            pick locale "Vinduet må være minst 30 minutter." "The window must be at least 30 minutes."

        "weight" ->
            pick locale "Vekt" "Weight"

        "volume" ->
            pick locale "Volum" "Volume"

        "parcels" ->
            pick locale "Kolli" "Parcels"

        "price" ->
            pick locale "Pris per levering" "Price per delivery"

        "cooled" ->
            pick locale "Kjølevarer" "Chilled goods"

        "chooseRepeat" ->
            pick locale "Velg hvordan ordren gjentas." "Choose how the order repeats."

        "noDates" ->
            pick locale "Regelen gir ingen datoer de neste 26 ukene." "The rule gives no dates in the next 26 weeks."

        "saveHint" ->
            pick locale "Ordrene for de neste 14 dagene opprettes når du lagrer. Ordrer som alt finnes, endres ikke." "The orders of the next 14 days are made when you save. Orders that exist are not changed."

        "save" ->
            pick locale "Lagre" "Save"

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        other ->
            other
