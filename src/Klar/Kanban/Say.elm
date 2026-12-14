module Klar.Kanban.Say exposing (Names, announce, limitText, number, pick, readinessWord, reasonText, refusalText, saveStatus)

{-| The words of the board, in the application's language: what the polite
status region says, the state of a stage, the save counts and why a request failed.
-}

import Klar.Format as Format
import Klar.Kanban.Board exposing (findStage)
import Klar.Kanban.Types exposing (CardSave(..), Note(..), Readiness(..), Reason(..))
import Klar.Locale as Locale exposing (Locale)


{-| Every stage of the board with its key, title and number of cards.
-}
type alias Names =
    List { key : String, title : String, total : Int }


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


number : Locale -> Int -> String
number locale =
    Format.int locale


reasonText : Locale -> Reason -> String
reasonText loc problem =
    let
        pick_ en nb =
            Locale.pick loc { en = en, nb = nb }
    in
    case problem of
        InvalidBoard ->
            pick_ "Column and card ids must be unique. Moving is disabled." "Kolonne- og kort-ID-er må være unike. Flytting er deaktivert."

        BoardChanged ->
            pick_ "The board changed. Cancel this move and choose again." "Tavlen ble endret. Avbryt flyttingen og velg på nytt."

        ColumnFull ->
            pick_ "The destination has reached its work-in-progress limit." "Målet har nådd grensen for pågående arbeid."

        InvalidMove ->
            pick_ "The card or destination is no longer available." "Kortet eller målet er ikke lenger tilgjengelig."


{-| The application's reason (`validateMove`) for refusing the proposed place, as said
and shown: "Not allowed: Orders on hold cannot be shipped."
-}
refusalText : Locale -> String -> String
refusalText locale reason =
    pick locale "Not allowed: " "Ikke tillatt: " ++ reason


{-| The state of a column that is not ready, in a word or two (badges, options).
-}
readinessWord : Locale -> Readiness -> String
readinessWord locale ready =
    let
        pick_ =
            pick locale
    in
    case ready of
        Waiting ->
            pick_ "loading" "laster"

        Broken ->
            pick_ "not loaded" "ikke lastet"

        Busy ->
            pick_ "refreshing" "oppdateres"

        Old ->
            pick_ "old data" "gamle data"

        Ready ->
            ""


limitText : Locale -> Int -> String
limitText locale cap =
    pick locale "limit " "grense " ++ number locale cap


{-| The polite line that counts the cards' saves, empty when there is nothing to say.
-}
saveStatus : Locale -> List CardSave -> String
saveStatus locale found =
    let
        pick_ =
            pick locale

        number_ =
            number locale

        countOf wanted =
            List.length (List.filter wanted found)

        saving =
            countOf
                (\save ->
                    case save of
                        Saving ->
                            True

                        NotSaved f ->
                            -- A failed card sent again counts as saving.
                            f.retrying

                        Saved ->
                            False
                )

        failed =
            countOf
                (\save ->
                    case save of
                        NotSaved f ->
                            not f.retrying

                        _ ->
                            False
                )

        saved =
            if saving > 0 then
                0

            else
                countOf ((==) Saved)

        cardsWord n =
            if n == 1 then
                pick_ " card" " kort"

            else
                pick_ " cards" " kort"

        part n words =
            if n == 0 then
                Nothing

            else
                Just (words (number_ n ++ cardsWord n))

        parts =
            List.filterMap identity
                [ part saving (\n -> pick_ "Saving " "Lagrer " ++ n)
                , part failed (\n -> n ++ pick_ " not saved" " ikke lagret")
                , part saved (\n -> pick_ "Saved " "Lagret " ++ n)
                ]
    in
    if List.isEmpty parts then
        ""

    else
        String.join ". " parts ++ "."


{-| What the polite status region says after the last interaction.
-}
announce : Locale -> Names -> Note -> String
announce locale names note =
    let
        pick_ =
            pick locale

        number_ =
            number locale

        stageName key =
            names
                |> List.filter (\s -> s.key == key)
                |> List.head
                |> Maybe.map .title
                |> Maybe.withDefault (pick_ "Unavailable stage" "Utilgjengelig kolonne")

        place key at total =
            stageName key ++ pick_ ", position " ", plassering " ++ number_ at ++ pick_ " of " " av " ++ number_ total

        skippedText skipped unready =
            (if List.isEmpty skipped then
                ""

             else
                pick_ " Skipped full stages: " " Hoppet over fulle kolonner: " ++ String.join ", " (List.map stageName skipped) ++ "."
            )
                ++ (if List.isEmpty unready then
                        ""

                    else
                        pick_ " Skipped stages that are not ready: " " Hoppet over kolonner som ikke er klare: " ++ String.join ", " (List.map stageName unready) ++ "."
                   )

        -- Why a stage takes no cards now, after its name.
        unavailableText ready =
            case ready of
                Waiting ->
                    pick_ " is still loading. Cards cannot be moved there yet." " lastes fortsatt inn. Kort kan ikke flyttes dit ennå."

                Broken ->
                    pick_ " could not be loaded. Cards cannot be moved there." " kunne ikke lastes inn. Kort kan ikke flyttes dit."

                Busy ->
                    pick_ " is being refreshed. Cards cannot be moved there until it is done." " oppdateres. Kort kan ikke flyttes dit før det er ferdig."

                Old ->
                    pick_ " shows old data. Cards cannot be moved there until it is refreshed." " viser gamle data. Kort kan ikke flyttes dit før den er oppdatert."

                Ready ->
                    ""
    in
    case note of
        Quiet ->
            ""

        Picked session ->
            session.title
                ++ pick_ " selected for moving from " " er valgt for flytting fra "
                ++ place session.source (session.origin + 1) (findStage session.source session.snapshot |> Maybe.map (.cards >> List.length) |> Maybe.withDefault 1)
                ++ pick_ ". Arrow keys choose the stage and position, Enter confirms, Escape cancels." ". Piltastene velger kolonne og plassering, Enter bekrefter, Escape avbryter."

        Placed proposal ->
            pick_ "Proposed: " "Foreslått: "
                ++ place proposal.target proposal.at proposal.total
                ++ "."
                ++ skippedText proposal.skipped proposal.unready
                ++ (case proposal.over of
                        Just cap ->
                            pick_ " Over the work-in-progress limit of " " Over grensen for pågående arbeid på " ++ number_ cap ++ "."

                        Nothing ->
                            ""
                   )

        Submitted title destination at ->
            title ++ pick_ ": move requested to " ": flytting forespurt til " ++ stageName destination ++ pick_ ", position " ", plassering " ++ number_ at

        Returned title ->
            title ++ pick_ " stays where it was. Nothing was moved." " blir der det var. Ingenting ble flyttet."

        Cancelled session ->
            pick_ "Move cancelled. " "Flytting avbrutt. "
                ++ session.title
                ++ pick_ " stays in " " blir i "
                ++ place session.source (session.origin + 1) (findStage session.source session.snapshot |> Maybe.map (.cards >> List.length) |> Maybe.withDefault 1)
                ++ "."

        Full key ->
            stageName key ++ ": " ++ reasonText locale ColumnFull

        Unavailable key ready ->
            stageName key ++ unavailableText ready

        EndOfStages skipped unready ->
            pick_ "No available stage in that direction." "Ingen tilgjengelig kolonne i den retningen." ++ skippedText skipped unready

        Changed ->
            reasonText locale BoardChanged

        Refused reason plain ->
            -- A repeat ends in a no-break space: the text changes, so it is said again.
            refusalText locale reason
                ++ (if plain then
                        ""

                    else
                        "\u{00A0}"
                   )

        Revealed key drawn ->
            let
                total =
                    names
                        |> List.filter (\s -> s.key == key)
                        |> List.head
                        |> Maybe.map .total
                        |> Maybe.withDefault 0
            in
            pick_ "Showing " "Viser "
                ++ number_ (min drawn total)
                ++ pick_ " of " " av "
                ++ number_ total
                ++ pick_ " cards in " " kort i "
                ++ stageName key
                ++ "."
