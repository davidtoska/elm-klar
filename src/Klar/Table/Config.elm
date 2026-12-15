module Klar.Table.Config exposing (..)

{-| Table attributes and their order-independent final defaults.
-}

import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Internal.Keys as Notation
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Table.Blocks as Blocks exposing (Blocks)
import Klar.Table.Types exposing (Attribute(..), Column(..), ColumnId(..), Config, Rows(..), SortBy(..), Source(..))
import Klar.Theme as Theme exposing (Tone)


configure : List (Attribute id row msg) -> Config row msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { columns = []
        , rows = Remote.Loading
        , blocks = Nothing
        , rowId = Nothing
        , rowLabel = Nothing
        , server = Nothing
        , serverCounted = True
        , label = Nothing
        , locale = Locale.default
        , settings = Settings.default
        , searchable = False
        , searchPlaceholder = Nothing
        , searchDebounce = Nothing
        , rowFilter = Nothing
        , externalFilters = 0
        , onResetFilters = Nothing
        , selectable = False
        , maxSelection = Nothing
        , bulkActions = []
        , rowActions = Nothing
        , onRowClick = Nothing
        , expandedRow = Nothing
        , rowTone = Nothing
        , rowDisabled = Nothing
        , currentRow = Nothing
        , toolbarActions = []
        , onRefresh = Nothing
        , refreshing = False
        , freshness = Freshness.Fresh
        , onRetry = Nothing
        , export = Nothing
        , csvSeparator = Nothing
        , columnChooser = False
        , densityToggle = False
        , pageSizes = [ 10, 25, 50, 100 ]
        , rangeText = Nothing
        , paged = True
        , virtual = False
        , groupBy = Nothing
        , groupOrder = Nothing
        , groupSubtotals = False
        , rowKeys = []
        , resizable = False
        , columnMenu = False
        , multiSort = False
        , sortableColumns = Nothing
        , zebra = False
        , maxHeight = Nothing
        , fillHeight = False
        , emptyState = []
        , noMatchState = []
        }
        attributes
        |> finish


{-| What follows from the attributes together, whatever their order: a long
table has no pages in client mode, rows of one height have no details, and
`sortableColumns` turns sorting off for the columns it does not name.
-}
finish : Config row msg -> Config row msg
finish given =
    let
        config =
            { given | columns = List.map (withSettings given.settings >> withSorting given.sortableColumns) given.columns }
    in
    if config.virtual then
        { config
            | paged = config.paged && config.server /= Nothing
            , expandedRow = Nothing
        }

    else
        config


{-| A column whose text needs the zone (`Table.dateTime`) takes it from the table's
settings, given before or after the columns.
-}
withSettings : Settings -> Column row msg -> Column row msg
withSettings given ((Column col) as column) =
    case col.zoned of
        Just shown ->
            Column { col | value = \_ row -> shown given row }

        Nothing ->
            column


{-| A column that `sortableColumns` does not name does not sort, whatever its own
sort attribute says.
-}
withSorting : Maybe (List String) -> Column row msg -> Column row msg
withSorting sortable ((Column col) as column) =
    case sortable of
        Just ids ->
            if List.member col.id ids then
                column

            else
                Column { col | sortBy = NotSortable }

        Nothing ->
            column


sortableColumns : List ColumnId -> Attribute id row msg
sortableColumns ids =
    Attribute (\config -> { config | sortableColumns = Just (List.map (\(ColumnId id) -> id) ids) })


columns : List (Column row msg) -> Attribute id row msg
columns value =
    Attribute (\config -> { config | columns = value })


remote : Remote (List row) -> Attribute id row msg
remote value =
    Attribute
        (\config ->
            let
                ( current, freshness ) =
                    Freshness.settle value
            in
            { config | rows = Remote.map FromList current, freshness = freshness, refreshing = Freshness.busy freshness }
        )


remotePrepared : Remote (Rows row) -> Attribute id row msg
remotePrepared value =
    Attribute
        (\config ->
            let
                ( current, freshness ) =
                    Freshness.settle value
            in
            { config | rows = Remote.map FromRows current, freshness = freshness, refreshing = Freshness.busy freshness }
        )


rowId : Ids id -> (row -> id) -> Attribute id row msg
rowId ids toId =
    Attribute (\config -> { config | rowId = Just (toId >> Ids.toKey ids) })


rowLabel : (row -> String) -> Attribute id row msg
rowLabel toLabel =
    Attribute (\config -> { config | rowLabel = Just toLabel })


server : { total : Maybe Int } -> Attribute id row msg
server options =
    Attribute
        (\config ->
            { config
                | server = Just (max 0 (Maybe.withDefault 0 options.total))
                , serverCounted = options.total /= Nothing
            }
        )


ariaLabel : String -> Attribute id row msg
ariaLabel value =
    Attribute (\config -> { config | label = Just value })


settings : Settings -> Attribute id row msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })


searchable : Attribute id row msg
searchable =
    Attribute (\config -> { config | searchable = True })


searchPlaceholder : String -> Attribute id row msg
searchPlaceholder value =
    Attribute (\config -> { config | searchable = True, searchPlaceholder = Just value })


searchDebounce : Int -> Attribute id row msg
searchDebounce ms =
    Attribute (\config -> { config | searchDebounce = Just (max 0 ms) })


rowFilter : (row -> Bool) -> Attribute id row msg
rowFilter keep =
    Attribute (\config -> { config | rowFilter = Just keep })


activeExternalFilters : Int -> Attribute id row msg
activeExternalFilters n =
    Attribute (\config -> { config | externalFilters = max 0 n })


onResetFilters : msg -> Attribute id row msg
onResetFilters msg =
    Attribute (\config -> { config | onResetFilters = Just msg })


selectable : Attribute id row msg
selectable =
    Attribute (\config -> { config | selectable = True })


maxSelection : Int -> Attribute id row msg
maxSelection most =
    Attribute (\config -> { config | selectable = True, maxSelection = Just (max 1 most) })


bulkActions : List (Html msg) -> Attribute id row msg
bulkActions value =
    Attribute (\config -> { config | selectable = True, bulkActions = value })


rowActions : (row -> List (Menu.Item msg)) -> Attribute id row msg
rowActions toItems =
    Attribute (\config -> { config | rowActions = Just toItems })


onRowClick : (row -> msg) -> Attribute id row msg
onRowClick toMsg =
    Attribute (\config -> { config | onRowClick = Just toMsg })


currentRow : (row -> Bool) -> Attribute id row msg
currentRow isCurrent =
    Attribute (\config -> { config | currentRow = Just isCurrent })


expandedRow : (row -> Html msg) -> Attribute id row msg
expandedRow render =
    Attribute (\config -> { config | expandedRow = Just render })


rowTone : (row -> Maybe Tone) -> Attribute id row msg
rowTone toTone =
    Attribute (\config -> { config | rowTone = Just toTone })


rowDisabled : (row -> Bool) -> Attribute id row msg
rowDisabled isDisabled =
    Attribute (\config -> { config | rowDisabled = Just isDisabled })


{-| Your own buttons at the right end of the toolbar, next to the table's own
tools.
-}
toolbarActions : List (Html msg) -> Attribute id row msg
toolbarActions value =
    Attribute (\config -> { config | toolbarActions = value })


onRefresh : msg -> Attribute id row msg
onRefresh msg =
    Attribute (\config -> { config | onRefresh = Just msg })


onRetry : msg -> Attribute id row msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


exportCsv : String -> Attribute id row msg
exportCsv filename =
    Attribute (\config -> { config | export = Just filename })


csvSeparator : Char -> Attribute id row msg
csvSeparator value =
    Attribute (\config -> { config | csvSeparator = Just value })


columnChooser : Attribute id row msg
columnChooser =
    Attribute (\config -> { config | columnChooser = True })


densityToggle : Attribute id row msg
densityToggle =
    Attribute (\config -> { config | densityToggle = True })


pageSizes : List Int -> Attribute id row msg
pageSizes value =
    Attribute (\config -> { config | pageSizes = value })


rangeText : (Int -> Int -> Int -> String) -> Attribute id row msg
rangeText words =
    Attribute (\config -> { config | rangeText = Just words })


unpaged : Attribute id row msg
unpaged =
    Attribute (\config -> { config | paged = False })


virtual : Attribute id row msg
virtual =
    Attribute (\config -> { config | virtual = True })


{-| A server table that scrolls over blocks of rows the application loads as they
come into view (`Klar.Table.serverScroll`). It draws the rows in view only, has
no pagination, and its rows come from the blocks (`remote` is not used and
`server` is turned off, whichever comes first). The freshness of its rows (a
refresh on its way, a refresh that failed) comes from the blocks.
-}
serverScroll : Blocks row -> Attribute id row msg
serverScroll value =
    Attribute
        (\config ->
            let
                freshness =
                    Blocks.freshness value
            in
            { config
                | blocks = Just value
                , server = Nothing
                , virtual = True
                , paged = False
                , freshness = freshness
                , refreshing = Freshness.busy freshness
            }
        )


{-| Groups the rows of a client table by the text of a column, one level
(`Klar.Table.groupBy`; the paging is in `Processing.groupedPage`).
-}
groupBy : ColumnId -> Attribute id row msg
groupBy (ColumnId colId) =
    Attribute (\config -> { config | groupBy = Just colId })


{-| The order of the groups of `groupBy`: by the rank of a group's first row,
lower first, ties by name (`Klar.Table.groupOrder`).
-}
groupOrder : (row -> Int) -> Attribute id row msg
groupOrder rank =
    Attribute (\config -> { config | groupOrder = Just rank })


{-| A subtotal row at the end of each open group (`Klar.Table.groupSubtotals`).
-}
groupSubtotals : Attribute id row msg
groupSubtotals =
    Attribute (\config -> { config | groupSubtotals = True })


{-| The application's keys on the focused data row (`Klar.Table.onKey`).
-}
onKey : List { keys : Notation.Keys, label : String, onPress : row -> msg } -> Attribute id row msg
onKey bindings =
    Attribute (\config -> { config | rowKeys = bindings })


resizable : Attribute id row msg
resizable =
    Attribute (\config -> { config | resizable = True })


columnMenu : Attribute id row msg
columnMenu =
    Attribute (\config -> { config | columnMenu = True })


multiSort : Attribute id row msg
multiSort =
    Attribute (\config -> { config | multiSort = True })


{-| Gives every second row a light gray background.
-}
zebra : Attribute id row msg
zebra =
    Attribute (\config -> { config | zebra = True })


maxHeight : Int -> Attribute id row msg
maxHeight px =
    Attribute (\config -> { config | maxHeight = Just px })


fillHeight : Attribute id row msg
fillHeight =
    Attribute (\config -> { config | fillHeight = True })


emptyState : List (EmptyState.Attribute msg) -> Attribute id row msg
emptyState value =
    Attribute (\config -> { config | emptyState = value })


noMatchState : List (EmptyState.Attribute msg) -> Attribute id row msg
noMatchState value =
    Attribute (\config -> { config | noMatchState = value })
