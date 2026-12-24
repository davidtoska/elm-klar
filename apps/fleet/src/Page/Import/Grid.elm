module Page.Import.Grid exposing (State, attributes, changes, init, settle)

{-| The grid of the rows that have problems. Numbers and dates are typed columns; a text the
server could not read shows as an empty cell, and the problem quotes it.
-}

import Api.Import as Import exposing (Row)
import Context exposing (Context)
import Copy.Import as Words
import Dict
import Klar.DataGrid as Grid
import Klar.Date as Date
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Select as Select


type alias State =
    Grid.State Int


init : State
init =
    Grid.init "import-grid"


column : String -> Grid.ColumnId
column =
    Grid.columnId



-- KLAR GAP: a DataGrid column has no width, so a column with the problem texts is cut after two words; the
-- page writes them as a list above the grid instead.


attributes : Context -> List Row -> List (Grid.Attribute Int Row msg)
attributes ctx rows =
    let
        word =
            Words.word ctx.locale

        text name get set =
            Grid.text (column name) { header = word name, get = get, set = set }

        number name get set =
            Grid.number (column name) { header = word name, get = get >> Import.toNumber, set = Import.fromNumber >> set }

        date text_ =
            case String.split "." text_ of
                [ day, month, year ] ->
                    Date.fromIso (String.join "-" [ year, String.padLeft 2 '0' month, String.padLeft 2 '0' day ])

                _ ->
                    Date.fromIso text_
    in
    [ Grid.ariaLabel (word "problemRows")
    , Grid.settings ctx.settings
    , Grid.rowId Ids.int .line
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns
        [ Grid.text (column "line") { header = word "line", get = .line >> String.fromInt, set = \_ r -> r } |> Grid.readOnly
        , text "recipientName" .recipientName (\v r -> { r | recipientName = v })
        , text "recipientPhone" .recipientPhone (\v r -> { r | recipientPhone = v })
        , text "street" .street (\v r -> { r | street = v })
        , text "postalCode" .postalCode (\v r -> { r | postalCode = v })
        , Grid.date (column "dueOn") { header = word "dueOn", get = .dueOn >> date, set = \v r -> { r | dueOn = Maybe.map Date.toIso v |> Maybe.withDefault "" } }
        , text "windowFrom" .windowFrom (\v r -> { r | windowFrom = v })
        , text "windowTo" .windowTo (\v r -> { r | windowTo = v })
        , number "weight" .weight (\v r -> { r | weight = v })
        , number "volume" .volume (\v r -> { r | volume = v })
        , number "parcels" .parcels (\v r -> { r | parcels = v }) |> Grid.whole
        , Grid.choice Ids.string
            (column "cooled")
            { header = word "cooled"
            , options = [ Select.option "yes" (word "yes"), Select.option "no" (word "no") ]
            , get = .cooled >> cooled
            , set = \v r -> { r | cooled = Maybe.withDefault "" v }
            }
        , number "price" .price (\v r -> { r | price = v })
        , text "reference" .reference (\v r -> { r | reference = v })
        , text "instructions" .instructions (\v r -> { r | instructions = v })
        ]
    ]


cooled : String -> Maybe String
cooled text =
    if List.member (String.toLower text) [ "yes", "ja", "true", "1", "x", "y", "j" ] then
        Just "yes"

    else if List.member (String.toLower text) [ "no", "nei", "false", "0", "n" ] then
        Just "no"

    else
        Nothing


{-| The corrected rows, as they go to the server.
-}
changes : Context -> List Row -> State -> List Row
changes ctx rows state =
    Grid.changes (attributes ctx rows) state |> List.map .after


{-| New rows from the server: what was typed is theirs now, and each cell with a problem is marked.
-}
settle : Context -> List Row -> State -> State
settle ctx rows state =
    let
        all =
            attributes ctx rows
    in
    Grid.accept all state
        |> Grid.rejected all
            (List.concatMap
                (\row -> Dict.toList row.problems |> List.map (\( field, text ) -> { row = row, column = column field, problem = text }))
                rows
            )
