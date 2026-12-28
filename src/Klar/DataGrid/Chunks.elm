module Klar.DataGrid.Chunks exposing (Chunk, Layout, layout)

{-| How the body of a `DataGrid` is laid out in keyed chunks of rows, so that scrolling
never takes a row that stays drawn out of the page (a row taken out and put back loses
the focus of its cell, and the text box of an edit).

Elm's keyed diff looks one child ahead: it keeps the children that stay when one child
is added or removed at a place, but when two or more go at once it takes every child
after them out and puts them back. So:

  - the rows are grouped in chunks of `chunk` rows (the window of drawn rows moves a
    chunk at a time), keyed by the chunk's number, so a move of the window is one chunk
    removed and one added;
  - the chunk of the Tab stop's row (the focused cell) has a place of its own between
    the chunks above it and the chunks below it (each a keyed list), and the spacers
    have fixed keys, so however far the window moves the stop's chunk is never moved;
  - when the stop's row is outside the window its chunk is still drawn, with only that
    row in it and an empty room of a row's height for each of the others (keyed by
    their rows too), so when the window reaches it again the rows fill the chunk in place.

-}


{-| A chunk: its number, and its rows (counted from 0) with whether each is drawn (else
only its room is).
-}
type alias Chunk =
    { number : Int
    , rows : List ( Int, Bool )
    }


{-| The body, in order: the room of `top` rows, the chunks `above` the stop's chunk, the
room of `gapAbove` rows, the `stop` chunk, the room of `gapBelow` rows, the chunks
`below`, and the room of `end` rows. Without a stop every chunk is `below`.
-}
type alias Layout =
    { top : Int
    , above : List Chunk
    , gapAbove : Int
    , stop : Maybe Chunk
    , gapBelow : Int
    , below : List Chunk
    , end : Int
    }


{-| Lay out `count` rows of which those from `first` up to (not including) `end` are drawn,
and the row `stop` (the Tab stop's row) wherever it is.
-}
layout : { chunk : Int, count : Int, first : Int, end : Int, stop : Maybe Int } -> Layout
layout config =
    let
        size =
            max 1 config.chunk

        count =
            max 0 config.count

        first =
            clamp 0 count config.first

        end =
            clamp first count config.end

        stop =
            config.stop
                |> Maybe.andThen
                    (\i ->
                        if i >= 0 && i < count then
                            Just i

                        else
                            Nothing
                    )

        stopChunk =
            Maybe.map (\i -> i // size) stop

        windowChunks =
            if end > first then
                List.range (first // size) ((end - 1) // size)

            else
                []

        numbers =
            (windowChunks ++ (stopChunk |> Maybe.map List.singleton |> Maybe.withDefault []))
                |> List.sort
                |> dedupe

        isDrawn i =
            (i >= first && i < end) || stop == Just i

        chunkOf n =
            { number = n
            , rows = List.map (\i -> ( i, isDrawn i )) (List.range (n * size) (chunkEnd n - 1))
            }

        chunkEnd n =
            min count (n * size + size)

        ( above, below ) =
            case stopChunk of
                Just sc ->
                    ( List.filter (\n -> n < sc) numbers, List.filter (\n -> n > sc) numbers )

                Nothing ->
                    ( [], numbers )

        lastOf list =
            List.head (List.reverse list)
    in
    { top = List.head numbers |> Maybe.map (\n -> n * size) |> Maybe.withDefault count
    , above = List.map chunkOf above
    , gapAbove =
        case ( lastOf above, stopChunk ) of
            ( Just a, Just sc ) ->
                sc * size - chunkEnd a

            _ ->
                0
    , stop = Maybe.map chunkOf stopChunk
    , gapBelow =
        case ( stopChunk, List.head below ) of
            ( Just sc, Just b ) ->
                b * size - chunkEnd sc

            _ ->
                0
    , below = List.map chunkOf below
    , end =
        case lastOf numbers of
            Just n ->
                count - chunkEnd n

            Nothing ->
                0
    }


dedupe : List Int -> List Int
dedupe list =
    case list of
        a :: b :: rest ->
            if a == b then
                dedupe (b :: rest)

            else
                a :: dedupe (b :: rest)

        _ ->
            list
