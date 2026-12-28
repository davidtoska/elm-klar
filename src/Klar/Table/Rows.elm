module Klar.Table.Rows exposing (..)

{-| Prepared row indexes and access to list-backed and prepared row sources.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Klar.Locale as Locale exposing (Locale)
import Klar.Table.ColumnLogic exposing (sortKeyOf, visibleColumns)
import Klar.Table.Filter exposing (searchTextOf)
import Klar.Table.Index as Index exposing (Index)
import Klar.Table.Numeric exposing (moneyTotals)
import Klar.Table.State exposing (init, search)
import Klar.Table.Types exposing (Column(..), ColumnConfig, Footer(..), GroupTexts, Rows(..), Source(..), State(..))


prepareRows : Locale -> List (Column row msg) -> Array row -> Rows row
prepareRows loc givenColumns array =
    let
        allColumns =
            List.map (\(Column col) -> col) givenColumns

        searched =
            (case init "" of
                State model ->
                    visibleColumns Nothing model allColumns
            )
                -- a column written in the zone (`Table.dateTime`) is left out: these rows
                -- know only the locale, so its text here would be in UTC. The table still
                -- searches the other columns here and reads that one per row
                -- (`Processing.processMatches`).
                |> List.filter (\col -> col.searchable && not (isZoned col))

        -- one pass formats the searched columns of each row once: the text to search
        -- in, and each column's text kept as a group number
        ( haystack, interned ) =
            if List.isEmpty searched then
                ( Nothing, [] )

            else
                Array.foldl
                    (\row ( texts, accs ) ->
                        let
                            values =
                                List.map (\col -> col.value loc row) searched
                        in
                        ( searchTextOf values :: texts, List.map2 intern values accs )
                    )
                    ( [], List.map (\_ -> Just emptyInterning) searched )
                    array
                    |> Tuple.mapFirst (List.reverse >> Array.fromList >> Just)

        withHaystack index =
            case haystack of
                Just texts ->
                    Index.withHaystack texts index

                Nothing ->
                    index
    in
    Rows
        { array = array
        , locale = loc
        , columnIds = List.map .id allColumns
        , searchIds = List.sort (List.map .id searched)
        , groupTexts =
            List.map2 (\col acc -> Maybe.map (\a -> ( col.id, groupTextsOf a )) acc) searched interned
                |> List.filterMap identity
                |> Dict.fromList
        , index =
            withHaystack <|
                Index.build array
                    { search = Nothing
                    , sorts = List.filterMap (\col -> sortKeyOf loc col |> Maybe.map (Tuple.pair col.id)) allColumns
                    , totals =
                        List.filterMap
                            (\col ->
                                -- a money column adds its amounts exactly in the footer instead
                                case ( col.footer, col.number, col.money ) of
                                    ( Just FooterSum, Just toNumber, Nothing ) ->
                                        Just ( col.id, toNumber )

                                    ( Just FooterAverage, Just toNumber, Nothing ) ->
                                        Just ( col.id, toNumber )

                                    _ ->
                                        Nothing
                            )
                            allColumns
                    }
        , moneyTotals =
            List.filterMap
                (\col ->
                    case ( col.footer, col.money ) of
                        ( Just FooterSum, Just toMoney ) ->
                            Just ( col.id, moneyTotals toMoney (Array.toList array) )

                        ( Just FooterAverage, Just toMoney ) ->
                            Just ( col.id, moneyTotals toMoney (Array.toList array) )

                        _ ->
                            Nothing
                )
                allColumns
                |> Dict.fromList
        }


isZoned : ColumnConfig row msg -> Bool
isZoned col =
    case col.zoned of
        Just _ ->
            True

        Nothing ->
            False


{-| A column with more distinct texts than this is not kept for grouping (an id, a
name, a time): a table grouped by it formats its texts on each view, as without
prepared rows. Grouping is for columns with a handful of values.
-}
maxGroupTexts : Int
maxGroupTexts =
    1000


{-| The texts of one column met so far: each distinct text has a number, in the
order met; `codes` holds the number of every row, the last row first.
-}
type alias Interning =
    { numbers : Dict String Int
    , count : Int
    , names : List String
    , codes : List Int
    }


emptyInterning : Interning
emptyInterning =
    { numbers = Dict.empty, count = 0, names = [], codes = [] }


{-| Keeps the text of the next row; a column that has had more than
`maxGroupTexts` distinct texts is given up (`Nothing`).
-}
intern : String -> Maybe Interning -> Maybe Interning
intern text acc =
    case acc of
        Nothing ->
            Nothing

        Just a ->
            case Dict.get text a.numbers of
                Just number ->
                    Just { a | codes = number :: a.codes }

                Nothing ->
                    if a.count >= maxGroupTexts then
                        Nothing

                    else
                        Just
                            { numbers = Dict.insert text a.count a.numbers
                            , count = a.count + 1
                            , names = text :: a.names
                            , codes = a.count :: a.codes
                            }


groupTextsOf : Interning -> GroupTexts
groupTextsOf a =
    { names = Array.fromList (List.reverse a.names)
    , codes = Array.fromList (List.reverse a.codes)
    }


{-| The texts of this column kept by the prepared rows for grouping, if they are
usable (`usablePrepared`) and the column is one of the searched ones with few
enough distinct texts.
-}
groupTextsFor : Locale -> List (ColumnConfig row msg) -> String -> Source row -> Maybe GroupTexts
groupTextsFor loc allColumns colId source =
    usablePrepared loc allColumns source
        |> Maybe.andThen (\(Rows prep) -> Dict.get colId prep.groupTexts)


rowsArray : Rows row -> Array row
rowsArray (Rows prep) =
    prep.array


sourceList : Source row -> List row
sourceList source =
    case source of
        FromList list ->
            list

        FromRows (Rows prep) ->
            Array.toList prep.array


sourceArray : Source row -> Array row
sourceArray source =
    case source of
        FromList list ->
            Array.fromList list

        FromRows (Rows prep) ->
            prep.array


{-| The prepared rows, if they were made for this locale and these columns.
-}
usablePrepared : Locale -> List (ColumnConfig row msg) -> Source row -> Maybe (Rows row)
usablePrepared loc allColumns source =
    case source of
        FromRows ((Rows prep) as prepared) ->
            if prep.locale == loc && prep.columnIds == List.map .id allColumns then
                Just prepared

            else
                Nothing

        FromList _ ->
            Nothing
