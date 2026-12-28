module DataGridTotalsTest exposing (suite)

{-| `Klar.DataGrid`: the footer row of totals (`sum`, `average`, `count`) over the
current values, the per-row read-only rule (`readOnlyWhen`) and a `choice` picked by
the start of its label (a code).
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Account
    = Bank
    | Cash
    | Sales


type alias Line =
    { id : String, account : Maybe Account, note : String, hours : Maybe Float, amount : Maybe Money, posted : Bool }


nok : Int -> Maybe Money
nok minor =
    Money.fromMinor Money.nok minor


lines : List Line
lines =
    [ { id = "l1", account = Just Bank, note = "Rent", hours = Just 0.1, amount = nok 100050, posted = True }
    , { id = "l2", account = Nothing, note = "", hours = Just 0.2, amount = nok 25000, posted = False }
    , { id = "l3", account = Just Sales, note = "Fee", hours = Nothing, amount = Nothing, posted = False }
    ]


accountIds : Ids.Ids Account
accountIds =
    Ids.list
        (\a ->
            case a of
                Bank ->
                    "bank"

                Cash ->
                    "cash"

                Sales ->
                    "sales"
        )
        [ Bank, Cash, Sales ]


account : Grid.ColumnId
account =
    Grid.columnId "account"


note : Grid.ColumnId
note =
    Grid.columnId "note"


hours : Grid.ColumnId
hours =
    Grid.columnId "hours"


amount : Grid.ColumnId
amount =
    Grid.columnId "amount"


attributesWith : Locale -> (Grid.Column Line -> Grid.Column Line) -> List (Grid.Attribute String Line Grid.Msg)
attributesWith locale hoursTotal =
    attributesOf locale hoursTotal lines


{-| The rows with l2 posted (locked) as well.
-}
postedLines : List Line
postedLines =
    List.map
        (\l ->
            if l.id == "l2" then
                { l | posted = True }

            else
                l
        )
        lines


attributesOf : Locale -> (Grid.Column Line -> Grid.Column Line) -> List Line -> List (Grid.Attribute String Line Grid.Msg)
attributesOf locale hoursTotal rows =
    [ Grid.ariaLabel "Journal"
    , Grid.settings (Settings.withLocale locale Settings.default)
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns
        [ Grid.choice accountIds
            account
            { header = "Account"
            , options = [ Select.option Bank "1920 Bank", Select.option Cash "1900 Cash", Select.option Sales "3000 Sales" ]
            , get = .account
            , set = \v l -> { l | account = v }
            }
            |> Grid.readOnlyWhen .posted
        , Grid.text note { header = "Note", get = .note, set = \v l -> { l | note = v } } |> Grid.footerCount
        , Grid.number hours { header = "Hours", get = .hours, set = \v l -> { l | hours = v } } |> hoursTotal
        , Grid.money Money.nok amount { header = "Amount", get = .amount, set = \v l -> { l | amount = v } } |> Grid.footerSum |> Grid.readOnlyWhen .posted
        ]
    ]


attributes : List (Grid.Attribute String Line Grid.Msg)
attributes =
    attributesWith Locale.en Grid.footerSum


{-| Apply a key to the element with this id, and the message to the state.
-}
press : List (Grid.Attribute String Line Grid.Msg) -> String -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
press attrs domId event state =
    Grid.view identity attrs state
        |> Query.fromHtml
        |> Query.find [ S.id domId ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


modKey : String -> ( String, Encode.Value )
modKey key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool True )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


focused : Grid.State String -> Maybe { row : String, column : Grid.ColumnId }
focused =
    Grid.focusedCell Ids.string


start : Grid.State String
start =
    Grid.init "journal"


footer : List (Grid.Attribute String Line Grid.Msg) -> Grid.State String -> Query.Single Grid.Msg
footer attrs state =
    Grid.view identity attrs state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__foot" ]


totalAt : Int -> List (Grid.Attribute String Line Grid.Msg) -> Grid.State String -> Query.Single Grid.Msg
totalAt index attrs state =
    footer attrs state |> Query.findAll [ S.class "klar-data-grid__total" ] |> Query.index index


cell : String -> Grid.ColumnId -> String
cell row column =
    Grid.cellId Ids.string start row column


keyDown : String -> ( String, Encode.Value )
keyDown key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


set : List { id : String, column : Grid.ColumnId, text : String } -> Grid.State String -> Grid.State String
set =
    Grid.setCells attributes


accountProblems : String -> List String
accountProblems typed =
    set [ { id = "l2", column = account, text = typed } ] start |> Grid.problems attributes |> List.map .problem


suite : Test
suite =
    describe "Klar.DataGrid totals and row rules"
        [ describe "footer totals"
            [ test "a footer rowgroup with one row after the body, counted in aria-rowcount" <|
                \_ ->
                    Grid.view identity attributes start
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ S.attribute (Attr.attribute "role" "grid") ] >> Query.has [ S.attribute (Attr.attribute "aria-rowcount" "5") ]
                            , Query.find [ S.class "klar-data-grid__foot" ] >> Query.has [ S.attribute (Attr.attribute "role" "rowgroup") ]
                            , Query.find [ S.class "klar-data-grid__row--foot" ] >> Query.has [ S.attribute (Attr.attribute "role" "row"), S.attribute (Attr.attribute "aria-rowindex" "5") ]
                            , Query.findAll [ S.class "klar-data-grid__total" ] >> Query.each (Query.has [ S.attribute (Attr.attribute "role" "gridcell"), S.attribute (Attr.attribute "aria-readonly" "true") ])
                            ]
            , test "no footer without a total" <|
                \_ ->
                    Grid.view identity (List.take 4 attributes ++ [ Grid.columns [ Grid.text note { header = "Note", get = .note, set = \v l -> { l | note = v } } ] ]) start
                        |> Query.fromHtml
                        |> Query.hasNot [ S.class "klar-data-grid__foot" ]
            , test "money is added exactly, in English" <|
                \_ ->
                    totalAt 3 attributes start |> Query.has [ S.text "Sum", S.text "1,250.50" ]
            , test "money in Norwegian" <|
                \_ ->
                    totalAt 3 (attributesWith Locale.nb Grid.footerSum) start |> Query.has [ S.text "Sum", S.text "1\u{00A0}250,50" ]
            , test "numbers at the decimals of the values (0.1 + 0.2 is 0.3)" <|
                \_ ->
                    totalAt 2 attributes start |> Query.has [ S.text "0.3" ]
            , test "average over the cells that are not empty, at the column's decimals, in Norwegian" <|
                \_ ->
                    totalAt 2 (attributesWith Locale.nb Grid.footerAverage) start |> Query.has [ S.text "Snitt", S.text "0,2" ]
            , test "average of whole numbers keeps one decimal, labelled as Klar.Table's (Avg)" <|
                \_ ->
                    totalAt 2 (attributesWith Locale.en Grid.footerAverage) (set [ { id = "l1", column = hours, text = "1" }, { id = "l2", column = hours, text = "2" } ] start)
                        |> Query.has [ S.text "Avg", S.text "1.5" ]
            , test "the value is an element of its own, apart from the label (the label gives way)" <|
                \_ ->
                    totalAt 3 attributes start |> Query.find [ S.class "klar-data-grid__total-value" ] |> Query.has [ S.text "1,250.50" ]
            , test "count of numbers by their value" <|
                \_ ->
                    totalAt 2 (attributesWith Locale.en Grid.footerCount) start |> Query.has [ S.text "Count", S.text "2" ]
            , test "count of the cells that are not empty" <|
                \_ ->
                    totalAt 1 attributes start |> Query.has [ S.text "Count", S.text "2" ]
            , test "the totals follow the edits, a refused text counting with the row's value" <|
                \_ ->
                    let
                        edited =
                            set [ { id = "l2", column = amount, text = "500" }, { id = "l3", column = amount, text = "abc" }, { id = "l3", column = hours, text = "1.25" } ] start
                    in
                    Expect.all
                        [ \s -> totalAt 3 attributes s |> Query.has [ S.text "1,500.50" ]
                        , \s -> totalAt 2 attributes s |> Query.has [ S.text "1.55" ]
                        ]
                        edited
            , test "a column with no total has an empty footer cell" <|
                \_ ->
                    totalAt 0 attributes start |> Query.children [] |> Query.count (Expect.equal 0)
            ]
        , describe "footer keys"
            [ test "the footer cells are focusable (no Tab stop) and named by their column" <|
                \_ ->
                    totalAt 3 attributes start |> Query.has [ S.id "journal_-_foot_-_amount", S.attribute (Attr.tabindex -1) ]
            , test "ArrowDown on the last row goes to the footer: the grid's focused cell stays" <|
                \_ ->
                    Ok start
                        |> Result.andThen (press attributes (cell "l3" hours) (keyDown "ArrowRight"))
                        |> Result.andThen (press attributes (cell "l3" amount) (keyDown "ArrowDown"))
                        |> Result.map focused
                        |> Expect.equal (Ok (Just { row = "l3", column = amount }))
            , test "Mod+End goes to the footer; without a footer to the last cell" <|
                \_ ->
                    Expect.all
                        [ \_ -> press attributes (cell "l1" account) (modKey "End") start |> Result.map focused |> Expect.equal (Ok Nothing)
                        , \_ ->
                            press (List.take 4 attributes ++ [ Grid.columns [ Grid.text note { header = "Note", get = .note, set = \v l -> { l | note = v } } ] ]) (cell "l1" note) (modKey "End") start
                                |> Result.map focused
                                |> Expect.equal (Ok (Just { row = "l3", column = note }))
                        ]
                        ()
            , test "ArrowUp in the footer goes back to the last row, in the same column" <|
                \_ ->
                    press attributes "journal_-_foot_-_hours" (keyDown "ArrowUp") start
                        |> Result.map focused
                        |> Expect.equal (Ok (Just { row = "l3", column = hours }))
            , test "Mod+Home in the footer goes to the first cell" <|
                \_ ->
                    press attributes "journal_-_foot_-_hours" (modKey "Home") start
                        |> Result.map focused
                        |> Expect.equal (Ok (Just { row = "l1", column = account }))
            , test "ArrowRight in the footer moves along it, leaving the grid's cell alone" <|
                \_ ->
                    press attributes "journal_-_foot_-_hours" (keyDown "ArrowRight") start
                        |> Result.map focused
                        |> Expect.equal (Ok Nothing)
            , test "a printable key in the footer is the browser's" <|
                \_ ->
                    Grid.view identity attributes start
                        |> Query.fromHtml
                        |> Query.find [ S.id "journal_-_foot_-_hours" ]
                        |> Event.simulate (keyDown "x")
                        |> Event.toResult
                        |> Expect.err
            ]
        , describe "readOnlyWhen"
            [ test "a cell whose row became read-only after an edit shows, counts and saves the row's value" <|
                \_ ->
                    let
                        typed =
                            set [ { id = "l2", column = amount, text = "500" } ] start

                        locked =
                            attributesOf Locale.en Grid.footerSum postedLines
                    in
                    Expect.all
                        [ \s -> Grid.view identity locked s |> Query.fromHtml |> Query.find [ S.id (cell "l2" amount) ] |> Query.has [ S.text "250.00" ]
                        , \s -> Grid.view identity locked s |> Query.fromHtml |> Query.find [ S.id (cell "l2" amount) ] |> Query.hasNot [ S.text "500" ]
                        , \s -> totalAt 3 locked s |> Query.has [ S.text "1,250.50" ]
                        , \s -> Grid.changes locked s |> Expect.equal []
                        ]
                        typed
            , test "the locked row's cell has the read-only cue" <|
                \_ ->
                    Grid.view identity attributes start
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.find [ S.id (cell "l1" amount) ] >> Query.has [ S.class "klar-data-grid__cell--read-only", S.attribute (Attr.attribute "aria-readonly" "true") ]
                            , Query.find [ S.id (cell "l2" amount) ] >> Query.hasNot [ S.class "klar-data-grid__cell--read-only" ]
                            ]
            , test "the header has no lock, since other rows can be edited" <|
                \_ ->
                    Grid.view identity attributes start
                        |> Query.fromHtml
                        |> Query.findAll [ S.class "klar-data-grid__read-only-mark" ]
                        |> Query.count (Expect.equal 0)
            , test "a key that would edit the locked cell says why" <|
                \_ ->
                    Grid.view identity attributes start
                        |> Query.fromHtml
                        |> Query.find [ S.id (cell "l1" amount) ]
                        |> Event.simulate (keyDown "Enter")
                        |> Event.toResult
                        |> Result.map (\msg -> Tuple.first (Grid.update msg start))
                        |> Result.map (\s -> Grid.view identity attributes s |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__status" ] |> Query.has [ S.text "Amount is read-only" ])
                        |> Result.withDefault (Expect.fail "no key handler")
            , test "setCells skips the locked cell" <|
                \_ ->
                    set [ { id = "l1", column = amount, text = "1" }, { id = "l2", column = amount, text = "2" } ] start
                        |> Grid.changes attributes
                        |> List.map .id
                        |> Expect.equal [ "l2" ]
            ]
        , describe "choice by the start of its label"
            [ test "the start of one label picks it (a code)" <|
                \_ ->
                    set [ { id = "l2", column = account, text = "30" } ] start
                        |> Grid.changes attributes
                        |> List.map (\c -> c.after.account)
                        |> Expect.equal [ Just Sales ]
            , test "a start two labels share is refused" <|
                \_ ->
                    accountProblems "19" |> Expect.equal [ "Several options start with this" ]
            , test "a whole label still picks it" <|
                \_ ->
                    set [ { id = "l2", column = account, text = "1900 cash" } ] start
                        |> Grid.changes attributes
                        |> List.map (\c -> c.after.account)
                        |> Expect.equal [ Just Cash ]
            , test "a disabled option named in full is refused, never another by its start" <|
                \_ ->
                    let
                        attrs =
                            List.take 4 attributes
                                ++ [ Grid.columns
                                        [ Grid.choice accountIds
                                            account
                                            { header = "Account"
                                            , options = [ Select.option Cash "Pa" |> Select.disabledOption, Select.option Sales "Paused" ]
                                            , get = .account
                                            , set = \v l -> { l | account = v }
                                            }
                                        ]
                                   ]
                    in
                    Grid.setCells attrs [ { id = "l2", column = account, text = "pa" } ] start
                        |> Grid.problems attrs
                        |> List.map .problem
                        |> Expect.equal [ "This option cannot be chosen" ]
            , test "no label starting so is refused as before" <|
                \_ ->
                    accountProblems "4000" |> Expect.equal [ "Choose one of the options" ]
            ]
        ]
