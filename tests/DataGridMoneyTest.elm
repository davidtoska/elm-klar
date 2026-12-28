module DataGridMoneyTest exposing (suite)

{-| `Klar.DataGrid.moneyIn`, an amount in the currency of its row, and
`Klar.DataGrid.computedMoney`, an amount worked out from the row as it is being edited.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Currency, Money)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Line =
    { id : String, quantity : Maybe Float, currency : Currency, price : Maybe Money, saved : Maybe Money }


amount : Currency -> Int -> Maybe Money
amount =
    Money.fromMinor


lines : List Line
lines =
    [ { id = "a", quantity = Just 2, currency = Money.nok, price = amount Money.nok 1000, saved = amount Money.nok 2000 }
    , { id = "b", quantity = Just 3, currency = Money.eur, price = amount Money.eur 500, saved = amount Money.eur 1500 }
    , { id = "c", quantity = Nothing, currency = Money.nok, price = Nothing, saved = Nothing }
    , { id = "d", quantity = Nothing, currency = Money.nok, price = Nothing, saved = Nothing }
    ]


currencyIds : Ids Currency
currencyIds =
    Ids.make { toKey = Money.currencyCode, fromKey = Money.currency }


quantity : Grid.ColumnId
quantity =
    Grid.columnId "quantity"


currency : Grid.ColumnId
currency =
    Grid.columnId "currency"


price : Grid.ColumnId
price =
    Grid.columnId "price"


total : Grid.ColumnId
total =
    Grid.columnId "total"


saved : Grid.ColumnId
saved =
    Grid.columnId "saved"


lineTotal : Line -> Maybe Money
lineTotal line =
    Maybe.map2 (\count each -> Money.multiply (round count) each) line.quantity line.price |> Maybe.andThen Result.toMaybe


type alias How =
    { locale : Locale
    , footer : Grid.Column Line -> Grid.Column Line

    -- what a changed currency does to the row's own price
    , moved : Currency -> Maybe Money -> Maybe Money
    , extra : List (Grid.Attribute String Line Grid.Msg)
    }


plain : How
plain =
    { locale = Locale.en, footer = Grid.footerSum, moved = \_ own -> own, extra = [] }


attributesFor : How -> List Line -> List (Grid.Attribute String Line Grid.Msg)
attributesFor how rows =
    [ Grid.ariaLabel "Purchase"
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded rows)
    , Grid.settings (Settings.withLocale how.locale Settings.default)
    , Grid.columns
        [ Grid.number quantity { header = "Quantity", get = .quantity, set = \v l -> { l | quantity = v } } |> Grid.whole
        , currencyColumn how
        , priceColumn how
        , totalColumn how
        , Grid.money Money.nok saved { header = "Saved", get = .saved, set = \v l -> { l | saved = v } } |> Grid.readOnly
        ]
    ]
        ++ how.extra


currencyColumn : How -> Grid.Column Line
currencyColumn how =
    Grid.choice currencyIds
        currency
        { header = "Currency"
        , options = List.map (\c -> Select.option c (Money.currencyCode c)) [ Money.nok, Money.eur, Money.jpy ]
        , get = .currency >> Just
        , set =
            \v l ->
                let
                    next =
                        Maybe.withDefault l.currency v
                in
                { l | currency = next, price = how.moved next l.price }
        }
        |> Grid.required


priceColumn : How -> Grid.Column Line
priceColumn how =
    Grid.moneyIn .currency price { header = "Price", get = .price, set = \v l -> { l | price = v } } |> how.footer


totalColumn : How -> Grid.Column Line
totalColumn how =
    Grid.computedMoney total { header = "Total", get = lineTotal } |> how.footer


attributes : List (Grid.Attribute String Line Grid.Msg)
attributes =
    attributesFor plain lines


start : Grid.State String
start =
    Grid.init "purchase"


view : Grid.State String -> Html Grid.Msg
view =
    Grid.view identity attributes


write : List ( String, Grid.ColumnId, String ) -> Grid.State String -> Grid.State String
write cells =
    Grid.setCells attributes (List.map (\( id, column, text ) -> { id = id, column = column, text = text }) cells)


cellIn : Html msg -> String -> Grid.ColumnId -> Query.Single msg
cellIn html row column =
    html |> Query.fromHtml |> Query.find [ S.id (Grid.cellId Ids.string start row column) ]


shows : String -> Grid.ColumnId -> String -> Grid.State String -> Expect.Expectation
shows row column text state =
    cellIn (view state) row column |> Query.has [ S.text text ]


footerOf : How -> Int -> Grid.State String -> Query.Single Grid.Msg
footerOf how index state =
    Grid.view identity (attributesFor how lines) state
        |> Query.fromHtml
        |> Query.findAll [ S.class "klar-data-grid__total" ]
        |> Query.index index


after : String -> Grid.State String -> Maybe Line
after id state =
    Grid.changes attributes state |> List.filter (\c -> c.id == id) |> List.head |> Maybe.map .after


on : String -> Grid.ColumnId -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
on row column event state =
    cellIn (view state) row column
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


key : { shift : Bool, mod : Bool } -> String -> ( String, Encode.Value )
key mods name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool mods.mod )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool mods.shift )
            , ( "altKey", Encode.bool False )
            ]
        )


paste : String -> Grid.State String -> Result String (Grid.State String)
paste text state =
    view state
        |> Query.fromHtml
        |> Query.find [ S.class "klar-data-grid__clipboard" ]
        |> Event.simulate
            (Event.custom "input"
                (Encode.object [ ( "inputType", Encode.string "insertFromPaste" ), ( "target", Encode.object [ ( "value", Encode.string text ) ] ) ])
            )
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


problems : Grid.State String -> List ( String, String )
problems state =
    Grid.problems attributes state |> List.map (\p -> ( p.id, p.typed ))


suite : Test
suite =
    describe "Klar.DataGrid money by row"
        [ describe "moneyIn"
            [ test "a cell shows its amount with the code" <|
                \_ -> Expect.all [ shows "a" price "NOK\u{00A0}10.00", shows "b" price "EUR\u{00A0}5.00" ] start
            , test "a typed text is read in the currency of its row" <|
                \_ ->
                    write [ ( "b", price, "12.5" ) ] start
                        |> after "b"
                        |> Maybe.andThen .price
                        |> Expect.equal (amount Money.eur 1250)
            , test "the decimals are those of the row's currency" <|
                \_ ->
                    write [ ( "a", currency, "JPY" ), ( "a", price, "12.50" ), ( "b", price, "12.50" ) ] start
                        |> problems
                        |> Expect.equal [ ( "a", "12.50" ) ]
            , test "the currency is the one typed in the same grid" <|
                \_ ->
                    write [ ( "c", currency, "EUR" ), ( "c", price, "7" ) ] start
                        |> after "c"
                        |> Maybe.map (\line -> ( line.currency, line.price ))
                        |> Expect.equal (Just ( Money.eur, amount Money.eur 700 ))
            , test "a changed currency reads the typed text again, and changes no digit of it" <|
                \_ ->
                    let
                        typed =
                            write [ ( "a", price, "12.50" ) ] start

                        inYen =
                            write [ ( "a", currency, "JPY" ) ] typed

                        inEuro =
                            write [ ( "a", currency, "EUR" ) ] inYen
                    in
                    Expect.all
                        [ \_ -> after "a" typed |> Maybe.andThen .price |> Expect.equal (amount Money.nok 1250)
                        , \_ -> problems inYen |> Expect.equal [ ( "a", "12.50" ) ]
                        , \_ -> shows "a" price "12.50" inYen
                        , \_ -> after "a" inEuro |> Maybe.andThen .price |> Expect.equal (amount Money.eur 1250)
                        ]
                        ()
            , test "the row's own amount keeps its currency when the row's changes, and is no change" <|
                \_ ->
                    let
                        state =
                            write [ ( "a", currency, "EUR" ) ] start
                    in
                    Expect.all
                        [ shows "a" price "NOK\u{00A0}10.00"
                        , after "a" >> Maybe.andThen .price >> Expect.equal (amount Money.nok 1000)
                        , Grid.changes attributes >> List.map .columns >> Expect.equal [ [ currency ] ]
                        , problems >> Expect.equal []
                        ]
                        state
            , test "unless the currency column's set says otherwise: the grid shows that at once" <|
                \_ ->
                    let
                        emptied =
                            attributesFor { plain | moved = \_ _ -> Nothing } lines
                    in
                    cellIn (Grid.view identity emptied (Grid.setCells emptied [ { id = "a", column = currency, text = "EUR" } ] start)) "a" price
                        |> Query.hasNot [ S.text "NOK\u{00A0}10.00" ]
            , test "a price typed with a new currency is kept, whichever column comes first" <|
                \_ ->
                    let
                        columnsIn order =
                            attributesFor { plain | moved = \_ _ -> Nothing } lines
                                ++ [ Grid.columns (List.map (\column -> column { plain | moved = \_ _ -> Nothing }) order) ]

                        read order cells =
                            let
                                attrs =
                                    columnsIn order

                                state =
                                    Grid.setCells attrs (List.map (\( column, text ) -> { id = "a", column = column, text = text }) cells) start
                            in
                            ( Grid.changes attrs state |> List.map (\change -> ( change.columns, change.after.price ))
                            , cellIn (Grid.view identity attrs state) "a" total |> Query.has [ S.text "EUR\u{00A0}25.00" ]
                            )

                        both =
                            [ ( currency, "EUR" ), ( price, "12.50" ) ]
                    in
                    Expect.all
                        [ \_ -> read [ currencyColumn, priceColumn, totalColumn ] both |> Tuple.first |> Expect.equal [ ( [ currency, price ], amount Money.eur 1250 ) ]
                        , \_ -> read [ priceColumn, currencyColumn, totalColumn ] both |> Tuple.first |> Expect.equal [ ( [ price, currency ], amount Money.eur 1250 ) ]
                        , \_ -> read [ priceColumn, totalColumn, currencyColumn ] both |> Tuple.second
                        , \_ -> read [ priceColumn, currencyColumn, totalColumn ] [ ( currency, "EUR" ) ] |> Tuple.first |> Expect.equal [ ( [ currency ], Nothing ) ]
                        ]
                        ()
            , test "the code of another currency is a problem, never an amount of the row's currency" <|
                \_ -> write [ ( "b", price, "NOK 7" ), ( "a", price, "NOK 7" ) ] start |> problems |> Expect.equal [ ( "b", "NOK 7" ) ]
            , test "a paste over the currency and the price reads both, and is one undo step" <|
                \_ ->
                    let
                        pasted =
                            on "c" currency Event.focus start |> Result.andThen (paste "EUR\t7\nJPY\t700")
                    in
                    Expect.all
                        [ \_ ->
                            pasted
                                |> Result.map (\state -> List.map (\id -> after id state |> Maybe.andThen .price) [ "c", "d" ])
                                |> Expect.equal (Ok [ amount Money.eur 700, amount Money.jpy 700 ])
                        , \_ -> pasted |> Result.map (Grid.undo >> Grid.changes attributes) |> Expect.equal (Ok [])
                        ]
                        ()
            , test "filled down, an amount with its code is a problem in a row of another currency" <|
                \_ ->
                    on "a" price Event.focus start
                        |> Result.andThen (on "a" price (key { shift = True, mod = False } "ArrowDown"))
                        |> Result.andThen (on "b" price (key { shift = True, mod = False } "ArrowDown"))
                        |> Result.andThen (on "c" price (key { shift = False, mod = True } "d"))
                        |> Result.map (\state -> ( problems state, after "c" state |> Maybe.andThen .price ))
                        |> Expect.equal (Ok ( [ ( "b", "NOK\u{00A0}10.00" ) ], amount Money.nok 1000 ))
            , test "undo of the currency gives the typed price its first meaning back" <|
                \_ ->
                    write [ ( "a", price, "12.50" ) ] start
                        |> write [ ( "a", currency, "JPY" ) ]
                        |> Grid.undo
                        |> after "a"
                        |> Maybe.andThen .price
                        |> Expect.equal (amount Money.nok 1250)
            , test "after a save the rows hold the texts, and nothing is typed" <|
                \_ ->
                    let
                        state =
                            write [ ( "a", currency, "EUR" ), ( "a", price, "7" ) ] start

                        held =
                            List.map (\line -> after line.id state |> Maybe.withDefault line) lines
                    in
                    Grid.accept (attributesFor plain held) state
                        |> Grid.changes (attributesFor plain held)
                        |> Expect.equal []
            , test "a currency changed while the save was on its way keeps the typed price" <|
                \_ ->
                    let
                        sent =
                            write [ ( "a", price, "7" ) ] start

                        held =
                            List.map (\line -> after line.id sent |> Maybe.withDefault line) lines
                    in
                    write [ ( "a", currency, "EUR" ) ] sent
                        |> Grid.accept (attributesFor plain held)
                        |> Grid.changes (attributesFor plain held)
                        |> List.map (\change -> ( change.columns, change.after.price ))
                        |> Expect.equal [ ( [ currency, price ], amount Money.eur 700 ) ]
            , test "the server's problem shows while the cell holds what was sent" <|
                \_ ->
                    let
                        state =
                            write [ ( "b", price, "7" ) ] start

                        refused =
                            Grid.rejected attributes (after "b" state |> Maybe.map (\row -> [ { row = row, column = price, problem = "Too high" } ]) |> Maybe.withDefault []) state
                    in
                    Expect.all
                        [ \_ -> problems refused |> Expect.equal [ ( "b", "7" ) ]
                        , \_ -> write [ ( "b", currency, "NOK" ) ] refused |> problems |> Expect.equal []
                        ]
                        ()
            ]
        , describe "footers of several currencies"
            [ test "one sum for each, in the order of the codes" <|
                \_ -> footerOf plain 2 start |> Query.has [ S.text "EUR\u{00A0}5.00 · NOK\u{00A0}10.00" ]
            , test "a typed amount counts in the currency of its row now" <|
                \_ -> write [ ( "a", currency, "EUR" ), ( "a", price, "7" ) ] start |> footerOf plain 2 |> Query.has [ S.text "EUR\u{00A0}12.00" ]
            , test "one average for each" <|
                \_ -> write [ ( "c", price, "25" ) ] start |> footerOf { plain | footer = Grid.footerAverage } 2 |> Query.has [ S.text "EUR\u{00A0}5.00 · NOK\u{00A0}17.50" ]
            , test "in Norwegian" <|
                \_ -> footerOf { plain | locale = Locale.nb } 2 start |> Query.has [ S.text (String.join " · " (List.filterMap (Maybe.map (Money.toString Locale.nb)) [ amount Money.eur 500, amount Money.nok 1000 ])) ]
            , test "a dash without an amount" <|
                \_ -> write [ ( "a", price, "" ), ( "b", price, "" ) ] start |> footerOf plain 2 |> Query.has [ S.text "–" ]
            ]
        , describe "computedMoney"
            [ test "shows its amount with the code, on the side of the numbers" <|
                \_ -> cellIn (view start) "a" total |> Query.has [ S.text "NOK\u{00A0}20.00", S.class "klar-data-grid__cell--numeric" ]
            , test "follows the keys before anything is saved; a read-only money column does not" <|
                \_ ->
                    on "a" quantity (key { shift = False, mod = False } "4") start
                        |> Result.map (\state -> Expect.all [ shows "a" total "NOK\u{00A0}40.00", shows "a" saved "20.00" ] state)
                        |> Result.withDefault (Expect.fail "no key")
            , test "follows the currency and the price of the row" <|
                \_ -> write [ ( "a", currency, "EUR" ), ( "a", price, "7" ) ] start |> shows "a" total "EUR\u{00A0}14.00"
            , test "a text the rules refuse counts with the row's own value" <|
                \_ -> write [ ( "a", quantity, "1.5" ) ] start |> shows "a" total "NOK\u{00A0}20.00"
            , test "undo brings the total back" <|
                \_ -> write [ ( "a", quantity, "4" ) ] start |> Grid.undo |> shows "a" total "NOK\u{00A0}20.00"
            , test "the sum in the footer follows, exact" <|
                \_ -> write [ ( "a", quantity, "4" ), ( "a", price, "0.10" ) ] start |> footerOf plain 3 |> Query.has [ S.text "EUR\u{00A0}15.00 · NOK\u{00A0}0.40" ]
            , test "also in a virtual grid" <|
                \_ ->
                    write [ ( "a", quantity, "4" ) ] start
                        |> footerOf { plain | extra = [ Grid.virtual ] } 3
                        |> Query.has [ S.text "EUR\u{00A0}15.00 · NOK\u{00A0}40.00" ]
            , test "it is read-only and never in changes" <|
                \_ ->
                    let
                        state =
                            write [ ( "a", total, "99" ), ( "a", quantity, "4" ) ] start
                    in
                    Expect.all
                        [ \_ -> cellIn (view state) "a" total |> Query.has [ S.attribute (Attr.attribute "aria-readonly" "true") ]
                        , \_ -> Grid.changes attributes state |> List.map .columns |> Expect.equal [ [ quantity ] ]
                        ]
                        ()
            , test "a copy takes the amount as shown" <|
                \_ ->
                    write [ ( "a", quantity, "4" ) ] start
                        |> on "a" total Event.focus
                        |> Result.map (\state -> view state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__clipboard" ] |> Query.has [ S.attribute (Attr.value (amount Money.nok 4000 |> Maybe.map (Money.toString Locale.en) |> Maybe.withDefault "")) ])
                        |> Result.withDefault (Expect.fail "no focus")
            ]
        ]
