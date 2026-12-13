module Klar.Table.Blocks exposing
    ( Blocks
    , Request
    , Slot(..)
    , awaits
    , blockSize
    , blocksTouching
    , empty
    , estimateCount
    , freshness
    , maxInFlight
    , maxKept
    , received
    , refresh
    , requests
    , reset
    , resetToTop
    , restOffset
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

A refresh (`refresh`) keeps the rows of the loaded blocks on the screen: such a block
is old until it is asked again (when it is in view), asked again with its rows shown
until the answer comes, and stale (its rows still shown, with the problem) when the
answer failed. `freshness` says how the table draws that.

-}

import Array exposing (Array)
import Dict exposing (Dict)
import Klar.Internal.Freshness as Freshness exposing (Freshness)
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
    , top : Top
    }


{-| Whether the next blocks are asked from the first rows, whatever the table's
offset where scrolling rested (`resetToTop`): `ToTop` until `restOffset` has seen
that offset, then `ToTopWhileResting` it while the table still rests there (its
scroll area is on its way to the top), and `Kept` (the table's own offset) once
scrolling rested anywhere else.
-}
type Top
    = Kept
    | ToTop
    | ToTopWhileResting Float


type Status row
    = Asked Int
    | Loaded (Array row)
    | Failed Remote.Problem
      -- after a refresh: rows to ask again, asked again (with a ticket), or kept
      -- because asking again failed; the rows are shown in all three
    | Old (Array row)
    | Reasked Int (Array row)
    | Stale Remote.Problem (Array row)


{-| The rows a block shows, if any.
-}
shownRows : Status row -> Maybe (Array row)
shownRows status =
    case status of
        Loaded rows ->
            Just rows

        Old rows ->
            Just rows

        Reasked _ rows ->
            Just rows

        Stale _ rows ->
            Just rows

        _ ->
            Nothing


{-| The ticket a block waits for an answer with, if it waits.
-}
waitingFor : Status row -> Maybe Int
waitingFor status =
    case status of
        Asked ticket ->
            Just ticket

        Reasked ticket _ ->
            Just ticket

        _ ->
            Nothing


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
        , top = Kept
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

        Just status ->
            case shownRows status |> Maybe.andThen (Array.get (modBy b.size index)) of
                Just row ->
                    Present row

                Nothing ->
                    Missing

        Nothing ->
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

        touched =
            if end <= first then
                [ 0 ]

            else
                blocksTouching b.size first end

        -- an old block (refreshed) out of view is forgotten: it is asked again,
        -- as a missing one, when it comes into view
        current =
            Dict.filter
                (\index status ->
                    case status of
                        Old _ ->
                            List.member index touched

                        _ ->
                            True
                )
                b.blocks

        toAsk index =
            case Dict.get index current of
                Nothing ->
                    True

                Just (Old _) ->
                    True

                Just _ ->
                    False

        wanted =
            List.filter (\index -> inTotal index && toAsk index) touched

        asked =
            Dict.foldl
                (\_ status n ->
                    case waitingFor status of
                        Just _ ->
                            n + 1

                        Nothing ->
                            n
                )
                0
                current

        chosen =
            List.take (max 0 (maxInFlight - asked)) wanted

        step index ( acc, list ) =
            let
                status =
                    case Dict.get index acc.blocks of
                        Just (Old rows) ->
                            Reasked acc.nextTicket rows

                        _ ->
                            Asked acc.nextTicket
            in
            ( { acc | blocks = Dict.insert index status acc.blocks, nextTicket = acc.nextTicket + 1 }
            , { offset = index * b.size, limit = b.size, ticket = acc.nextTicket } :: list
            )

        ( next, made ) =
            List.foldl step ( { b | blocks = current }, [] ) chosen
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
    if not (awaits request (Blocks b)) then
        Blocks b

    else
        case result of
            Err problem ->
                Blocks
                    { b
                        | blocks =
                            Dict.update index
                                (Maybe.map
                                    (\status ->
                                        case shownRows status of
                                            -- a refresh that failed keeps the rows, old
                                            Just rows ->
                                                Stale problem rows

                                            Nothing ->
                                                Failed problem
                                    )
                                )
                                b.blocks
                    }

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


{-| Whether an answer to this request would be taken: its block is still asked (or
asked again by a refresh) with the request's ticket.
-}
awaits : Request -> Blocks row -> Bool
awaits request (Blocks b) =
    case Dict.get (request.offset // b.size) b.blocks |> Maybe.andThen waitingFor of
        Just ticket ->
            ticket == request.ticket

        Nothing ->
            False


{-| Failed blocks become missing again, to be asked by the next `requests`; a block
whose refresh failed becomes old again, its rows shown while it is asked again.
-}
retry : Blocks row -> Blocks row
retry (Blocks b) =
    Blocks
        { b
            | blocks =
                Dict.foldl
                    (\index status acc ->
                        case status of
                            Failed _ ->
                                acc

                            Stale _ rows ->
                                Dict.insert index (Old rows) acc

                            _ ->
                                Dict.insert index status acc
                    )
                    Dict.empty
                    b.blocks
        }


{-| Ask again for the same query, keeping the rows on the screen: every block with
rows becomes old (asked again by the next `requests` while it is in view, its rows
shown until the answer comes), and a block that is asked or failed becomes missing,
so that it is asked again too. The answers to the requests made before are dropped;
the total stays until an answer says another.
-}
refresh : Blocks row -> Blocks row
refresh (Blocks b) =
    Blocks
        { b
            | blocks =
                Dict.foldl
                    (\index status acc ->
                        case shownRows status of
                            Just rows ->
                                Dict.insert index (Old rows) acc

                            Nothing ->
                                acc
                    )
                    Dict.empty
                    b.blocks
        }


{-| How fresh the rows on the screen are: refreshing while a block refreshed is
still to be answered, and old (with the problem, and a retry from the table's
`onRetry`) while a block's refresh failed.
-}
freshness : Blocks row -> Freshness
freshness (Blocks b) =
    let
        look _ status acc =
            case status of
                Old _ ->
                    { acc | busy = True }

                Reasked _ _ ->
                    { acc | busy = True }

                Stale problem _ ->
                    if acc.problem == Nothing then
                        { acc | problem = Just problem }

                    else
                        acc

                _ ->
                    acc

        found =
            Dict.foldl look { busy = False, problem = Nothing } b.blocks
    in
    case found.problem of
        Just problem ->
            Freshness.Stale { problem = problem, at = Nothing, refreshing = found.busy }

        Nothing ->
            if found.busy then
                Freshness.Refreshing

            else
                Freshness.Fresh


{-| Forget every block and the total (a rule outside the table changed): the next
`requests` asks again, and answers to the old requests are dropped.
-}
reset : Blocks row -> Blocks row
reset (Blocks b) =
    Blocks { b | blocks = Dict.empty, total = Nothing }


{-| Forget every block and the total, and start over from the first rows (a new
query that the table's own messages did not make, so its offset where scrolling
rested is still the one of the query before): the next `requests` are for the
first rows until scrolling rests somewhere else. The caller moves the scroll area
to the top (`Klar.ServerList`).
-}
resetToTop : Blocks row -> Blocks row
resetToTop blocks =
    let
        (Blocks b) =
            reset blocks
    in
    Blocks { b | top = ToTop }


{-| The offset to ask the blocks for, given the table's offset where scrolling
rested: 0 after `resetToTop` while the table still rests where it did then (its
scroll event at the top has not come yet), else the table's. The blocks remember
which.
-}
restOffset : Float -> Blocks row -> ( Float, Blocks row )
restOffset settled (Blocks b) =
    case b.top of
        Kept ->
            ( settled, Blocks b )

        ToTop ->
            if settled <= 0 then
                ( 0, Blocks { b | top = Kept } )

            else
                ( 0, Blocks { b | top = ToTopWhileResting settled } )

        ToTopWhileResting before ->
            if settled == before then
                ( 0, Blocks b )

            else
                ( settled, Blocks { b | top = Kept } )


{-| Keep at most `maxKept` loaded or failed blocks, the nearest to `center`; asked
blocks stay (their answers are on the way).
-}
purge : Int -> Blocks row -> Blocks row
purge center (Blocks b) =
    let
        settledIndexes =
            Dict.foldl
                (\index status acc ->
                    case waitingFor status of
                        Just _ ->
                            acc

                        Nothing ->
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
