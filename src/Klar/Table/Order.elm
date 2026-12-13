module Klar.Table.Order exposing (applyPins, arrange, clean, pin, withPins)

{-| The order of a table's columns that the user chose. Pure, so that the rule can
be tested without a table.
-}

import Dict exposing (Dict)
import Klar.Table.Types exposing (Pin(..))
import Set


{-| The ids in the order given, each once.
-}
clean : List String -> List String
clean ids =
    ids
        |> List.foldl
            (\colId ( seen, acc ) ->
                if Set.member colId seen then
                    ( seen, acc )

                else
                    ( Set.insert colId seen, colId :: acc )
            )
            ( Set.empty, [] )
        |> Tuple.second
        |> List.reverse


{-| The columns in the chosen order: those the order names first, in its order,
then those it does not name (added since the order was chosen) in the order they
are declared. Ids of columns the table does not have are ignored. An empty order
is the declared order.
-}
arrange : List String -> List { a | id : String } -> List { a | id : String }
arrange order columns =
    if List.isEmpty order then
        columns

    else
        let
            named =
                List.filterMap (\colId -> List.filter (\col -> col.id == colId) columns |> List.head) order

            namedIds =
                Set.fromList (List.map .id named)
        in
        named ++ List.filter (\col -> not (Set.member col.id namedIds)) columns


{-| The columns with the user's pins over the declared ones: a column with a pin
chosen gets exactly that pin. A column pinned to the start (or end) that does not
lead (or trail) the others is moved to the edge of its group, so that the pin takes
effect whatever the order was.
-}
applyPins : Dict String Pin -> List { a | id : String, pinned : Bool, pinnedEnd : Bool } -> List { a | id : String, pinned : Bool, pinnedEnd : Bool }
applyPins pins columns =
    if Dict.isEmpty pins then
        columns

    else
        let
            chosen col =
                Dict.get col.id pins

            effective =
                withPins pins columns

            startRun =
                takeRun .pinned effective

            afterStart =
                List.drop (List.length startRun) effective

            endRun =
                takeRun .pinnedEnd (List.reverse afterStart) |> List.reverse

            middle =
                List.take (List.length afterStart - List.length endRun) afterStart

            toStart =
                List.filter (\col -> chosen col == Just PinStart) middle

            toEnd =
                List.filter (\col -> chosen col == Just PinEnd) middle

            kept =
                List.filter (\col -> chosen col /= Just PinStart && chosen col /= Just PinEnd) middle
        in
        startRun ++ toStart ++ kept ++ toEnd ++ endRun


{-| The columns with the pins the user chose over the declared ones, in the same order.
-}
withPins : Dict String Pin -> List { a | id : String, pinned : Bool, pinnedEnd : Bool } -> List { a | id : String, pinned : Bool, pinnedEnd : Bool }
withPins pins columns =
    if Dict.isEmpty pins then
        columns

    else
        List.map
            (\col ->
                case Dict.get col.id pins of
                    Just PinStart ->
                        { col | pinned = True, pinnedEnd = False }

                    Just PinEnd ->
                        { col | pinned = False, pinnedEnd = True }

                    Just Unpinned ->
                        { col | pinned = False, pinnedEnd = False }

                    Nothing ->
                        col
            )
            columns


takeRun : (a -> Bool) -> List a -> List a
takeRun test items =
    case items of
        first :: rest ->
            if test first then
                first :: takeRun test rest

            else
                []

        [] ->
            []


{-| The ids in the order that pins the column: to the start puts it after the
columns pinned there, to the end before those pinned at the end, and unpinning puts
it first (or last) among the columns that scroll. The columns are all of them in
their order, with their effective pins and whether they are shown; a hidden column
does not break a run.
-}
pin : Pin -> String -> List { a | id : String, pinned : Bool, pinnedEnd : Bool, shown : Bool } -> List String
pin target colId columns =
    let
        ids =
            List.map .id columns

        current =
            List.filter (\col -> col.id == colId) columns |> List.head

        rest =
            List.filter (\col -> col.id /= colId) columns

        -- the number of columns that lead the rest as the start run (hidden ones do not break it)
        runLength test items =
            runLengthHelp test items 0 0

        afterStart =
            runLength .pinned rest

        beforeEnd =
            List.length rest - runLength .pinnedEnd (List.reverse rest)

        insertAt index =
            List.take index (List.map .id rest) ++ colId :: List.drop index (List.map .id rest)
    in
    case current of
        Nothing ->
            ids

        Just col ->
            case target of
                PinStart ->
                    insertAt afterStart

                PinEnd ->
                    insertAt beforeEnd

                Unpinned ->
                    if col.pinned then
                        insertAt afterStart

                    else if col.pinnedEnd then
                        insertAt beforeEnd

                    else
                        ids


runLengthHelp : ({ b | shown : Bool } -> Bool) -> List { b | shown : Bool } -> Int -> Int -> Int
runLengthHelp test items index last =
    case items of
        [] ->
            last

        first :: rest ->
            if not first.shown then
                runLengthHelp test rest (index + 1) last

            else if test first then
                runLengthHelp test rest (index + 1) (index + 1)

            else
                last
