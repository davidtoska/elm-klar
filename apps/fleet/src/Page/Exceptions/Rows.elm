module Page.Exceptions.Rows exposing (acknowledged, nextAfter, open)

{-| What the exception queue asks of the rows it shows.
-}

import Api.Exceptions exposing (Row)
import Context exposing (Context)


{-| The open exceptions of the list the person may acknowledge: those that go together, and those of high severity,
which are read and acknowledged one at a time.
-}
open : Context -> List Row -> { low : List Row, high : List Row }
open ctx rows =
    let
        ( high, low ) =
            rows
                |> List.filter (\r -> r.status == "open" && Context.mayChange r.depotId ctx)
                |> List.partition (\r -> r.severity == "high")
    in
    { low = low, high = high }


{-| The rows after those of `low` are acknowledged.
-}
acknowledged : Context -> List Row -> List Row
acknowledged ctx rows =
    let
        done =
            List.map .id (open ctx rows).low
    in
    List.map
        (\r ->
            if List.member r.id done then
                { r | status = "acknowledged" }

            else
                r
        )
        rows


{-| The item after the one that leaves, or the one before it when it was the last.
-}
nextAfter : Int -> List Row -> Maybe Int
nextAfter gone rows =
    let
        index =
            List.indexedMap Tuple.pair rows |> List.filter (\( _, r ) -> r.id == gone) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0

        others =
            List.filter (\r -> r.id /= gone) rows
    in
    case List.drop index others of
        r :: _ ->
            Just r.id

        [] ->
            List.reverse others |> List.head |> Maybe.map .id
