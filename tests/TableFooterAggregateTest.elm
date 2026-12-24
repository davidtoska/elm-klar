module TableFooterAggregateTest exposing (suite)

{-| The footer aggregates of `Klar.Table` besides the sum and the average:

  - `footerCount` counts the rows that have a value in the column;
  - `footerMin` and `footerMax` take the smallest and largest number, and for a
    money column the smallest and largest amount of each currency, compared
    exactly as `Money`;
  - a text column has no minimum or maximum (a dash);
  - the labels follow the locale of the table.

-}

import Expect
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
import Klar.Remote exposing (Remote(..))
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Table.Footer as Footer
import Support.Ids as Ids
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Table footer aggregates"
        [ countTests
        , numberTests
        , moneyTests
        , textTests
        , labelTests
        ]


type alias Line =
    { id : String
    , note : String
    , score : Maybe Float
    , amount : Money
    }


nok : Int -> Money
nok minor =
    Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok)


eur : Int -> Money
eur minor =
    Money.fromMinor Money.eur minor |> Maybe.withDefault (Money.zero Money.eur)


lines : List Line
lines =
    [ { id = "L-1", note = "first", score = Just 5, amount = nok 100000000000002 }
    , { id = "L-2", note = "", score = Nothing, amount = nok 100000000000001 }
    , { id = "L-3", note = "third", score = Just 2.5, amount = eur 700 }
    , { id = "L-4", note = "", score = Just 9, amount = eur 250 }
    ]


start : Table.State String
start =
    Table.init "lines"


lineTable : List (Table.Attribute String Line Table.Msg) -> Table.Column Line Table.Msg -> Query.Single Table.Msg
lineTable attributes column =
    Table.view identity
        ([ Table.columns [ Table.text (Table.columnId "id") "Line" .id [], column ]
         , Table.remote (Loaded lines)
         , Table.rowId Ids.strings .id
         , Table.ariaLabel "Lines"
         ]
            ++ attributes
        )
        start
        |> Query.fromHtml


scoreColumn : Table.ColumnAttribute Line Table.Msg -> Table.Column Line Table.Msg
scoreColumn footer =
    Table.text (Table.columnId "score") "Score" (\line -> Maybe.map String.fromFloat line.score |> Maybe.withDefault "") [ Table.sortMaybeNumber .score, footer ]


amountColumn : Table.ColumnAttribute Line Table.Msg -> Table.Column Line Table.Msg
amountColumn footer =
    Table.money (Table.columnId "amount") "Amount" .amount [ footer ]


noteColumn : Table.ColumnAttribute Line Table.Msg -> Table.Column Line Table.Msg
noteColumn footer =
    Table.text (Table.columnId "note") "Note" .note [ footer ]


{-| The label and the value the footer shows (the table has one footer column
besides the first, which shows nothing without a footer of its own).
-}
footerShows : Query.Single Table.Msg -> String -> String -> Expect.Expectation
footerShows view label value =
    view
        |> Query.find [ Selector.tag "tfoot" ]
        |> Expect.all
            [ Query.find [ Selector.class "klar-table__aggregate-label", Selector.text label ]
                >> Query.has [ Selector.text label ]
            , Query.find [ Selector.class "klar-table__aggregate" ]
                >> Query.has [ Selector.text value ]
            ]


en : Money -> String
en =
    Money.toString Locale.en


{-| An amount too wide for its column: it may break between the code and the number.
-}
onTwoLines : String -> String
onTwoLines =
    String.replace "\u{00A0}" " "


norwegian : List (Table.Attribute String Line Table.Msg)
norwegian =
    [ Table.settings (Settings.withLocale Locale.nb Settings.default) ]



-- COUNT


countTests : Test
countTests =
    describe "footerCount"
        [ test "counts the rows with a number, not those without" <|
            \_ -> footerShows (lineTable [] (scoreColumn Table.footerCount)) "Count" "3"
        , test "counts every row of a money column" <|
            \_ -> footerShows (lineTable [] (amountColumn Table.footerCount)) "Count" "4"
        , test "counts the rows whose text is not empty" <|
            \_ -> footerShows (lineTable [] (noteColumn Table.footerCount)) "Count" "2"
        ]



-- NUMBERS


numberTests : Test
numberTests =
    describe "footerMin and footerMax of numbers"
        [ test "the smallest number, skipping rows without one" <|
            \_ -> footerShows (lineTable [] (scoreColumn Table.footerMin)) "Min" "2.5"
        , test "the largest number" <|
            \_ -> footerShows (lineTable [] (scoreColumn Table.footerMax)) "Max" "9"
        ]



-- MONEY


moneyTests : Test
moneyTests =
    describe "footerMin and footerMax of money"
        [ test "a space between the word and the amount, for a screen reader and for copied text" <|
            \_ ->
                lineTable [] (amountColumn Table.footerSum)
                    |> Query.find [ Selector.tag "tfoot" ]
                    |> Query.findAll [ Selector.class "klar-table__cell" ]
                    |> Query.index 1
                    |> Query.has [ Selector.exactText " " ]
        , test "an amount that fits its column is the text of Money.toString" <|
            \_ -> Footer.breakableIn 144 (en (nok 969440)) |> Expect.equal (en (nok 969440))
        , test "one that may not fit breaks beside the currency code and nowhere in the number" <|
            \_ ->
                [ Locale.en, Locale.nb ]
                    |> List.map (\locale -> Footer.breakableIn 104 (Money.toString locale (nok -695262035)))
                    |> Expect.equal [ "−NOK 6,952,620.35", "−6\u{00A0}952\u{00A0}620,35 NOK" ]
        , test "the smallest amount of each currency, in the order of the codes" <|
            \_ ->
                footerShows (lineTable [] (amountColumn Table.footerMin))
                    "Min"
                    (en (eur 250) ++ " · " ++ onTwoLines (en (nok 100000000000001)))
        , test "the largest amount of each currency, exactly beyond what a Float keeps" <|
            \_ ->
                footerShows (lineTable [] (amountColumn Table.footerMax))
                    "Max"
                    (en (eur 700) ++ " · " ++ onTwoLines (en (nok 100000000000002)))
        ]



-- TEXT


textTests : Test
textTests =
    describe "footerMin and footerMax of text"
        [ test "a text column has no minimum" <|
            \_ -> footerShows (lineTable [] (noteColumn Table.footerMin)) "Min" "–"
        , test "a text column has no maximum" <|
            \_ -> footerShows (lineTable [] (noteColumn Table.footerMax)) "Max" "–"
        ]



-- LABELS


labelTests : Test
labelTests =
    describe "the labels"
        [ test "count is Antall in Norwegian" <|
            \_ -> footerShows (lineTable norwegian (scoreColumn Table.footerCount)) "Antall" "3"
        , test "min is Min in Norwegian" <|
            \_ -> footerShows (lineTable norwegian (scoreColumn Table.footerMin)) "Min" "2,5"
        , test "max is Maks in Norwegian" <|
            \_ -> footerShows (lineTable norwegian (scoreColumn Table.footerMax)) "Maks" "9"
        ]
