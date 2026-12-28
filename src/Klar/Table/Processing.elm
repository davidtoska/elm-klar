module Klar.Table.Processing exposing (..)

{-| Client/server row processing, indexed sorting, filtering and paging.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Klar.Internal.Window as Window
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Table.Blocks as Blocks exposing (Blocks)
import Klar.Table.ColumnLogic exposing (findColumn, groupColumn, hasFooter, isSortable, searchedColumns, sortKeyOf, sortLevel)
import Klar.Table.Columns exposing (status)
import Klar.Table.Filter exposing (filterTest, searchTest, searchText, searchWords)
import Klar.Table.Index as Index exposing (Index)
import Klar.Table.Numeric exposing (moneyTotals)
import Klar.Table.Rows exposing (groupTextsFor, isZoned, sourceArray, sourceList, usablePrepared)
import Klar.Table.Sort as Sorting
import Klar.Table.State exposing (page)
import Klar.Table.Types exposing (ColumnConfig, Config, Data, DataStatus(..), Direction(..), GroupTexts, Model, Rows(..), SortBy(..), Source(..), VisualRow(..))
import Klar.Table.Window exposing (pageWindow, virtualGeometry, virtualWindow)
import Set


{-| What to show: in client mode the rows after outside filter, column
filters, search and sort, and the slice for the current page.
-}
process : Config row msg -> Model -> List (ColumnConfig row msg) -> List (ColumnConfig row msg) -> Data row
process config model allColumns visible =
    let
        nothing =
            { status = Waiting
            , pageRows = []
            , pageAll = []
            , first = 0
            , rowCount = 0
            , matchingRows = \_ -> []
            , countMatching = \_ -> 0
            , totals = \_ -> Nothing
            , moneyTotals = \_ -> Nothing
            , total = Maybe.withDefault 0 config.server
            , available = Maybe.withDefault 0 config.server
            , page = max 1 model.page
            , pageCount = 1
            , offset = 0
            , pagedTotal = Maybe.withDefault 0 config.server
            , dataBefore = identity
            , keyPosition = identity
            , visualOffset = 0
            , pageStartOf = \_ -> 0
            , allRows = Maybe.withDefault 0 config.server
            , blockSlot = Nothing
            , totalKnown = True
            , visual = Array.empty
            , groupRows = \_ -> []
            , openRows = \_ -> []
            , groupRowAbove = \_ -> Nothing
            }
    in
    case config.blocks of
        Just blocks ->
            processBlocks config model blocks

        Nothing ->
            processRemote config model allColumns visible nothing


processRemote : Config row msg -> Model -> List (ColumnConfig row msg) -> List (ColumnConfig row msg) -> Data row -> Data row
processRemote config model allColumns visible nothing =
    case config.rows of
        Remote.Loaded source ->
            case config.server of
                Just given ->
                    let
                        allRows =
                            sourceList source

                        rowTotal =
                            List.length allRows

                        ( total, known ) =
                            serverTotal config model given rowTotal

                        ( current, count, offset ) =
                            pageWindow config model total

                        shown =
                            if config.virtual then
                                Window.window virtualWindow (virtualGeometry config model rowTotal) model.scroll

                            else
                                { first = 0, end = rowTotal, before = 0, after = 0 }
                    in
                    { status = Ready
                    , pageRows =
                        if config.virtual then
                            allRows |> List.drop shown.first |> List.take (shown.end - shown.first)

                        else
                            allRows
                    , pageAll = allRows
                    , first = shown.first
                    , rowCount = rowTotal
                    , matchingRows = \_ -> allRows
                    , countMatching = \test -> List.length (List.filter (\( index, row ) -> test index row) (List.indexedMap Tuple.pair allRows))
                    , totals = \_ -> Nothing
                    , moneyTotals = \_ -> Nothing
                    , total = total
                    , available = total
                    , page = current
                    , pageCount = count
                    , offset = offset
                    , pagedTotal = total
                    , dataBefore = identity
                    , keyPosition = identity
                    , visualOffset = offset
                    , pageStartOf = \_ -> 0
                    , allRows = total
                    , blockSlot = Nothing
                    , totalKnown = known
                    , visual = Array.empty
                    , groupRows = \_ -> []
                    , openRows = \_ -> []
                    , groupRowAbove = \_ -> Nothing
                    }

                Nothing ->
                    processClient config model allColumns visible source

        Remote.Failed problem ->
            { nothing | status = Failed problem }

        _ ->
            nothing


{-| The total of a server table and whether it is exact. A server that did not
count (`server { total = Nothing }`) leaves the table to count the rows up to its
page: a page shorter than the page size is the last one (exact), a full page has at
least one row after it (a lower bound, so that the next page can be reached).
While the next page loads (`refreshing`), the count is never exact. The same rule,
on the request's offset, is `counted` in `Klar.ServerList`: keep the two alike.
-}
serverTotal : Config row msg -> Model -> Int -> Int -> ( Int, Bool )
serverTotal config model given rowTotal =
    if config.serverCounted then
        ( given, True )

    else if config.paged then
        let
            size =
                max 1 model.pageSize

            before =
                (max 1 model.page - 1) * size
        in
        if config.refreshing || rowTotal >= size then
            -- while a page loads, the rows are still those of the page before it
            -- (`model.page` is already the new one): never say an exact count from them
            ( before + rowTotal + 1, False )

        else
            ( before + rowTotal, True )

    else
        ( rowTotal, True )


{-| A server table that scrolls over blocks (`Config.blocks`): room for the rows
the blocks know of (the total, or an estimate while it is not known), the window of
rows in view, and the rows of that window that are loaded. What is at each
position, also a row still to come, is in `blockSlot`. The application asks for
the blocks (`Klar.Table.Scrolling.blockRequests`); the table never does.
-}
processBlocks : Config row msg -> Model -> Blocks row -> Data row
processBlocks config model blocks =
    let
        count =
            Blocks.estimateCount blocks

        shown =
            Window.window virtualWindow (virtualGeometry config model count) model.scroll

        present index =
            case Blocks.slotAt index blocks of
                Blocks.Present row ->
                    Just row

                _ ->
                    Nothing

        rows =
            List.filterMap present (List.range shown.first (shown.end - 1))
    in
    { status = Ready
    , pageRows = rows
    , pageAll = []
    , first = shown.first
    , rowCount = count
    , matchingRows = \_ -> []
    , countMatching = \_ -> 0
    , totals = \_ -> Nothing
    , moneyTotals = \_ -> Nothing
    , total = count
    , available = count
    , page = 1
    , pageCount = 1
    , offset = 0
    , pagedTotal = count
    , dataBefore = identity
    , keyPosition = identity
    , visualOffset = 0
    , pageStartOf = \_ -> 0
    , allRows = count
    , blockSlot = Just (\index -> Blocks.slotAt index blocks)
    , totalKnown = Blocks.total blocks /= Nothing
    , visual = Array.empty
    , groupRows = \_ -> []
    , openRows = \_ -> []
    , groupRowAbove = \_ -> Nothing
    }


{-| Client mode: finds the matching rows as positions in the array of rows (see
`Klar.Table.Index`), and takes the rows of the current page from them. With
prepared rows the search texts and the sorted orders are there already.
-}
processClient : Config row msg -> Model -> List (ColumnConfig row msg) -> List (ColumnConfig row msg) -> Source row -> Data row
processClient config model allColumns visible source =
    let
        ( plain, matches ) =
            processMatches config model allColumns visible source
    in
    case config.groupBy |> Maybe.andThen (\colId -> findColumn colId allColumns) of
        Nothing ->
            plain

        Just col ->
            let
                grouped =
                    groupedPage config model col (config.groupSubtotals && List.any hasFooter visible) (groupTextsFor config.locale allColumns col.id source) (sourceArray source) matches
            in
            { plain
                | pageRows = grouped.pageRows
                , pageAll =
                    if config.virtual then
                        []

                    else
                        grouped.pageRows
                , first = grouped.first
                , rowCount = grouped.rowCount
                , page = grouped.page
                , pageCount = grouped.pageCount
                , offset = grouped.offset
                , pagedTotal = grouped.pagedTotal
                , dataBefore = grouped.dataBefore
                , keyPosition = grouped.keyPosition
                , matchingRows = grouped.matchingRows
                , visualOffset = grouped.visualOffset
                , pageStartOf = grouped.pageStartOf
                , allRows = grouped.allRows
                , visual = grouped.visual
                , groupRows = grouped.groupRows
                , openRows = grouped.openRows
                , groupRowAbove = grouped.groupRowAbove
            }


{-| Row grouping (`Config.groupBy`, client mode, one level).

The matching rows (after filter, search and sort) are split into groups by the text
of the group column, the text the filters and the search see. One pass over the
positions; a `Dict` per group, not per row. With prepared rows that kept the
column's texts (`kept`, `Klar.Table.Rows.groupTextsFor`) no text is formatted: the
pass reads the number of each row's text. The rest is worked out on each view. Order of the groups: the order the
user's sort gives when the primary sort is on the group column (the rows are
sorted by it, so the first row of each group comes in that order, in either
direction), otherwise by the rank `groupOrder` gives the first row of each group
(lower first, ties by key), otherwise by the group key ascending, compared as the
table's text sort does. The rows of a group keep the order of the user's sort. A
collapsed group keeps its group row only. With `subtotals` an open group ends with
a `SubtotalRow`, which is a visual row like a group row: it is not counted as a data
row, and it stays on the page of the group's last data row (a page starts at its
first data row or that row's group row, never at a subtotal row).

Paging counts data rows of open groups (`pagedTotal`), as people read a page:
a page holds `pageSize` data rows and the group rows among them. A page starts
at the group row of its first data row when that row opens its group; when it
starts inside a group, the group row comes again in front of it. Collapsed groups
(a group row alone) stay on the page of the rows before them; on the first page
also those at the top. With every group collapsed there is one page of group
rows. `virtual` shows the exact window of visual rows, without that repeated row.
`total` and `matchingRows` stay what they are without grouping: the rows that
match, in the order of the sort.

-}
groupedPage :
    Config row msg
    -> Model
    -> ColumnConfig row msg
    -> Bool
    -> Maybe GroupTexts
    -> Array row
    -> Index.Matches
    -> { pageRows : List row, first : Int, rowCount : Int, page : Int, pageCount : Int, offset : Int, pagedTotal : Int, dataBefore : Int -> Int, keyPosition : Int -> Int, matchingRows : () -> List row, visualOffset : Int, pageStartOf : Int -> Int, allRows : Int, visual : Array VisualRow, groupRows : String -> List row, openRows : () -> List ( Int, row ), groupRowAbove : Int -> Maybe Int }
groupedPage config model col subtotals kept array matches =
    let
        loc =
            config.locale

        keyAt position =
            case Array.get position array of
                Just row ->
                    col.value loc row

                Nothing ->
                    ""

        collect position ( order, members ) =
            let
                key =
                    keyAt position
            in
            case Dict.get key members of
                Just found ->
                    ( order, Dict.insert key (position :: found) members )

                Nothing ->
                    ( key :: order, Dict.insert key [ position ] members )

        ( firstSeen, byKey ) =
            case kept of
                Just texts ->
                    groupsByNumber texts (Index.allIndices matches)

                Nothing ->
                    List.foldl collect ( [], Dict.empty ) (Index.allIndices matches)

        sortedOnGroup =
            (List.head model.sort |> Maybe.map Tuple.first) == Just col.id

        -- the rank `groupOrder` gives a group: that of its first row
        rankOf key =
            case config.groupOrder of
                Just rank ->
                    membersOf key
                        |> List.head
                        |> Maybe.andThen (\position -> Array.get position array)
                        |> Maybe.map rank
                        |> Maybe.withDefault 0

                Nothing ->
                    0

        keys =
            if sortedOnGroup then
                List.reverse firstSeen

            else
                List.reverse firstSeen
                    |> List.map (\key -> { rank = rankOf key, text = Sorting.textKey loc key, key = key })
                    |> List.sortWith
                        (\a b ->
                            case compare a.rank b.rank of
                                EQ ->
                                    Sorting.compareKeys False a.text b.text

                                other ->
                                    other
                        )
                    |> List.map .key

        membersOf key =
            Dict.get key byKey |> Maybe.withDefault [] |> List.reverse

        -- The visual rows, and for each the place of its row among all the matching
        -- rows in group order (collapsed groups counted): the position a row without
        -- a `rowId` is known by, which stays when a group is collapsed. A group row
        -- has the place of its first row.
        ( visualList, keyPositionList ) =
            List.foldl
                (\key acc ->
                    let
                        members =
                            membersOf key

                        size =
                            List.length members

                        collapsed =
                            Set.member key model.collapsedGroups

                        header =
                            GroupRow { key = key, title = key, count = size, collapsed = collapsed, repeatedFrom = Nothing }
                    in
                    if collapsed then
                        { rows = header :: acc.rows, places = acc.place :: acc.places, place = acc.place + size }

                    else
                        let
                            withRows =
                                { rows = List.foldl (\position rows -> DataRow position :: rows) (header :: acc.rows) members
                                , places = List.foldl (\i places -> (acc.place + i) :: places) (acc.place :: acc.places) (List.range 0 (size - 1))
                                , place = acc.place + size
                                }
                        in
                        if subtotals then
                            -- the subtotal row has the place of the group's last row
                            { withRows
                                | rows = SubtotalRow { key = key, title = key, count = size } :: withRows.rows
                                , places = (acc.place + size - 1) :: withRows.places
                            }

                        else
                            withRows
                )
                { rows = [], places = [], place = 0 }
                keys
                |> (\acc -> ( List.reverse acc.rows, List.reverse acc.places ))

        everything =
            Array.fromList visualList

        keyPositions =
            Array.fromList keyPositionList

        total =
            Array.length everything

        -- before.(i): the data rows at visual positions below i (one more entry than
        -- there are visual rows); the visual positions of the data rows, in order
        { beforeList, dataPositions } =
            Array.foldl
                (\item acc ->
                    case item of
                        DataRow _ ->
                            { index = acc.index + 1
                            , here = acc.here + 1
                            , beforeList = (acc.here + 1) :: acc.beforeList
                            , dataPositions = acc.index :: acc.dataPositions
                            }

                        _ ->
                            -- a group row or a subtotal row: not a data row
                            { acc | index = acc.index + 1, beforeList = acc.here :: acc.beforeList }
                )
                { index = 0, here = 0, beforeList = [ 0 ], dataPositions = [] }
                everything

        before =
            Array.fromList (List.reverse beforeList)

        dataAt =
            Array.fromList (List.reverse dataPositions)

        pagedTotal =
            Array.length dataAt

        ( current, count, offset ) =
            pageWindow config model pagedTotal

        shown =
            Window.window virtualWindow (virtualGeometry config model total) model.scroll

        -- the group row of the group a data row is in, marked as drawn again
        headerBefore index =
            case Array.get index everything of
                Just (GroupRow header) ->
                    Just (GroupRow { header | repeatedFrom = Just index })

                Just (DataRow _) ->
                    headerBefore (index - 1)

                _ ->
                    Nothing

        -- Where page n (0-based) starts among the visual rows: at its first data row,
        -- or at that row's group row when the row opens its group. Collapsed groups
        -- before it stay on the page before. Page 0 starts at the top.
        pageStart n =
            if n <= 0 then
                0

            else
                case Array.get (n * max 1 model.pageSize) dataAt of
                    Just at ->
                        case Array.get (at - 1) everything of
                            Just (GroupRow _) ->
                                at - 1

                            _ ->
                                at

                    Nothing ->
                        total

        dataBefore index =
            Array.get index before |> Maybe.withDefault pagedTotal

        ( visual, visualOffset ) =
            if config.virtual then
                ( Array.slice shown.first shown.end everything, 0 )

            else if config.paged then
                let
                    start =
                        pageStart (current - 1)

                    slice =
                        Array.slice start (pageStart current) everything
                in
                case Array.get 0 slice of
                    Just (DataRow _) ->
                        -- the page starts inside a group: its group row comes again
                        case headerBefore (start - 1) of
                            Just header ->
                                ( Array.append (Array.fromList [ header ]) slice, start - 1 )

                            Nothing ->
                                ( slice, start )

                    _ ->
                        ( slice, start )

            else
                ( everything, 0 )

        -- the visual position of the row drawn first on page n (1-based)
        pageStartOf n =
            let
                start =
                    pageStart (n - 1)
            in
            case ( Array.get start everything, headerBefore (start - 1) ) of
                ( Just (DataRow _), Just _ ) ->
                    start - 1

                _ ->
                    start

        rowAtVisual item =
            case item of
                DataRow position ->
                    Array.get position array

                _ ->
                    Nothing
    in
    { pageRows = visual |> Array.toList |> List.filterMap rowAtVisual
    , first =
        if config.virtual then
            shown.first

        else
            0
    , rowCount =
        if config.virtual then
            total

        else
            Array.length visual
    , page = current
    , pageCount = count
    , offset =
        if config.virtual then
            dataBefore shown.first

        else
            offset
    , pagedTotal = pagedTotal
    , dataBefore = dataBefore
    , keyPosition = \index -> Array.get index keyPositions |> Maybe.withDefault index
    , matchingRows = \_ -> List.filterMap (\position -> Array.get position array) (List.concatMap membersOf keys)
    , visualOffset = visualOffset
    , pageStartOf = pageStartOf
    , allRows = total
    , visual = visual
    , groupRows = \key -> List.filterMap (\position -> Array.get position array) (membersOf key)
    , openRows =
        \_ ->
            everything
                |> Array.toIndexedList
                |> List.filterMap
                    (\( index, item ) ->
                        case item of
                            DataRow position ->
                                Array.get position array
                                    |> Maybe.map (Tuple.pair (Array.get index keyPositions |> Maybe.withDefault index))

                            _ ->
                                Nothing
                    )
    , groupRowAbove = \index -> groupRowBefore everything (index - 1)
    }


{-| The position of the nearest group row at or before this position among the
visual rows.
-}
groupRowBefore : Array VisualRow -> Int -> Maybe Int
groupRowBefore everything position =
    if position < 0 then
        Nothing

    else
        case Array.get position everything of
            Just (GroupRow _) ->
                Just position

            Just (DataRow _) ->
                groupRowBefore everything (position - 1)

            Just (SubtotalRow _) ->
                -- the end of the group before
                Nothing

            Nothing ->
                Nothing


{-| The groups of these positions (in order) from the group texts the prepared rows
kept, with no text formatted: the same as folding `collect` over the texts, since
two rows have the same number exactly when they have the same text. The texts in
the reverse order they were first met, and the positions of each text, last first.
-}
groupsByNumber : GroupTexts -> List Int -> ( List String, Dict String (List Int) )
groupsByNumber texts positions =
    let
        numberAt position =
            Array.get position texts.codes |> Maybe.withDefault -1

        nameOf number =
            Array.get number texts.names |> Maybe.withDefault ""

        step position ( order, members ) =
            let
                number =
                    numberAt position
            in
            case Dict.get number members of
                Just found ->
                    ( order, Dict.insert number (position :: found) members )

                Nothing ->
                    ( number :: order, Dict.insert number [ position ] members )

        ( seen, byNumber ) =
            List.foldl step ( [], Dict.empty ) positions
    in
    ( List.map nameOf seen
    , Dict.foldl (\number found acc -> Dict.insert (nameOf number) found acc) Dict.empty byNumber
    )


processMatches : Config row msg -> Model -> List (ColumnConfig row msg) -> List (ColumnConfig row msg) -> Source row -> ( Data row, Index.Matches )
processMatches config model allColumns visible source =
    let
        loc =
            config.locale

        array =
            sourceArray source

        rowAt position =
            Array.get position array

        onPosition test position =
            case rowAt position of
                Just row ->
                    test row

                Nothing ->
                    False

        prepared =
            usablePrepared loc allColumns source

        searched =
            searchedColumns (groupColumn config.server config.groupBy allColumns) allColumns visible

        words =
            searchWords model.search

        -- prepared rows know only the locale, so their search text leaves out the
        -- columns written in the zone (`Table.dateTime`); those are read per row
        ( zonedSearched, plainSearched ) =
            List.partition isZoned searched

        indexedSearch =
            case prepared of
                Just (Rows prep) ->
                    prep.searchIds == List.sort (List.map .id plainSearched)

                Nothing ->
                    False

        searchFallback =
            if indexedSearch then
                []

            else
                searchTest loc searched model.search |> Maybe.map (onPosition >> List.singleton) |> Maybe.withDefault []

        -- with a zoned column searched, a word is found in the prepared text or, failing
        -- that, in the text of the zoned columns: the same rows as `searchTest` finds,
        -- as a word never spans two columns
        zonedSearch =
            case ( prepared, zonedSearched, words ) of
                ( Just (Rows prep), _ :: _, _ :: _ ) ->
                    if indexedSearch then
                        [ \position ->
                            let
                                missing =
                                    List.filter (\word -> not (String.contains word (Index.searchTextAt prep.index position |> Maybe.withDefault ""))) words
                            in
                            List.isEmpty missing
                                || onPosition (\row -> List.all (\word -> String.contains word (searchText loc zonedSearched row)) missing) position
                        ]

                    else
                        []

                _ ->
                    []

        indexWords =
            if indexedSearch && List.isEmpty zonedSearched then
                words

            else
                []

        columnTests =
            model.filters
                |> Dict.toList
                |> List.filterMap (\( colId, f ) -> findColumn colId allColumns |> Maybe.map (\col -> onPosition (filterTest loc col f)))

        tests =
            List.concat
                [ searchFallback
                , zonedSearch
                , config.rowFilter |> Maybe.map (onPosition >> List.singleton) |> Maybe.withDefault []
                , columnTests
                ]

        matches =
            Index.matching
                (Maybe.map (\(Rows prep) -> prep.index) prepared)
                { count = Array.length array
                , words = indexWords
                , tests = tests
                , levels = sortLevels loc prepared rowAt model.sort allColumns
                }

        total =
            Index.matchCount matches

        ( current, count, offset ) =
            pageWindow config model total

        rowsOf positions =
            List.filterMap rowAt positions

        shown =
            Window.window virtualWindow (virtualGeometry config model total) model.scroll

        pageRows =
            if config.virtual then
                rowsOf (Index.pageIndices shown.first (shown.end - shown.first) matches)

            else if config.paged then
                rowsOf (Index.pageIndices offset (max 1 model.pageSize) matches)

            else
                rowsOf (Index.allIndices matches)
    in
    ( { status = Ready
      , pageRows = pageRows
      , pageAll =
            if config.virtual then
                []

            else
                pageRows
      , first =
            if config.virtual then
                shown.first

            else
                0
      , rowCount =
            if config.virtual then
                total

            else
                List.length pageRows
      , matchingRows = \_ -> rowsOf (Index.allIndices matches)
      , countMatching =
            \test ->
                Index.countMatching
                    (\place position ->
                        case rowAt position of
                            Just row ->
                                test place row

                            Nothing ->
                                False
                    )
                    matches
      , totals =
            case prepared of
                Just (Rows prep) ->
                    -- read from the numbers kept per position: no row is turned into a number again
                    \id -> Index.totalsOver id matches prep.index

                Nothing ->
                    \_ -> Nothing
      , moneyTotals =
            case prepared of
                Just (Rows prep) ->
                    if total == Array.length array then
                        -- every row matched: the totals worked out once by prepareRows
                        \id -> Dict.get id prep.moneyTotals

                    else
                        \_ -> Nothing

                Nothing ->
                    \_ -> Nothing
      , total = total
      , available = Array.length array
      , page = current
      , pageCount = count
      , offset = offset
      , pagedTotal = total
      , dataBefore = identity
      , keyPosition = identity
      , visualOffset = offset
      , pageStartOf = \_ -> 0
      , allRows = total
      , blockSlot = Nothing
      , totalKnown = True
      , visual = Array.empty
      , groupRows = \_ -> []
      , openRows = \_ -> []
      , groupRowAbove = \_ -> Nothing
      }
    , matches
    )


{-| The levels of the sort, for `Index.matching`. A single level on a column that
the prepared rows have the order of is read from the index; the others are
worked out from the rows.
-}
sortLevels :
    Locale
    -> Maybe (Rows row)
    -> (Int -> Maybe row)
    -> List ( String, Direction )
    -> List (ColumnConfig row msg)
    -> List Index.Level
sortLevels loc prepared rowAt levels allColumns =
    let
        chosen =
            levels
                |> List.filterMap
                    (\( colId, direction ) ->
                        findColumn colId allColumns
                            |> Maybe.andThen
                                (\col ->
                                    if isSortable col then
                                        Just ( col, direction == Descending )

                                    else
                                        Nothing
                                )
                    )

        computed ( col, descending ) =
            case col.sortBy of
                SortByComparator comparator ->
                    Index.Compared descending
                        (\a b ->
                            case ( rowAt a, rowAt b ) of
                                ( Just rowA, Just rowB ) ->
                                    comparator rowA rowB

                                _ ->
                                    EQ
                        )

                _ ->
                    Index.Keyed descending
                        (\position ->
                            case ( rowAt position, sortKeyOf loc col ) of
                                ( Just row, Just toKey ) ->
                                    toKey row

                                _ ->
                                    Sorting.Missing
                        )
    in
    case ( chosen, prepared ) of
        ( [ ( col, descending ) ], Just (Rows prep) ) ->
            if Index.hasRanks col.id prep.index then
                [ Index.Ranked col.id descending ]

            else
                [ computed ( col, descending ) ]

        _ ->
            List.map computed chosen


{-| Applies the outside filter, the column filters (except `excluded`, used
for the counts in a filter popover) and the search.
-}
keepMatching : Config row msg -> Model -> List (ColumnConfig row msg) -> List (ColumnConfig row msg) -> Maybe String -> List row -> List row
keepMatching config model allColumns visible excluded allRows =
    let
        loc =
            config.locale

        columnTests =
            model.filters
                |> Dict.toList
                |> List.filter (\( colId, _ ) -> Just colId /= excluded)
                |> List.filterMap (\( colId, f ) -> findColumn colId allColumns |> Maybe.map (\col -> filterTest loc col f))

        tests =
            List.concat
                [ config.rowFilter |> Maybe.map List.singleton |> Maybe.withDefault []
                , columnTests
                , searchTest loc (searchedColumns (groupColumn config.server config.groupBy allColumns) allColumns visible) model.search |> Maybe.map List.singleton |> Maybe.withDefault []
                ]
    in
    case tests of
        [] ->
            allRows

        _ ->
            List.filter (\row -> List.all (\test -> test row) tests) allRows


sortRows : Config row msg -> Model -> List (ColumnConfig row msg) -> List row -> List row
sortRows config model allColumns allRows =
    case List.filterMap (\( colId, direction ) -> findColumn colId allColumns |> Maybe.andThen (sortLevel config.locale direction)) model.sort of
        [] ->
            allRows

        levels ->
            Sorting.sort levels allRows
