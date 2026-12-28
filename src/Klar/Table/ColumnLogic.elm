module Klar.Table.ColumnLogic exposing (..)

{-| Pure column visibility, sort keys and export values without table rendering.
-}

import Dict exposing (Dict)
import Klar.Locale as Locale exposing (Locale)
import Klar.Table.Sort as Sorting
import Klar.Table.Types exposing (ColumnConfig, Direction(..), Model, SortBy(..))


sortLevel : Locale -> Direction -> ColumnConfig row msg -> Maybe (Sorting.Level row)
sortLevel loc direction col =
    let
        descending =
            direction == Descending
    in
    case col.sortBy of
        SortByComparator comparator ->
            Just (Sorting.ByComparator descending comparator)

        _ ->
            sortKeyOf loc col |> Maybe.map (Sorting.ByKey descending)


{-| The sort key of a row in this column, for the columns that sort by a key.
-}
sortKeyOf : Locale -> ColumnConfig row msg -> Maybe (row -> Sorting.Key)
sortKeyOf loc col =
    case col.sortBy of
        SortByValue ->
            Just (\row -> Sorting.textKey loc (col.value loc row))

        SortByText toText ->
            Just (\row -> Sorting.textKey loc (toText row))

        SortByNumber toNumber ->
            Just (\row -> Sorting.numberKey (toNumber row))

        SortByComparator _ ->
            Nothing

        NotSortable ->
            Nothing


isSortable : ColumnConfig row msg -> Bool
isSortable col =
    case col.sortBy of
        NotSortable ->
            False

        _ ->
            True


hasFooter : ColumnConfig row msg -> Bool
hasFooter col =
    case col.footer of
        Just _ ->
            True

        Nothing ->
            False


findColumn : String -> List (ColumnConfig row msg) -> Maybe (ColumnConfig row msg)
findColumn colId allColumns =
    case allColumns of
        [] ->
            Nothing

        col :: rest ->
            if col.id == colId then
                Just col

            else
                findColumn colId rest


{-| The columns drawn, in the given order. `groupedBy` is the column the rows are
grouped by (`groupColumn`): while grouped it is hidden by default, since its group
row names the value, like a column that is `hiddenByDefault`. The user's own choice
(`model.visibility`, from the column chooser or `setColumnVisible`) still wins, and
when the grouping ends the column follows its declared default again. A column that
cannot be hidden (`alwaysVisible`) stays, and at least one column is always drawn.
-}
visibleColumns : Maybe String -> Model -> List (ColumnConfig row msg) -> List (ColumnConfig row msg)
visibleColumns groupedBy model allColumns =
    case List.filter (isShown groupedBy model) allColumns of
        [] ->
            -- Nothing left but the grouped column: draw it rather than one the person hid.
            case ( groupedBy, List.filter (isShown Nothing model) allColumns ) of
                ( Just _, (_ :: _) as ungrouped ) ->
                    ungrouped

                _ ->
                    List.take 1 allColumns

        shown ->
            shown


isShown : Maybe String -> Model -> ColumnConfig row msg -> Bool
isShown groupedBy model col =
    if col.hideable then
        Dict.get col.id model.visibility
            |> Maybe.withDefault (not col.hiddenByDefault && groupedBy /= Just col.id)

    else
        True


{-| The column the rows are grouped by: the id of `groupBy` in client mode (a
server table is never grouped), when a column has that id.
-}
groupColumn : Maybe Int -> Maybe String -> List (ColumnConfig row msg) -> Maybe String
groupColumn server groupBy allColumns =
    case ( server, groupBy ) of
        ( Nothing, Just colId ) ->
            findColumn colId allColumns |> Maybe.map .id

        _ ->
            Nothing


{-| The columns the search box looks in: the visible searchable columns, and the
column the rows are grouped by (`groupedBy`) when it is hidden, since its value
is still on screen on the group rows.
-}
searchedColumns : Maybe String -> List (ColumnConfig row msg) -> List (ColumnConfig row msg) -> List (ColumnConfig row msg)
searchedColumns groupedBy allColumns visible =
    let
        shown =
            List.filter .searchable visible
    in
    case groupedBy |> Maybe.andThen (\colId -> findColumn colId allColumns) of
        Just col ->
            if col.searchable && not (List.any (\c -> c.id == col.id) visible) then
                shown ++ [ col ]

            else
                shown

        Nothing ->
            shown


exportValue : Locale -> ColumnConfig row msg -> row -> String
exportValue loc col row =
    case col.export of
        Just toText ->
            toText loc row

        Nothing ->
            col.value loc row
