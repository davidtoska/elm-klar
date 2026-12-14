module Klar.DataGrid.Layout exposing (bodyLayout, boxPx, chunkRows, first, indexFrom, indexOf, pageSize, room, rowPx, spacer)

{-| The sizes of a `virtual` grid and the rows drawn around the focused one.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.DataGrid.Chunks as Chunks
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
