module Klar.DataGrid.Clipboard exposing (boxText, cellTsv, clearing, clipping, copyLimit, pasting, proxyInput, rangeTsv, writeAt, writesOf)

{-| Copy, cut, paste and clear: the range as tab-separated text and the blocks of cells written.
-}

import Array
import Json.Decode as Decode exposing (Decoder)
import Klar.DataGrid.Selection exposing (columnAt, rangeSize, targetCells)
import Klar.DataGrid.Types exposing (Action(..), Config, Env, Range, StateData, Write(..), Writes)
import Klar.DataGrid.Values exposing (draftOf, keyed, shownOf, typedFor)
import Klar.Internal.Tsv as Tsv


{-| The cells of the range as a spreadsheet puts them on the clipboard: each cell's text as
it is shown (typed, else the row's own), tab-separated (`Klar.Internal.Tsv`).
-}
rangeTsv : Config id row msg -> StateData -> Range -> String
rangeTsv config s r =
    let
        cols =
            -- the column of Remove buttons (`onRemove`) has nothing to copy
            config.columns |> List.drop r.start |> List.take (r.end - r.start + 1) |> List.filter (\c -> not c.removes)
    in
    keyed config
        |> List.drop r.top
        |> List.take (r.bottom - r.top + 1)
        |> List.map
            (\( key, row ) ->
                List.map
                    (\c ->
                        if c.live then
                            -- a `computed` column: the row as it is being edited
                            shownOf config.locale c (draftOf config s key row)

                        else
                            typedFor c key row s.typed |> Maybe.withDefault (shownOf config.locale c row)
                    )
                    cols
            )
        |> Tsv.toTsv


{-| The text of one cell for the clipboard: as it is, unless it holds a tab or a line
break, which would make it several cells (then it is quoted as a spreadsheet does).
-}
cellTsv : String -> String
cellTsv shown =
    if String.any (\ch -> ch == '\t' || ch == '\n' || ch == '\u{000D}') shown then
        Tsv.toTsv [ [ shown ] ]

    else
        shown


{-| A text for the cell at a row and a column index: nothing for a read-only cell or one
beyond the grid; no typed text when it is the row's own.
-}
writeAt : Env msg -> Int -> Int -> String -> Maybe { row : String, column : String, text : Maybe String }
writeAt env r c pasted =
    let
        -- every cell edits in a one-line text box: a quoted field with line breaks (a
        -- spreadsheet cell of several lines) becomes one line, its breaks spaces
        value =
            if String.any (\ch -> ch == '\n' || ch == '\u{000D}') pasted then
                pasted |> String.replace "\u{000D}\n" " " |> String.replace "\u{000D}" " " |> String.replace "\n" " "

            else
                pasted
    in
    if env.editable r c then
        Maybe.map2
            (\key column ->
                { row = key
                , column = column
                , text =
                    if value == env.ownAt r c then
                        Nothing

                    else
                        Just value
                }
            )
            (Array.get r env.keys)
            (Array.get c env.columnIds)

    else
        Nothing


{-| The block of writes for these cells and texts, and the cell the block starts at.
-}
writesOf : Env msg -> ( Int, Int ) -> List ( ( Int, Int ), String ) -> Writes
writesOf env ( top, left ) cells =
    let
        written =
            List.filterMap (\( ( r, c ), value ) -> writeAt env r c value) cells
    in
    { cells = written

    -- a `serverChoice` cell keeps the option its text names now (worked out when the key
    -- or the clipboard event comes, never on a view)
    , pins = List.filterMap (\w -> w.text |> Maybe.andThen (env.pinOf w.row w.column)) written
    , at = { row = Array.get top env.keys |> Maybe.withDefault "", column = columnAt left env }
    , done = List.length written
    , total = List.length cells
    }


{-| Empty the range (or the cell): Delete and Backspace on a range, and a cut.
-}
clearing : Env msg -> Int -> Int -> Writes
clearing env ri ci =
    let
        cells =
            targetCells env ri ci
    in
    writesOf env (List.head cells |> Maybe.withDefault ( ri, ci )) (List.map (\cell -> ( cell, "" )) cells)


{-| A pasted text, read as tab-separated rows, written from the top left cell of the range
(else from the cell). One value pasted on a range fills the range. Cells beyond the last
row or column and read-only cells are skipped (not shifted: the columns stay aligned), and
counted in `total`. `Nothing` for an empty text.
-}
pasting : Env msg -> Int -> Int -> String -> Maybe Writes
pasting env ri ci pasted =
    let
        block =
            Tsv.parseTsv pasted

        origin =
            case env.range of
                Just r ->
                    ( r.top, r.start )

                Nothing ->
                    ( ri, ci )

        ( top, left ) =
            origin
    in
    case ( block, env.range ) of
        ( [], _ ) ->
            Nothing

        ( [ [ single ] ], Just _ ) ->
            Just (writesOf env origin (List.map (\cell -> ( cell, single )) (targetCells env ri ci)))

        _ ->
            Just
                (writesOf env
                    origin
                    (List.concat (List.indexedMap (\i fields -> List.indexedMap (\j value -> ( ( top + i, left + j ), value )) fields) block))
                )


{-| The most cells a copy or cut takes (a range over it is refused, and the status line
says so): the text of 100 000 cells is a few megabytes, built in one go when the copy
comes.
-}
copyLimit : Int
copyLimit =
    100000


{-| A text as the box holds it: a text box keeps its line breaks as \\n, and any other
value would differ from the box's own on every view and be set again (losing the
selection).
-}
boxText : String -> String
boxText raw =
    if String.any (\ch -> ch == '\u{000D}') raw then
        raw |> String.replace "\u{000D}\n" "\n" |> String.replace "\u{000D}" "\n"

    else
        raw


{-| Put the text of the range in the box just before a copy or a cut (see `viewProxy`):
propagation is stopped, so Elm draws the box at once, before the browser copies. It sends
nothing without a range (the box already holds the cell), for a range over `copyLimit`
(the `copy` event refuses it) or when the box already holds the range.
-}
clipping : Env msg -> Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool }
clipping env =
    case ( env.range, env.state.clip ) of
        ( Just r, Nothing ) ->
            if rangeSize env r > copyLimit then
                Decode.fail "too many cells to copy"

            else if rangeSize env r == 0 then
                Decode.fail "only Remove buttons: nothing to copy"

            else
                Decode.lazy (\_ -> Decode.succeed { message = env.toMsg (Copying (boxText (env.rangeText r))), stopPropagation = True, preventDefault = False })

        _ ->
            Decode.fail "the box holds what a copy takes"


{-| The `input` event of the clipboard box: a paste is written into the cells; a text
typed without a key the grid saw (`insertText`) starts editing; the `input` events of a
composition are left alone (`compositionend` decides); anything else that changed the
box is put back. A browser that gives no `inputType` pastes.
-}
proxyInput : Env msg -> Int -> Int -> (String -> msg) -> Decoder msg
proxyInput env ri ci startWith =
    Decode.map3 (\kind data composing -> { kind = kind, data = data, composing = composing })
        (Decode.oneOf [ Decode.field "inputType" Decode.string, Decode.succeed "insertFromPaste" ])
        (Decode.oneOf [ Decode.field "data" (Decode.nullable Decode.string) |> Decode.map (Maybe.withDefault ""), Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "isComposing" Decode.bool, Decode.succeed False ])
        |> Decode.andThen
            (\event ->
                if event.composing || String.contains "Composition" event.kind then
                    Decode.fail "a composition: compositionend starts the edit"

                else if event.kind == "insertFromPaste" then
                    Decode.at [ "target", "value" ] Decode.string
                        |> Decode.map
                            (\pasted ->
                                case pasting env ri ci pasted of
                                    Just writes ->
                                        env.toMsg (Wrote Paste writes)

                                    Nothing ->
                                        env.toMsg Restored
                            )

                else if event.kind == "insertText" && event.data /= "" then
                    Decode.succeed (startWith event.data)

                else
                    Decode.succeed (env.toMsg Restored)
            )
