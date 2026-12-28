module TableDateTimeTest exposing (suite)

{-| `Table.dateTime`: a moment shown in the zone and the language of the table's
settings, sorted by the moment, exported as ISO 8601 in UTC and searched by the
text shown (also with prepared rows, which know only the locale).
-}

import Array
import Expect
import Html exposing (Html)
import Klar.Locale as Locale
import Klar.Remote exposing (Remote(..))
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Support.Ids as Ids
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type alias Order =
    { code : String, placedAt : Time.Posix }


orders : List Order
orders =
    [ -- 2026-10-20T14:05:00.000Z
      Order "A" (Time.millisToPosix 1792505100000)

    -- 2027-01-05T08:30:00.000Z
    , Order "B" (Time.millisToPosix 1799137800000)

    -- 2026-03-02T23:30:00.000Z, already 3 March two hours east of UTC
    , Order "C" (Time.millisToPosix 1772494200000)
    ]


placed : Table.ColumnId
placed =
    Table.columnId "placed"


columns : List (Table.Column Order Table.Msg)
columns =
    [ Table.text (Table.columnId "code") "Code" .code []
    , Table.dateTime placed "Placed" .placedAt []
    ]


{-| Two hours east of UTC.
-}
east : Settings -> Settings
east =
    Settings.withZone (Time.customZone 120 [])


norwegian : Settings
norwegian =
    Settings.default |> Settings.withLocale Locale.nb |> east


english : Settings
english =
    Settings.default |> east


orderTable : List (Table.Attribute String Order Table.Msg) -> Table.State String -> Html Table.Msg
orderTable attributes state =
    Table.view identity
        ([ Table.columns columns
         , Table.remote (Loaded orders)
         , Table.rowId Ids.strings .code
         , Table.ariaLabel "Orders"
         ]
            ++ attributes
        )
        state


start : Table.State String
start =
    Table.init "orders"


rowHas : Int -> List Selector.Selector -> Html Table.Msg -> Expect.Expectation
rowHas index selectors html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.id ("orders-row-" ++ String.fromInt index) ]
        |> Query.has selectors


suite : Test
suite =
    describe "Table.dateTime"
        [ test "a moment is written in the zone of the settings, in English" <|
            \_ ->
                orderTable [ Table.settings english ] start
                    |> rowHas 0 [ Selector.text "2026-10-20 16:05" ]
        , test "and in Norwegian, where the day may differ from the one in UTC" <|
            \_ ->
                orderTable [ Table.settings norwegian ] start
                    |> rowHas 2 [ Selector.text "03.03.2026 01:30" ]
        , test "the settings may come before the columns" <|
            \_ ->
                Table.view identity
                    [ Table.settings norwegian
                    , Table.columns columns
                    , Table.remote (Loaded orders)
                    , Table.rowId Ids.strings .code
                    , Table.ariaLabel "Orders"
                    ]
                    start
                    |> rowHas 0 [ Selector.text "20.10.2026 16:05" ]
        , test "without a zone the time is in UTC and says so" <|
            \_ ->
                orderTable [] start
                    |> rowHas 0 [ Selector.text "2026-10-20 14:05 UTC" ]
        , test "it sorts by the moment, not by the text: C, A, B ascending" <|
            \_ ->
                -- as text in Norwegian, 05.01.2027 (B) would come first
                orderTable [ Table.settings norwegian ] (Table.setSort [ ( placed, Table.Ascending ) ] start)
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-table__row" ]
                    |> Expect.all
                        [ Query.index 0 >> Query.has [ Selector.text "C" ]
                        , Query.index 1 >> Query.has [ Selector.text "A" ]
                        , Query.index 2 >> Query.has [ Selector.text "B" ]
                        ]
        , test "and B first descending" <|
            \_ ->
                orderTable [ Table.settings norwegian ] (Table.setSort [ ( placed, Table.Descending ) ] start)
                    |> rowHas 0 [ Selector.text "05.01.2027 10:30" ]
        , test "the search looks in the text shown, in the zone" <|
            \_ ->
                orderTable [ Table.settings norwegian, Table.searchable ] (Table.setSearch "03.03.2026" start)
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-table__row" ]
                    |> Query.count (Expect.equal 1)
        , test "also with prepared rows, which know only the locale" <|
            \_ ->
                Table.view identity
                    [ Table.columns columns
                    , Table.remotePrepared (Loaded (Table.prepareRows Locale.nb columns (Array.fromList orders)))
                    , Table.rowId Ids.strings .code
                    , Table.ariaLabel "Orders"
                    , Table.settings norwegian
                    , Table.searchable
                    ]
                    (Table.setSearch "01:30" start)
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-table__row" ]
                    |> Query.count (Expect.equal 1)
        , test "prepared rows keep their search index for the other columns" <|
            \_ ->
                -- the rows were prepared with a code column that reads "zzz": only a
                -- search through the prepared text finds that word, and "01:30" is
                -- only in the zoned text of C, read per row
                preparedTable [ Table.text (Table.columnId "code") "Code" (\_ -> "zzz") [], Table.dateTime placed "Placed" .placedAt [] ] "zzz 01:30"
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-table__row" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ Selector.text "C" ]
                        ]
        , test "with prepared rows, every word must be found in one column or the other" <|
            \_ ->
                preparedTable columns "a 01:30"
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-table__row" ]
                    |> Query.count (Expect.equal 0)
        , test "with prepared rows, words of both kinds find their row" <|
            \_ ->
                preparedTable columns "c 03.03.2026"
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-table__row" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ Selector.text "C" ]
                        ]
        , test "the CSV export writes ISO 8601 in UTC, whatever the zone and language" <|
            \_ ->
                let
                    click selectors state =
                        orderTable [ Table.settings norwegian, Table.exportCsv "orders.csv" ] state
                            |> Query.fromHtml
                            |> Query.find selectors
                            |> Event.simulate Event.click
                            |> Event.toResult
                in
                click [ Selector.id "orders-trigger-export" ] start
                    |> Result.map (\msg -> Tuple.first (Table.update msg start))
                    |> Result.andThen (click [ Selector.id "orders-popup-export-option-0" ])
                    |> Result.map (Debug.toString >> exportedPayload)
                    |> Expect.equal
                        (Ok
                            (Just
                                ("\"orders.csv\" "
                                    ++ Debug.toString "Code;Placed\u{000D}\nA;2026-10-20T14:05:00.000Z\u{000D}\nB;2027-01-05T08:30:00.000Z\u{000D}\nC;2026-03-02T23:30:00.000Z"
                                )
                            )
                        )
        ]


{-| A Norwegian table in the zone two hours east, its rows prepared with these
columns (with only the locale), searched for this text.
-}
preparedTable : List (Table.Column Order Table.Msg) -> String -> Html Table.Msg
preparedTable preparedWith search =
    Table.view identity
        [ Table.columns columns
        , Table.remotePrepared (Loaded (Table.prepareRows Locale.nb preparedWith (Array.fromList orders)))
        , Table.rowId Ids.strings .code
        , Table.ariaLabel "Orders"
        , Table.settings norwegian
        , Table.searchable
        ]
        (Table.setSearch search start)


{-| The file name and CSV text an export click carries, in the text of the
message: what follows `ExportClicked`, without the closing parentheses of the
constructors around it.
-}
exportedPayload : String -> Maybe String
exportedPayload text =
    case String.split "ExportClicked " text of
        [ _, rest ] ->
            Just (dropClosing rest)

        _ ->
            Nothing


dropClosing : String -> String
dropClosing text =
    if String.endsWith ")" text then
        dropClosing (String.dropRight 1 text)

    else
        text
