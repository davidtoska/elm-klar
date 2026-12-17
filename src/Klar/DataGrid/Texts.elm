module Klar.DataGrid.Texts exposing (cellCount, headerOf, rowNameOf, saidText, saveProblemText, stepText, writeCount, writeText)

{-| The grid's own text: the status line and the save problems.
-}

import Klar.DataGrid.Clipboard exposing (copyLimit)
import Klar.DataGrid.Types exposing (Cell, Config, Said, Saying(..), Scope(..), Write(..))
import Klar.DataGrid.Values exposing (keyed, removeColumnId, shownOf)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote


{-| "Hammer: not saved. Something went wrong on our side. The server hit an internal
error ...": the row, then the problem's title and detail.
-}
saveProblemText : Config id row msg -> String -> row -> Remote.Problem -> String
saveProblemText config key row problem =
    let
        sentence words =
            if List.any (\end -> String.endsWith end words) [ ".", "!", "?" ] then
                words

            else
                words ++ "."
    in
    [ rowNameOf config key row ++ ":"
    , Locale.pick config.locale { en = "not saved.", nb = "ikke lagret." }
    , sentence (Remote.title config.locale problem)
    , Maybe.withDefault "" (Remote.detail config.locale problem)
    ]
        |> List.filter (\words -> words /= "" && words /= ".")
        |> String.join " "


{-| A row named for the user: the text of its first column, else its key.
-}
rowNameOf : Config id row msg -> String -> row -> String
rowNameOf config key row =
    case config.columns of
        firstColumn :: _ ->
            let
                shown =
                    shownOf config.locale firstColumn row
            in
            if shown == "" then
                key

            else
                shown

        [] ->
            key


{-| "Undone: Price of Hammer": the row is named by the text of its first column. A
trailing no-break space on every other announcement makes the same words new to a
screen reader.
-}
saidText : Config id row msg -> Maybe Said -> String
saidText config said =
    case said of
        Nothing ->
            ""

        Just { what, flip } ->
            (case what of
                SaidStep step ->
                    stepText config step

                SaidWrite how counts ->
                    writeText config.locale how counts

                SaidCopy count ->
                    Locale.pick config.locale { en = "Copied ", nb = "Kopierte " } ++ cellCount config.locale count

                SaidTooMany count ->
                    let
                        limit =
                            String.fromInt copyLimit
                    in
                    Locale.pick config.locale
                        { en = "Nothing copied: " ++ String.fromInt count ++ " cells are more than the limit of " ++ limit
                        , nb = "Ingenting kopiert: " ++ String.fromInt count ++ " celler er mer enn grensen på " ++ limit
                        }

                SaidReadOnly column ->
                    if column == removeColumnId then
                        -- a key that would edit the cell of a Remove button (`onRemove`)
                        Locale.pick config.locale { en = "Enter removes the row", nb = "Enter fjerner raden" }

                    else
                        headerOf config column ++ Locale.pick config.locale { en = " is read-only", nb = " er skrivebeskyttet" }

                SaidSelected count ->
                    cellCount config.locale count ++ Locale.pick config.locale { en = " selected", nb = " valgt" }
            )
                ++ "."
                ++ (if flip then
                        "\u{00A0}"

                    else
                        " "
                   )


{-| "3 cells", "1 celle": the number and the word.
-}
cellCount : Locale -> Int -> String
cellCount locale count =
    String.fromInt count
        ++ Locale.pick locale
            { en =
                if count == 1 then
                    " cell"

                else
                    " cells"
            , nb =
                if count == 1 then
                    " celle"

                else
                    " celler"
            }


{-| "Pasted 6 cells", or "Pasted 4 of 6 cells" when some were read-only or beyond the
grid; a cut copies every cell and empties the editable ones. When no cell could change
(every cell of the block inside the grid is read-only: the first one always is inside),
it says so.
-}
writeText : Locale -> Write -> { done : Int, total : Int } -> String
writeText locale how { done, total } =
    let
        all =
            done == total

        n =
            String.fromInt done

        readOnlyText =
            if total == 1 then
                Locale.pick locale { en = "Nothing changed: the cell is read-only", nb = "Ingenting ble endret: cellen er skrivebeskyttet" }

            else
                Locale.pick locale { en = "Nothing changed: the cells are read-only", nb = "Ingenting ble endret: cellene er skrivebeskyttet" }
    in
    case ( how, done ) of
        ( Cut, 0 ) ->
            Locale.pick locale { en = "Copied ", nb = "Kopierte " } ++ cellCount locale total ++ ". " ++ readOnlyText

        ( _, 0 ) ->
            readOnlyText

        _ ->
            writeCount locale how { total = total, all = all, n = n }


writeCount : Locale -> Write -> { total : Int, all : Bool, n : String } -> String
writeCount locale how { total, all, n } =
    case how of
        Paste ->
            if all then
                Locale.pick locale { en = "Pasted ", nb = "Limte inn " } ++ cellCount locale total

            else
                Locale.pick locale { en = "Pasted " ++ n ++ " of ", nb = "Limte inn " ++ n ++ " av " } ++ cellCount locale total

        Cut ->
            if all then
                Locale.pick locale { en = "Cut ", nb = "Klippet ut " } ++ cellCount locale total

            else
                Locale.pick locale { en = "Copied ", nb = "Kopierte " }
                    ++ cellCount locale total
                    ++ Locale.pick locale { en = ", emptied " ++ n, nb = ", tømte " ++ n }

        Clear ->
            if all then
                Locale.pick locale { en = "Emptied ", nb = "Tømte " } ++ cellCount locale total

            else
                Locale.pick locale { en = "Emptied " ++ n ++ " of ", nb = "Tømte " ++ n ++ " av " } ++ cellCount locale total

        Fill ->
            if all then
                Locale.pick locale { en = "Filled ", nb = "Fylte ut " } ++ cellCount locale total

            else
                Locale.pick locale { en = "Filled " ++ n ++ " of ", nb = "Fylte ut " ++ n ++ " av " } ++ cellCount locale total

        Set ->
            if all then
                Locale.pick locale { en = "Changed ", nb = "Endret " } ++ cellCount locale total

            else
                Locale.pick locale { en = "Changed " ++ n ++ " of ", nb = "Endret " ++ n ++ " av " } ++ cellCount locale total


{-| "Undone: Price of Hammer", "Redone: paste of 6 cells".
-}
stepText : Config id row msg -> { undone : Bool, cell : Cell, scope : Scope } -> String
stepText config { undone, cell, scope } =
    let
        header =
            headerOf config cell.column

        rowName =
            case List.filter (\( k, _ ) -> k == cell.row) (keyed config) of
                ( _, row ) :: _ ->
                    rowNameOf config cell.row row

                [] ->
                    cell.row

        what =
            case scope of
                WholeRow ->
                    Locale.pick config.locale { en = "revert of ", nb = "tilbakestilling av " } ++ rowName

                OneCell ->
                    header ++ Locale.pick config.locale { en = " of ", nb = " i " } ++ rowName

                Cells Paste count ->
                    Locale.pick config.locale { en = "paste of ", nb = "innliming av " } ++ cellCount config.locale count

                Cells Cut count ->
                    Locale.pick config.locale { en = "cut of ", nb = "utklipp av " } ++ cellCount config.locale count

                Cells Clear count ->
                    Locale.pick config.locale { en = "emptying of ", nb = "tømming av " } ++ cellCount config.locale count

                Cells Fill count ->
                    Locale.pick config.locale { en = "fill of ", nb = "utfylling av " } ++ cellCount config.locale count

                Cells Set count ->
                    Locale.pick config.locale { en = "change of ", nb = "endring av " } ++ cellCount config.locale count
    in
    (if undone then
        Locale.pick config.locale { en = "Undone: ", nb = "Angret: " }

     else
        Locale.pick config.locale { en = "Redone: ", nb = "Gjort om igjen: " }
    )
        ++ what


{-| The header of a column, by its id (the id itself when the column is gone).
-}
headerOf : Config id row msg -> String -> String
headerOf config column =
    config.columns
        |> List.filterMap
            (\c ->
                if c.id == column then
                    Just c.header

                else
                    Nothing
            )
        |> List.head
        |> Maybe.withDefault column
