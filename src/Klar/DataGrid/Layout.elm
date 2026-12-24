module Klar.DataGrid.Layout exposing (bodyLayout, boxPx, chunkRows, columnTracks, first, indexFrom, indexOf, pageSize, pinOffsets, pinsWidth, room, rowPx, spacer)

{-| The sizes of a `virtual` grid, the rows drawn around the focused one and the
widths of the columns.
-}

import Array exposing (Array)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.DataGrid.Chunks as Chunks
import Klar.DataGrid.Types exposing (ColumnData, Config)
import Klar.Internal as Internal
import Klar.Internal.Window as Window


pageSize : Int
pageSize =
    10


{-| The height of a row of a `virtual` grid in pixels (`--klar-row`), and of its box
(30rem, the header included).
-}
rowPx : Int
rowPx =
    36


boxPx : Int
boxPx =
    480


{-| The room of the rows that are not drawn, above or below the drawn ones.
-}
spacer : String -> Int -> ( String, Html msg )
spacer name height =
    ( "spacer-" ++ name
    , if height > 0 then
        room height

      else
        Html.text ""
    )


room : Int -> Html msg
room height =
    Html.div [ Internal.cls [ "klar-data-grid__spacer" ], Attr.attribute "aria-hidden" "true", Attr.style "height" (String.fromInt height ++ "px") ] []


{-| The rows to draw, in keyed chunks (`Klar.DataGrid.Chunks`): the window, and the row
of the Tab stop (the focused cell, or the one being edited), which is drawn also when it
is scrolled out of the window: its cell keeps the focus and its text box, and Tab comes
back to it.
-}
bodyLayout : Window.Window -> Maybe ( String, String ) -> List String -> Int -> Chunks.Layout
bodyLayout drawn stop keys rowCount =
    Chunks.layout
        { chunk = chunkRows
        , count = rowCount
        , first = drawn.first
        , end = drawn.end
        , stop =
            stop
                |> Maybe.map (\( key, _ ) -> indexOf key keys)
                |> Maybe.andThen
                    (\index ->
                        if index >= 0 then
                            Just index

                        else
                            Nothing
                    )
        }


{-| The rows in a chunk of the body; the window of a `virtual` grid moves this many rows
at a time.
-}
chunkRows : Int
chunkRows =
    16


indexOf : String -> List String -> Int
indexOf key list =
    indexFrom 0 key list


indexFrom : Int -> String -> List String -> Int
indexFrom n key list =
    case list of
        [] ->
            -1

        k :: rest ->
            if k == key then
                n

            else
                indexFrom (n + 1) key rest


first : List String -> List String -> Maybe ( String, String )
first keys columnIds =
    Maybe.map2 Tuple.pair (List.head keys) (List.head columnIds)


{-| The columns of every row as `grid-template-columns`, "" when they all share the
width (the stylesheet's own rule). Each row is a grid of its own, so every track is a
length that does not depend on the row's content: a `width` in pixels, 12rem for a
`pinned` column without one, the narrow column of Remove buttons (`onRemove`), and
equal parts of at least 8rem for the others. When every column of data has a width, the
last one takes the room left over.
-}
columnTracks : Config id row msg -> Int -> String
columnTracks config pins =
    let
        isFree ci c =
            c.width == Nothing && ci >= pins && not c.removes

        data =
            List.length (List.filter (\c -> not c.removes) config.columns)

        noneFree =
            not (List.any identity (List.indexedMap isFree config.columns))

        track ci c =
            if c.removes then
                "var(--klar-data-grid-remove-w)"

            else if noneFree && ci == data - 1 then
                "minmax(" ++ fixedWidth config c ++ ",1fr)"

            else if isFree ci c then
                "minmax(8rem,1fr)"

            else
                fixedWidth config c
    in
    if pins == 0 && not (List.any (\c -> c.width /= Nothing || c.removes) config.columns) then
        ""

    else
        String.join " " (List.indexedMap track config.columns)


{-| How far from the start each of the first `pins` columns sticks: the widths of the
ones before it.
-}
pinOffsets : Config id row msg -> Int -> Array String
pinOffsets config pins =
    List.range 0 (pins - 1)
        |> List.map (pinsWidth config)
        |> Array.fromList


{-| The width of the first `count` columns together.
-}
pinsWidth : Config id row msg -> Int -> String
pinsWidth config count =
    case List.map (fixedWidth config) (List.take count config.columns) of
        [] ->
            "0px"

        [ one ] ->
            one

        several ->
            "calc(" ++ String.join " + " several ++ ")"


fixedWidth : Config id row msg -> ColumnData row -> String
fixedWidth config c =
    case c.width of
        Just pixels ->
            Internal.px (max pixels (headerNeed config.virtual c))

        Nothing ->
            "12rem"


{-| A generous estimate, in pixels, of what a header needs so that no word of it is cut:
its longest word (a header wraps between words), the whole of it in a `virtual` grid
(rows of one line), with the lock of a read-only column and the cell's padding.
-}
headerNeed : Bool -> ColumnData row -> Int
headerNeed oneLine c =
    let
        lock =
            if c.editable then
                0

            else
                20

        text value =
            ceiling (toFloat (String.length value) * 7.6)
    in
    if String.trim c.header == "" then
        24

    else if oneLine then
        24 + text c.header + lock

    else
        case List.reverse (String.words c.header) of
            last :: before ->
                24 + List.foldl (\word most -> max (text word) most) (text last + lock) before

            [] ->
                24
