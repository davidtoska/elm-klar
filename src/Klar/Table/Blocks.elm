module Klar.Table.Blocks exposing
    ( Blocks
    , Request
    , Slot(..)
    , blockSize
    , blocksTouching
    , empty
    , estimateCount
    , maxInFlight
    , maxKept
    , received
    , requests
    , reset
    , retry
    , slotAt
    , total
    )

{-| The bookkeeping of a server table that scrolls over more rows than it can hold
(T416, design in `.autobuild/T416-survey.md`): the rows come in blocks of a fixed
size, asked for as the user scrolls to them.

Pure: the table works out which rows are drawn and the key of its query (search,
sort, filters), and this module says which blocks to ask for, takes the answers
(dropping an answer to a request that is no longer wanted), learns the total, and
forgets the blocks furthest from the rows in view.

A block is asked (with a ticket), loaded or failed; a block that is not in the
dictionary is missing. Every request gets a new ticket, and an answer is taken only
when its block is still asked with that ticket: after a reset, a retry, a purge or a
second answer it changes nothing.

-}

import Array exposing (Array)
import Dict exposing (Dict)
import Klar.Remote as Remote



-- TYPES


{-| The blocks of one query.
-}
type Blocks row
    = Blocks (Data row)


type alias Data row =
    { size : Int
    , queryKey : Maybe String
    , total : Maybe Int
    , blocks : Dict Int (Status row)
    , nextTicket : Int
    }


type Status row
    = Asked Int
    | Loaded (Array row)
    | Failed Remote.Problem


{-| A block to ask the server for: its first row (from 0), how many rows, and the
ticket the answer is taken with.
-}
type alias Request =
    { offset : Int
    , limit : Int
    , ticket : Int
    }


{-| What is at a row position: a row, a row still to come (asked or not), or a row of
a block that failed (with the first and the last row of that block, from 0).
-}
type Slot row
    = Present row
    | Missing
    | Failing { problem : Remote.Problem, first : Int, last : Int }


{-| At most this many blocks are asked at a time; the others wait for an answer.
-}
maxInFlight : Int
maxInFlight =
    3


{-| At most this many blocks are kept; the ones furthest from the rows in view go.
-}
maxKept : Int
maxKept =
    30


{-| No blocks yet, with this block size (kept from 10 to 500; 100 is advised).
-}
empty : { blockSize : Int } -> Blocks row
empty config =
    Blocks
        { size = clamp 10 500 config.blockSize
        , queryKey = Nothing
        , total = Nothing
        , blocks = Dict.empty
        , nextTicket = 1
        }


{-| The number of rows in a block.
-}
blockSize : Blocks row -> Int
blockSize (Blocks b) =
    b.size


{-| The number of rows of the query, once it is known: the server said it, or a block
came back shorter than asked.
-}
total : Blocks row -> Maybe Int
total (Blocks b) =
    b.total


{-| How many rows to make room for: the total when it is known, else one block more
than the highest block asked or loaded (so there is always room to scroll to the
next one).
-}
estimateCount : Blocks row -> Int
estimateCount (Blocks b) =
    case b.total of
        Just n ->
            n

        Nothing ->
            case List.maximum (Dict.keys b.blocks) of
                Just highest ->
                    (highest + 2) * b.size

                Nothing ->
                    b.size


{-| The blocks that hold any of the rows from `first` up to, not including, `end`.
-}
blocksTouching : Int -> Int -> Int -> List Int
blocksTouching size first end =
    if end <= first then
        []

    else
        List.range (max 0 first // size) ((end - 1) // size)


{-| What is at a row position.
-}
slotAt : Int -> Blocks row -> Slot row
slotAt index (Blocks b) =
    case Dict.get (index // b.size) b.blocks of
        Just (Loaded rows) ->
            case Array.get (modBy b.size index) rows of
                Just row ->
                    Present row

                Nothing ->
                    Missing

        Just (Failed problem) ->
            let
                first =
                    (index // b.size) * b.size

                last =
                    case b.total of
                        Just n ->
                            min (first + b.size) n - 1

                        Nothing ->
                            first + b.size - 1
            in
            Failing { problem = problem, first = first, last = last }

        _ ->
            Missing



-- REQUESTS


{-| The blocks to ask for, for the rows drawn from `first` up to `end` (the window of
the settled scroll offset) under the query with this key. A query that is not the
one the blocks were filled for drops every block and the total first. Blocks
already asked, loaded or failed are not asked again; at most `maxInFlight` are asked
at a time, the ones nearest to `first` first. With nothing drawn yet, block 0 is
asked.
-}
requests : { queryKey : String, first : Int, end : Int } -> Blocks row -> ( Blocks row, List Request )
requests { queryKey, first, end } blocks =
    let
        (Blocks b) =
            if (\(Blocks d) -> d.queryKey) blocks == Just queryKey then
                blocks

            else
                let
                    (Blocks d) =
                        reset blocks
                in
                Blocks { d | queryKey = Just queryKey }

        inTotal index =
            case b.total of
                Just n ->
                    index * b.size < n

                Nothing ->
                    True

        wanted =
            (if end <= first then
                [ 0 ]

             else
                blocksTouching b.size first end
            )
                |> List.filter (\index -> inTotal index && not (Dict.member index b.blocks))

        asked =
            Dict.foldl
                (\_ status n ->
                    case status of
                        Asked _ ->
                            n + 1

                        _ ->
                            n
                )
                0
                b.blocks

        chosen =
            List.take (max 0 (maxInFlight - asked)) wanted

        step index ( acc, list ) =
            ( { acc | blocks = Dict.insert index (Asked acc.nextTicket) acc.blocks, nextTicket = acc.nextTicket + 1 }
            , { offset = index * b.size, limit = b.size, ticket = acc.nextTicket } :: list
            )

        ( next, made ) =
            List.foldl step ( b, [] ) chosen
    in
    ( purge (max 0 first // b.size) (Blocks next), List.reverse made )


{-| An answer from the server: the rows of the block, and the total when the server
counts it. Taken only while the block is still asked with the request's ticket.
A block shorter than asked ends the rows; a total that shrinks drops the blocks
beyond it.
-}
received : Request -> Result Remote.Problem { rows : List row, total : Maybe Int } -> Blocks row -> Blocks row
received request result (Blocks b) =
    let
        index =
            request.offset // b.size
    in
    if Dict.get index b.blocks /= Just (Asked request.ticket) then
        Blocks b

    else
        case result of
            Err problem ->
                Blocks { b | blocks = Dict.insert index (Failed problem) b.blocks }

            Ok answer ->
                let
                    count =
                        List.length answer.rows

                    known =
                        case answer.total of
                            Just n ->
                                Just (max 0 n)

                            Nothing ->
                                if count < request.limit then
                                    Just (request.offset + count)

                                else
                                    case b.total of
                                        Just n ->
                                            -- a full block that reaches past a total learned
                                            -- from a short block: the rows grew, so the total
                                            -- is not known any more
                                            if request.offset + count > n then
                                                Nothing

                                            else
                                                Just n

                                        Nothing ->
                                            Nothing

                    kept =
                        case known of
                            Just n ->
                                Dict.filter (\i _ -> i * b.size < n || i == index) b.blocks

                            Nothing ->
                                b.blocks
                in
                Blocks
                    { b
                        | blocks = Dict.insert index (Loaded (Array.fromList (List.take request.limit answer.rows))) kept
                        , total = known
                    }


{-| Failed blocks become missing again, to be asked by the next `requests`.
-}
retry : Blocks row -> Blocks row
retry (Blocks b) =
    Blocks
        { b
            | blocks =
                Dict.filter
                    (\_ status ->
                        case status of
                            Failed _ ->
                                False

                            _ ->
                                True
                    )
                    b.blocks
        }


{-| Forget every block and the total (a rule outside the table changed): the next
`requests` asks again, and answers to the old requests are dropped.
-}
reset : Blocks row -> Blocks row
reset (Blocks b) =
    Blocks { b | blocks = Dict.empty, total = Nothing }


{-| Keep at most `maxKept` loaded or failed blocks, the nearest to `center`; asked
blocks stay (their answers are on the way).
-}
purge : Int -> Blocks row -> Blocks row
purge center (Blocks b) =
    let
        settledIndexes =
            Dict.foldl
                (\index status acc ->
                    case status of
                        Asked _ ->
                            acc

                        _ ->
                            index :: acc
                )
                []
                b.blocks
    in
    if List.length settledIndexes <= maxKept then
        Blocks b

    else
        let
            dropped =
                settledIndexes
                    |> List.sortBy (\index -> ( abs (index - center), index ))
                    |> List.drop maxKept
        in
        Blocks { b | blocks = List.foldl Dict.remove b.blocks dropped }
