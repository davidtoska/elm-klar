module Ui.SheetConflict exposing (Clash, Column, Sheet, actions, keepMine, open, resolve, takeTheirs)

{-| A sheet (`DataGrid`) whose save met rows somebody else had saved: calibration, bands and
the pay round. The rows of the server take the place of the old ones, so a cell the person did
not touch shows the new value and the next save carries the new version. What the person typed
stays. A cell both changed is marked with the new value, and the person types another value,
keeps the typed ones (`keepMine`) or takes the others (`takeTheirs`).
-}

import Context exposing (Context)
import Html exposing (Html)
import Klar.Button as Button
import Klar.DataGrid as Grid
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Ui


{-| `text` is the value as the cell takes it when it is typed.
-}
type alias Column row =
    { id : Grid.ColumnId, label : String, text : row -> String }


type alias Sheet row =
    { id : row -> Int, name : row -> String, columns : List (Column row) }


{-| A cell both changed, with the value it has now.
-}
type alias Clash =
    { id : Int, column : Grid.ColumnId, text : String }


{-| `before` are the attributes of the grid with the old rows, `after` with the rows of the server
written in, and `current` those rows.
-}
resolve :
    Locale
    -> Sheet row
    -> { before : List (Grid.Attribute Int row msg), after : List (Grid.Attribute Int row msg), current : List row }
    -> Grid.State Int
    -> { grid : Grid.State Int, clashes : List Clash, notice : String }
resolve locale sheet { before, after, current } grid =
    let
        t nb en =
            Locale.pick locale { nb = nb, en = en }

        shown value =
            if value == "" then
                t "tomt" "empty"

            else
                value

        pairs =
            Grid.changes before grid
                |> List.concatMap (\change -> current |> List.filter (\r -> sheet.id r == change.id) |> List.map (\now -> ( change, now )))

        -- what the other person changed, unless this one typed the same; the marked cells too, since a
        -- mark at the edge of the grid can be cut off
        news ( change, now ) =
            sheet.columns
                |> List.filter (\c -> c.text now /= c.text change.before && c.text now /= c.text change.after)
                |> List.map (\c -> sheet.name now ++ ": " ++ c.label ++ t " er nå " " is now " ++ shown (c.text now))

        clash ( change, now ) =
            sheet.columns
                |> List.filter
                    (\c ->
                        (c.text now /= c.text change.before)
                            && (c.text change.after /= c.text change.before)
                            && (c.text now /= c.text change.after)
                    )
                |> List.map (\c -> { clash = { id = change.id, column = c.id, text = c.text now }, label = c.label })

        clashes =
            List.concatMap clash pairs

        typed =
            Grid.changes after grid

        mark found =
            typed
                |> List.filter (\change -> change.id == found.clash.id)
                |> List.map
                    (\change ->
                        { row = change.after
                        , column = found.clash.column
                        , problem = t "Endret av noen andre. " "Changed by someone else. " ++ found.label ++ t " er nå " " is now " ++ shown found.clash.text ++ "."
                        }
                    )

        lines =
            List.concatMap news pairs

        more =
            List.length lines - 5

        listed =
            if List.isEmpty lines then
                []

            else
                [ t "Nytt i arket: " "New in the sheet: "
                    ++ String.join "; " (List.take 5 lines)
                    ++ (if more > 0 then
                            t " og " " and " ++ String.fromInt more ++ t " til" " more"

                        else
                            ""
                       )
                    ++ "."
                ]

        next =
            if not (List.isEmpty clashes) then
                [ t "Cellene dere begge har endret, er markert: skriv en annen verdi, eller velg hvilke verdier som skal gjelde." "The cells you both changed are marked: type another value, or choose whose values to use." ]

            else if List.isEmpty typed then
                []

            else
                [ t "Lagre på nytt for å lagre dine." "Save again to store yours." ]
    in
    { grid = Grid.rejected after (List.concatMap mark clashes) grid
    , clashes = List.map .clash clashes
    , notice =
        String.join " "
            (t "Noen rader er endret av andre. Ingenting ble lagret; det du har skrevet, er beholdt." "Some rows were changed by someone else. Nothing was saved; what you typed is kept."
                :: listed
                ++ next
            )
    }


{-| The clashes that still wait for an answer: a marked cell with another value typed is answered.
-}
open : List (Grid.Attribute Int row msg) -> Grid.State Int -> List Clash -> List Clash
open attributes grid clashes =
    if List.isEmpty clashes then
        []

    else
        let
            marked =
                Grid.problems attributes grid
        in
        List.filter (\c -> List.any (\p -> p.id == c.id && p.column == c.column) marked) clashes


{-| Take the marks away and leave what was typed. `rejected` answers for whole rows and skips a
column the grid does not have, so a row named with none of its own columns has no marks left.
-}
keepMine : (row -> Int) -> List row -> List (Grid.Attribute Int row msg) -> List Clash -> Grid.State Int -> Grid.State Int
keepMine toId rows attributes clashes grid =
    let
        answered =
            rows
                |> List.filter (\r -> List.any (\c -> c.id == toId r) clashes)
                |> List.map (\r -> { row = r, column = Grid.columnId "none", problem = "" })
    in
    Grid.rejected attributes answered grid


takeTheirs : List (Grid.Attribute Int row msg) -> List Clash -> Grid.State Int -> Grid.State Int
takeTheirs attributes clashes grid =
    Grid.setCells attributes clashes grid


{-| The two answers, under the message.
-}
actions : Context -> { keep : msg, take : msg } -> Html msg
actions ctx { keep, take } =
    Layout.row [ Layout.gap 2, Layout.wrap ]
        [ Button.view [ Button.secondary, Button.small, Button.id "sheet-keep-mine", Button.onClick keep, Button.settings ctx.settings ] (Ui.pick ctx "Behold mine verdier" "Keep my values")
        , Button.view [ Button.secondary, Button.small, Button.id "sheet-take-theirs", Button.onClick take, Button.settings ctx.settings ] (Ui.pick ctx "Bruk de nye verdiene" "Use the new values")
        ]
