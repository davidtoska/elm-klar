module Klar.Chart.Buckets exposing (bucketOf, chunks, count, on, representatives, thin, threshold)

{-| Large series: min-max buckets for drawing a long line, and one representative
point per bucket for the slots and the keyboard.

A line of more than `threshold` categories is drawn from `count` buckets of
neighbouring categories (by their place along the axis). Every run of the line keeps
its first and its last point and, in each bucket, its lowest and its highest point in
axis order, so a peak or a dip is never lost and a gap in the data stays a gap. The
slots (hover, tooltip, keyboard) are one per bucket; each stands for one real point
(`representatives`), so a tooltip and `onSelect` always name a raw category. Every
other figure of the chart (the value axis, the trend note, the data table, the
accessible name's count) is computed from the raw data, never from the buckets.

All of it is O(n) and pure; with `threshold` categories or fewer nothing changes.

-}


{-| Above this many categories a line is bucketed.
-}
threshold : Int
threshold =
    1000


{-| The number of buckets of a bucketed line.
-}
count : Int
count =
    500


{-| Whether a line of `n` categories is bucketed.
-}
on : Int -> Bool
on n =
    n > threshold


{-| The bucket of the category at `place` (0 to n - 1 along the axis) among `n`. With
`n >= count` every bucket from 0 to `count - 1` holds at least one category.
-}
bucketOf : Int -> Int -> Int
bucketOf n place =
    if n <= 0 then
        0

    else
        clamp 0 (count - 1) (floor (toFloat place * toFloat count / toFloat n))


{-| The indices of `order` (the categories in axis order) grouped by bucket, in order.
-}
chunks : List Int -> List (List Int)
chunks order =
    let
        n =
            List.length order

        step i ( place, current, done ) =
            let
                b =
                    bucketOf n place
            in
            case current of
                Just ( cb, members ) ->
                    if cb == b then
                        ( place + 1, Just ( cb, i :: members ), done )

                    else
                        ( place + 1, Just ( b, [ i ] ), List.reverse members :: done )

                Nothing ->
                    ( place + 1, Just ( b, [ i ] ), done )

        ( _, last, all ) =
            List.foldl step ( 0, Nothing, [] ) order
    in
    List.reverse
        (case last of
            Just ( _, members ) ->
                List.reverse members :: all

            Nothing ->
                all
        )


{-| One category per bucket: the one the bucket's slot stands for. The first bucket
stands for the first category and the last bucket for the last (so the keyboard
reaches both ends); any other bucket for the point whose `value` is farthest from the
bucket's mean (a peak or a dip; the first of equal ones), or its first category when
no point of it has a value.
-}
representatives : (Int -> Maybe Float) -> List (List Int) -> List Int
representatives value buckets =
    let
        total =
            List.length buckets

        pick b members =
            if b == 0 then
                List.head members

            else if b == total - 1 then
                List.head (List.reverse members)

            else
                farthest value members
    in
    List.indexedMap pick buckets |> List.filterMap identity


farthest : (Int -> Maybe Float) -> List Int -> Maybe Int
farthest value members =
    let
        known =
            List.filterMap (\i -> Maybe.map (\v -> ( i, v )) (value i)) members

        mean =
            List.sum (List.map Tuple.second known) / toFloat (max 1 (List.length known))
    in
    case known of
        [] ->
            List.head members

        _ ->
            List.foldl
                (\( i, v ) found ->
                    case found of
                        Just ( _, best ) ->
                            if abs (v - mean) > best then
                                Just ( i, abs (v - mean) )

                            else
                                found

                        Nothing ->
                            Just ( i, abs (v - mean) )
                )
                Nothing
                known
                |> Maybe.map Tuple.first


{-| A run of a line (points in axis order) reduced to its first and last point and the
lowest and highest point of each bucket, still in axis order. `bucket` gives the bucket
of a point's index.
-}
thin : (Int -> Int) -> List ( Int, Float ) -> List ( Int, Float )
thin bucket run =
    case run of
        [] ->
            []

        first :: _ ->
            let
                last =
                    List.foldl (\p _ -> p) first run

                kept =
                    List.concatMap extremes (groups bucket run)
            in
            dropRepeats (first :: kept ++ [ last ])


groups : (Int -> Int) -> List ( Int, Float ) -> List (List ( Int, Float ))
groups bucket run =
    let
        step (( i, _ ) as point) ( current, done ) =
            case current of
                Just ( b, members ) ->
                    if bucket i == b then
                        ( Just ( b, point :: members ), done )

                    else
                        ( Just ( bucket i, [ point ] ), List.reverse members :: done )

                Nothing ->
                    ( Just ( bucket i, [ point ] ), done )

        ( last, all ) =
            List.foldl step ( Nothing, [] ) run
    in
    List.reverse
        (case last of
            Just ( _, members ) ->
                List.reverse members :: all

            Nothing ->
                all
        )


{-| The lowest and the highest point of a group, in their order (one when they are
the same point). The first of equal values wins.
-}
extremes : List ( Int, Float ) -> List ( Int, Float )
extremes group =
    case group of
        [] ->
            []

        p :: rest ->
            let
                ( low, high ) =
                    List.foldl
                        (\(( _, v ) as q) ( lo, hi ) ->
                            ( if v < Tuple.second lo then
                                q

                              else
                                lo
                            , if v > Tuple.second hi then
                                q

                              else
                                hi
                            )
                        )
                        ( p, p )
                        rest
            in
            if Tuple.first low == Tuple.first high then
                [ low ]

            else if position low group < position high group then
                [ low, high ]

            else
                [ high, low ]


position : ( Int, Float ) -> List ( Int, Float ) -> Int
position ( i, _ ) group =
    let
        go k list =
            case list of
                ( j, _ ) :: rest ->
                    if j == i then
                        k

                    else
                        go (k + 1) rest

                [] ->
                    k
    in
    go 0 group


dropRepeats : List ( Int, Float ) -> List ( Int, Float )
dropRepeats points =
    List.foldr
        (\p acc ->
            case acc of
                q :: _ ->
                    if Tuple.first p == Tuple.first q then
                        acc

                    else
                        p :: acc

                [] ->
                    [ p ]
        )
        []
        points
