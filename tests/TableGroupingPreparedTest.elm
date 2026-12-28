module TableGroupingPreparedTest exposing (suite)

{-| `groupBy` over prepared rows (`remotePrepared`) reads the group texts that
`prepareRows` kept, instead of formatting every matching row on each view: the
groups, their rows, the paging and the virtual window are the same as over the
plain rows, also for a column with too many texts to keep.
-}

import Array
import Dict
import Expect
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Table.Columns as Columns
import Klar.Table.Config as Config
import Klar.Table.Processing as Processing
import Klar.Table.Rows as Rows
import Klar.Table.State as State
import Klar.Table.Types exposing (Attribute, Column(..), ColumnId(..), Data, Direction(..), Model, Rows(..), State(..), VisualRow)
import Set
import Test exposing (Test, describe, test)


type alias Item =
    { name : String, status : String, qty : Int }


{-| Texts that differ only a little are different groups: a trailing space, an
accent, a no-break space, an empty text.
-}
statuses : List String
statuses =
    [ "open", "done", "late", "", "Åpen", "open ", "on\u{00A0}hold", "done" ]


items : List Item
items =
    List.range 0 59
        |> List.map
            (\i ->
                { name = "item " ++ String.fromInt i
                , status = List.drop (modBy (List.length statuses) (i * 7)) statuses |> List.head |> Maybe.withDefault "?"
                , qty = modBy 11 (i * 5)
                }
            )


columns : List (Column Item msg)
columns =
    [ Columns.text (ColumnId "name") "Name" .name []
    , Columns.text (ColumnId "status") "Status" .status []
    , Columns.int (ColumnId "qty") "Qty" .qty []
    ]


type alias Outcome =
    { visual : List VisualRow
    , pageRows : List String
    , first : Int
    , rowCount : Int
    , page : Int
    , pageCount : Int
    , offset : Int
    , pagedTotal : Int
    , visualOffset : Int
    , allRows : Int
    , total : Int
    , matching : List String
    , groupOpen : List String
    , groupEmpty : List String
    , keyPositions : List Int
    , dataBefore : List Int
    , openRows : List ( Int, String )
    }


outcome : Data Item -> Outcome
outcome data =
    { visual = Array.toList data.visual
    , pageRows = List.map .name data.pageRows
    , first = data.first
    , rowCount = data.rowCount
    , page = data.page
    , pageCount = data.pageCount
    , offset = data.offset
    , pagedTotal = data.pagedTotal
    , visualOffset = data.visualOffset
    , allRows = data.allRows
    , total = data.total
    , matching = List.map .name (data.matchingRows ())
    , groupOpen = List.map .name (data.groupRows "open")
    , groupEmpty = List.map .name (data.groupRows "")
    , keyPositions = List.map data.keyPosition (List.range 0 80)
    , dataBefore = List.map data.dataBefore (List.range 0 80)
    , openRows = List.map (Tuple.mapSecond .name) (data.openRows ())
    }


{-| The table over these rows, plain (`remote`) or prepared (`remotePrepared`).
-}
run : Bool -> List Item -> List (Attribute () Item msg) -> (Model -> Model) -> Data Item
run prepared rows attributes change =
    let
        source =
            if prepared then
                Config.remotePrepared (Remote.Loaded (Rows.prepareRows Locale.default columns (Array.fromList rows)))

            else
                Config.remote (Remote.Loaded rows)

        config =
            Config.configure (Config.columns columns :: source :: attributes)

        plainColumns =
            List.map (\(Column col) -> col) columns

        (State model) =
            State.init "items"
    in
    Processing.process config (change model) plainColumns plainColumns


same : String -> List (Attribute () Item msg) -> (Model -> Model) -> Test
same name attributes change =
    test name <|
        \_ ->
            Expect.equal
                (outcome (run False items attributes change))
                (outcome (run True items attributes change))


byStatus : Attribute () Item msg
byStatus =
    Config.groupBy (ColumnId "status")


sorted : String -> Direction -> Model -> Model
sorted column direction model =
    { model | sort = [ ( column, direction ) ] }


suite : Test
suite =
    describe "groupBy over prepared rows"
        [ test "the prepared rows keep the texts of a searched column with few of them" <|
            \_ ->
                let
                    (Rows prep) =
                        Rows.prepareRows Locale.default columns (Array.fromList items)
                in
                Dict.get "status" prep.groupTexts
                    |> Maybe.map (\texts -> ( Array.length texts.names, Array.length texts.codes ))
                    |> Expect.equal (Just ( 7, 60 ))
        , test "the search over prepared rows finds what it found before" <|
            \_ ->
                Expect.equal
                    (List.map .name (run False items [] (\model -> { model | search = "apen" })).pageRows)
                    (List.map .name (run True items [] (\model -> { model | search = "apen" })).pageRows)
        , describe "the same groups as over the plain rows"
            [ same "without a sort" [ byStatus ] identity
            , same "sorted by another column" [ byStatus ] (sorted "qty" Ascending)
            , same "sorted by the group column, descending" [ byStatus ] (sorted "status" Descending)
            , same "sorted by the group column, ascending" [ byStatus ] (sorted "status" Ascending)
            , same "with a filter and a search" [ byStatus, Config.rowFilter (\item -> item.qty > 3) ] (\model -> { model | search = "1" })
            , same "with collapsed groups" [ byStatus ] (\model -> { model | collapsedGroups = Set.fromList [ "open", "" ] } |> sorted "qty" Descending)
            , same "on the second page" [ byStatus ] (\model -> { model | pageSize = 7, page = 2 } |> sorted "qty" Ascending)
            , same "on the last page" [ byStatus ] (\model -> { model | pageSize = 7, page = 9 })
            , same "in a virtual table scrolled down" [ byStatus, Config.virtual ] (\model -> { model | scroll = 400 })
            ]
        , describe "a column with too many texts to keep"
            [ test "is not kept" <|
                \_ ->
                    let
                        many =
                            List.range 0 (Rows.maxGroupTexts + 5) |> List.map (\i -> { name = "n" ++ String.fromInt i, status = "open", qty = i })

                        (Rows prep) =
                            Rows.prepareRows Locale.default columns (Array.fromList many)
                    in
                    Expect.equal ( Dict.member "name" prep.groupTexts, Dict.member "status" prep.groupTexts ) ( False, True )
            , test "groups the same all the same" <|
                \_ ->
                    let
                        many =
                            List.range 0 (Rows.maxGroupTexts + 5)
                                |> List.map (\i -> { name = "n" ++ String.fromInt (modBy 1003 i), status = "open", qty = i })

                        byName =
                            [ Config.groupBy (ColumnId "name") ]

                        change =
                            \model -> { model | pageSize = 50, page = 3 }
                    in
                    Expect.equal
                        (outcome (run False many byName change))
                        (outcome (run True many byName change))
            ]
        ]
