module Copy.Proposal exposing (kilometres, was, word)

{-| The texts of the order proposal (`Ui.Proposal`) and of "Move stops" (`Ui.MoveStops`), in
Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Format as Format
import Klar.Locale exposing (Locale)


{-| Kilometres from tenths of a kilometre: 111.9 km.
-}
kilometres : Locale -> Int -> String
kilometres locale kmX10 =
    Format.decimal locale 1 (toFloat kmX10 / 10) ++ " km"


{-| The number a stop has now, beside its number in the proposal.
-}
was : Locale -> Int -> String
was locale seq =
    pick locale ("Nå nr. " ++ String.fromInt seq) ("Now no. " ++ String.fromInt seq)


word : Locale -> String -> String
word locale key =
    case key of
        "propose" ->
            pick locale "Foreslå rekkefølge" "Propose order"

        "proposeSave" ->
            pick locale "Lagre endringene før du ber om et forslag." "Save the changes before asking for a proposal."

        "proposeFew" ->
            pick locale "Ruten trenger minst to ventende stopp." "The route needs at least two pending stops."

        "proposalTitle" ->
            pick locale "Forslag til stopprekkefølge" "Proposed stop order"

        "accept" ->
            pick locale "Bruk forslaget" "Accept proposal"

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        "close" ->
            pick locale "Lukk" "Close"

        "current" ->
            pick locale "Nå" "Current"

        "proposed" ->
            pick locale "Forslag" "Proposed"

        "kilometres" ->
            pick locale "Kilometer" "Kilometres"

        "driving" ->
            pick locale "Kjøretid" "Driving time"

        "lateStops" ->
            pick locale "Forsinkede stopp" "Late stops"

        "endTime" ->
            pick locale "Tilbake i depot" "Back at the depot"

        "compareLabel" ->
            pick locale "Sammenlikning av nåværende og foreslått rute" "Comparison of the current and the proposed route"

        "newOrder" ->
            pick locale "Stoppene i foreslått rekkefølge" "The stops in the proposed order"

        "alreadyBest" ->
            pick locale "Rekkefølgen er allerede den beste vi finner. Ingenting å foreslå." "The order is already the best we find. Nothing to propose."

        "loading" ->
            pick locale "Beregner forslag ..." "Working out a proposal ..."

        "move" ->
            pick locale "Flytt stopp" "Move stops"

        "moveTitle" ->
            pick locale "Flytt stopp til en annen rute" "Move stops to another route"

        "target" ->
            pick locale "Til rute" "To route"

        "targetNone" ->
            pick locale "Velg rute" "Choose a route"

        "available" ->
            pick locale "Ventende stopp på denne ruten" "Pending stops of this route"

        "chosen" ->
            pick locale "Flyttes" "To move"

        "confirm" ->
            pick locale "Flytt" "Move"

        "moveNone" ->
            pick locale "Ingen andre ruter kan ta stopp denne dagen." "No other route of the day can take stops."

        "moveFew" ->
            pick locale "Ruten har ingen ventende stopp å flytte." "The route has no pending stops to move."

        "moveFailed" ->
            pick locale "Flyttingen ble avvist" "The move was refused"

        "moved" ->
            pick locale "Stoppene er flyttet." "The stops are moved."

        "from" ->
            pick locale "Fra" "From"

        "to" ->
            pick locale "Til" "To"

        "before" ->
            pick locale "Før" "Before"

        "after" ->
            pick locale "Etter" "After"

        "stopsCount" ->
            pick locale "Stopp" "Stops"

        "freeKg" ->
            pick locale "kg ledig" "kg free"

        other ->
            other
