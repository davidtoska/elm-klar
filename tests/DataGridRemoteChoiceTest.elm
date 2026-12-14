module DataGridRemoteChoiceTest exposing (suite)

{-| `Klar.DataGrid.serverChoice` and `query`: a choice column whose options the server
finds as the user types. The grid says what to search for, reads a typed text against
the answer, ties a written text to the option it named, and says how the search stands.
-}

import Expect
import Html.Attributes
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S
import Time


type alias Line =
    { id : String, account : Maybe String, accountName : Maybe String, memo : String }


lines : List Line
lines =
    [ { id = "l1", account = Just "4000", accountName = Just "4000 Goods for resale", memo = "Order 1" }
    , { id = "l2", account = Just "6300", accountName = Just "6300 Rent", memo = "Order 2" }
    ]


account : Grid.ColumnId
account =
    Grid.columnId "account"


memo : Grid.ColumnId
memo =
    Grid.columnId "memo"


answer : List (Select.Option String)
answer =
    [ Select.option "1920" "1920 Operating bank account"
    , Select.option "1500" "1500 Customers"
    , Select.option "1501" "1501 Customers abroad" |> Select.disabledOption
    ]


{-| An answer to a later search, for another cell: a second label starts with "1920",
and one is named "Rent".
-}
broader : Remote (List (Select.Option String))
broader =
    Remote.Loaded
        [ Select.option "1920" "1920 Operating bank account"
        , Select.option "19200" "19200 Savings"
        , Select.option "6301" "Rent"
        ]


gridWith : Locale -> List Line -> Remote (List (Select.Option String)) -> List (Grid.Attribute String Line Grid.Msg)
gridWith locale rows options =
    [ Grid.ariaLabel "Journal"
    , Grid.settings (Settings.withLocale locale Settings.default)
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns
        [ Grid.serverChoice Ids.string
            account
            { header = "Account"
            , options = options
            , get = \row -> Maybe.map2 (\number name -> { value = number, label = name }) row.account row.accountName
            , set = \picked row -> { row | account = Maybe.map .value picked, accountName = Maybe.map .label picked }
            }
            |> Grid.required
        , Grid.text memo { header = "Memo", get = .memo, set = \v row -> { row | memo = v } }
        ]
    ]


attributes : Remote (List (Select.Option String)) -> List (Grid.Attribute String Line Grid.Msg)
attributes =
    gridWith Locale.en lines


start : Grid.State String
start =
    Grid.init "journal"


cellOf : String -> Grid.ColumnId -> String
cellOf row column =
    Grid.cellId Ids.string start row column


inputOf : String -> Grid.ColumnId -> String
inputOf row column =
    Grid.inputId Ids.string start row column


key : { ctrl : Bool, shift : Bool, alt : Bool } -> String -> ( String, Encode.Value )
key mods name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool mods.ctrl )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool mods.shift )
            , ( "altKey", Encode.bool mods.alt )
            ]
        )


plain : String -> ( String, Encode.Value )
plain =
    key { ctrl = False, shift = False, alt = False }


{-| Simulate an event on an element of the grid drawn with this answer, and apply it.
-}
on : Remote (List (Select.Option String)) -> String -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
on options domId event state =
    Grid.view identity (attributes options) state
        |> Query.fromHtml
        |> Query.find [ S.id domId ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


{-| Enter on a cell, then type a text into its text box.
-}
typingAt : String -> Remote (List (Select.Option String)) -> String -> Grid.State String -> Result String (Grid.State String)
typingAt row options text state =
    on options (cellOf row account) (plain "Enter") state
        |> Result.andThen (on options (inputOf row account) (Event.input text))


typing : Remote (List (Select.Option String)) -> String -> Result String (Grid.State String)
typing options text =
    typingAt "l1" options text start


{-| Type a text into l1's account cell and press Enter at once (no pause).
-}
committed : Remote (List (Select.Option String)) -> String -> Result String (Grid.State String)
committed options text =
    typing options text
        |> Result.andThen (on options (inputOf "l1" account) (plain "Enter"))


accountsOf : List (Grid.Attribute String Line Grid.Msg) -> Grid.State String -> List ( String, Maybe String, Maybe String )
accountsOf attrs state =
    Grid.changes attrs state |> List.map (\c -> ( c.id, c.after.account, c.after.accountName ))


problemsOf : List (Grid.Attribute String Line Grid.Msg) -> Grid.State String -> List ( String, String )
problemsOf attrs state =
    Grid.problems attrs state |> List.map (\p -> ( p.id, p.problem ))


statusOf : Locale -> Remote (List (Select.Option String)) -> Grid.State String -> Query.Single Grid.Msg
statusOf locale options state =
    Grid.view identity (gridWith locale lines options) state
        |> Query.fromHtml
        |> Query.find [ S.class "klar-data-grid__status" ]


l1At1920 : List ( String, Maybe String, Maybe String )
l1At1920 =
    [ ( "l1", Just "1920", Just "1920 Operating bank account" ) ]


failed : Remote (List (Select.Option String))
failed =
    Remote.Failed (Remote.problem Remote.network)


suite : Test
suite =
    describe "Klar.DataGrid.serverChoice"
        [ describe "reading a typed text"
            [ test "a whole label of the answer writes its value and label" <|
                \_ ->
                    Grid.setCells (attributes (Remote.Loaded answer)) [ { id = "l1", column = account, text = "1500 customers" } ] start
                        |> accountsOf (attributes (Remote.Loaded answer))
                        |> Expect.equal [ ( "l1", Just "1500", Just "1500 Customers" ) ]
            , test "the start of one label picks it, as a code (\"1920\")" <|
                \_ ->
                    Grid.setCells (attributes (Remote.Loaded answer)) [ { id = "l1", column = account, text = "1920" } ] start
                        |> accountsOf (attributes (Remote.Loaded answer))
                        |> Expect.equal l1At1920
            , test "a disabled option is not offered: its start picks the other one" <|
                \_ ->
                    Grid.setCells (attributes (Remote.Loaded answer)) [ { id = "l1", column = account, text = "150" } ] start
                        |> accountsOf (attributes (Remote.Loaded answer))
                        |> Expect.equal [ ( "l1", Just "1500", Just "1500 Customers" ) ]
            , test "the name of another row's option is read with no answer at all" <|
                \_ ->
                    Grid.setCells (attributes Remote.NotAsked) [ { id = "l1", column = account, text = "6300 Rent" } ] start
                        |> accountsOf (attributes Remote.NotAsked)
                        |> Expect.equal [ ( "l1", Just "6300", Just "6300 Rent" ) ]
            , test "a name the grid has never seen is a problem, kept as typed" <|
                \_ ->
                    Grid.setCells (attributes (Remote.Loaded answer)) [ { id = "l1", column = account, text = "9999 Nowhere" } ] start
                        |> problemsOf (attributes (Remote.Loaded answer))
                        |> Expect.equal [ ( "l1", "Choose one of the options" ) ]
            , test "an empty cell of a required column is a problem" <|
                \_ ->
                    Grid.setCells (attributes (Remote.Loaded answer)) [ { id = "l2", column = account, text = "" } ] start
                        |> problemsOf (attributes (Remote.Loaded answer))
                        |> Expect.equal [ ( "l2", "Required" ) ]
            ]
        , describe "a written text keeps the option it named"
            [ test "a code committed by its start stays when a later answer has a second label starting so" <|
                \_ ->
                    committed (Remote.Loaded answer) "1920"
                        |> Result.map (accountsOf (attributes broader))
                        |> Expect.equal (Ok l1At1920)
            , test "and when the next answer does not have it at all" <|
                \_ ->
                    committed (Remote.Loaded answer) "1920"
                        |> Result.map (accountsOf (attributes (Remote.Loaded [ Select.option "6800" "6800 Office supplies" ])))
                        |> Expect.equal (Ok l1At1920)
            , test "a text written with setCells keeps its option after the next search" <|
                \_ ->
                    Grid.setCells (attributes (Remote.Loaded answer)) [ { id = "l1", column = account, text = "1500 Customers" } ] start
                        |> accountsOf (attributes (Remote.Loaded []))
                        |> Expect.equal [ ( "l1", Just "1500", Just "1500 Customers" ) ]
            , test "a pasted text keeps its option after the next search" <|
                \_ ->
                    on (Remote.Loaded answer) (cellOf "l1" account) Event.focus start
                        |> Result.andThen
                            (\state ->
                                Grid.view identity (attributes (Remote.Loaded answer)) state
                                    |> Query.fromHtml
                                    |> Query.find [ S.class "klar-data-grid__clipboard" ]
                                    |> Event.simulate
                                        (Event.custom "input"
                                            (Encode.object
                                                [ ( "inputType", Encode.string "insertFromPaste" )
                                                , ( "target", Encode.object [ ( "value", Encode.string "1920" ) ] )
                                                ]
                                            )
                                        )
                                    |> Event.toResult
                                    |> Result.map (\msg -> Tuple.first (Grid.update msg state))
                            )
                        |> Result.map (accountsOf (attributes broader))
                        |> Expect.equal (Ok l1At1920)
            , test "a commit inside a range (Enter moves within it) keeps the option" <|
                \_ ->
                    on (Remote.Loaded answer) (cellOf "l1" account) Event.focus start
                        |> Result.andThen (on (Remote.Loaded answer) (cellOf "l1" account) (key { ctrl = False, shift = True, alt = False } "ArrowDown"))
                        |> Result.andThen
                            (\state ->
                                -- the focus is on l2 now, inside the range: F2 edits it
                                on (Remote.Loaded answer) (cellOf "l2" account) (plain "F2") state
                                    |> Result.andThen (on (Remote.Loaded answer) (inputOf "l2" account) (Event.input "1920"))
                                    |> Result.andThen (on (Remote.Loaded answer) (inputOf "l2" account) (plain "Enter"))
                            )
                        |> Result.map (accountsOf (attributes broader))
                        |> Expect.equal (Ok [ ( "l2", Just "1920", Just "1920 Operating bank account" ) ])
            , test "undo and redo bring the text back with its option" <|
                \_ ->
                    committed (Remote.Loaded answer) "1920"
                        |> Result.andThen (on (Remote.Loaded answer) (cellOf "l2" account) (key { ctrl = True, shift = False, alt = False } "z"))
                        |> Result.andThen (\state -> on (Remote.Loaded answer) (cellOf "l1" account) (key { ctrl = True, shift = False, alt = False } "y") state)
                        |> Result.map (accountsOf (attributes broader))
                        |> Expect.equal (Ok l1At1920)
            , test "accept after the save forgets the typed text" <|
                \_ ->
                    let
                        saved =
                            List.map
                                (\line ->
                                    if line.id == "l1" then
                                        { line | account = Just "1920", accountName = Just "1920 Operating bank account" }

                                    else
                                        line
                                )
                                lines
                    in
                    committed (Remote.Loaded answer) "1920"
                        |> Result.map (Grid.accept (gridWith Locale.en saved (Remote.Loaded [])))
                        |> Result.map (Grid.changes (gridWith Locale.en saved (Remote.Loaded [])))
                        |> Expect.equal (Ok [])
            , test "a text no option named is not made valid by an answer to another cell's search" <|
                \_ ->
                    committed Remote.NotAsked "Rent"
                        |> Result.andThen (typingAt "l2" Remote.NotAsked "Re")
                        |> Result.map (problemsOf (attributes broader) >> List.filter (\( row, _ ) -> row == "l1"))
                        |> Expect.equal (Ok [ ( "l1", "Choose one of the options" ) ])
            , test "revertAll forgets the options written texts named" <|
                \_ ->
                    -- after the revert no cell holds "1920", so it is known no more
                    committed (Remote.Loaded answer) "1920"
                        |> Result.map Grid.revertAll
                        |> Result.map (Grid.setCells (attributes (Remote.Loaded [])) [ { id = "l2", column = account, text = "1920" } ])
                        |> Result.map (problemsOf (attributes (Remote.Loaded [])))
                        |> Expect.equal (Ok [ ( "l2", "Choose one of the options" ) ])
            , test "accept forgets the options of the texts it forgets" <|
                \_ ->
                    let
                        -- l1 was deleted by the save
                        left =
                            List.filter (\line -> line.id /= "l1") lines
                    in
                    committed (Remote.Loaded answer) "1920"
                        |> Result.map (Grid.accept (gridWith Locale.en left (Remote.Loaded [])))
                        |> Result.map (Grid.setCells (gridWith Locale.en left (Remote.Loaded [])) [ { id = "l2", column = account, text = "1920" } ])
                        |> Result.map (problemsOf (gridWith Locale.en left (Remote.Loaded [])))
                        |> Expect.equal (Ok [ ( "l2", "Choose one of the options" ) ])
            ]
        , describe "query"
            [ test "Nothing while no cell is edited" <|
                \_ ->
                    Grid.query account start |> Expect.equal Nothing
            , test "the edit starts with a search for the cell's text, at once" <|
                \_ ->
                    on Remote.NotAsked (cellOf "l1" account) (plain "Enter") start
                        |> Result.map (Grid.query account)
                        |> Expect.equal (Ok (Just "4000 Goods for resale"))
            , test "typing does not change it before the pause (no request per key)" <|
                \_ ->
                    typing Remote.NotAsked "19"
                        |> Result.map (Grid.query account)
                        |> Expect.equal (Ok (Just "4000 Goods for resale"))
            , test "it is about its own column only" <|
                \_ ->
                    on Remote.NotAsked (cellOf "l1" memo) (plain "Enter") start
                        |> Result.map (\state -> ( Grid.query account state, Grid.query memo state ))
                        |> Expect.equal (Ok ( Nothing, Just "Order 1" ))
            , test "Nothing once an edit is committed with a text the answer named" <|
                \_ ->
                    committed (Remote.Loaded answer) "1920"
                        |> Result.map (Grid.query account)
                        |> Expect.equal (Ok Nothing)
            , test "a text committed before the pause is still searched" <|
                \_ ->
                    committed Remote.NotAsked "1920"
                        |> Result.map (Grid.query account)
                        |> Expect.equal (Ok (Just "1920"))
            , test "and settles when its answer comes, and keeps it when the next edit starts" <|
                \_ ->
                    committed Remote.NotAsked "1920"
                        |> Result.andThen (on (Remote.Loaded answer) (cellOf "l2" memo) (plain "Enter"))
                        |> Result.map (accountsOf (attributes (Remote.Loaded [])))
                        |> Expect.equal (Ok l1At1920)
            , test "the next edit takes the search before the answer comes: the cell waits for its next edit (the documented limit)" <|
                \_ ->
                    committed Remote.NotAsked "1920"
                        |> Result.andThen (typingAt "l2" Remote.NotAsked "15")
                        |> Result.andThen (on Remote.NotAsked (inputOf "l2" account) (plain "Escape"))
                        |> Result.map (\state -> ( Grid.query account state, problemsOf (attributes (Remote.Loaded answer)) state ))
                        |> Expect.equal (Ok ( Nothing, [ ( "l1", "Choose one of the options" ) ] ))
            , test "and editing it again searches its text, and Enter settles it on the answer" <|
                \_ ->
                    committed Remote.NotAsked "1920"
                        |> Result.andThen (typingAt "l2" Remote.NotAsked "15")
                        |> Result.andThen (on Remote.NotAsked (inputOf "l2" account) (plain "Escape"))
                        |> Result.andThen (on Remote.NotAsked (cellOf "l1" account) (plain "Enter"))
                        |> Result.andThen
                            (\state ->
                                on (Remote.Loaded answer) (inputOf "l1" account) (plain "Enter") state
                                    |> Result.map (\after -> ( Grid.query account state, accountsOf (attributes (Remote.Loaded [])) after ))
                            )
                        |> Expect.equal (Ok ( Just "1920", l1At1920 ))
            , test "Enter handled by a view older than the last typed text still searches the text (a fast Enter)" <|
                \_ ->
                    let
                        own =
                            Remote.Loaded [ Select.option "4000" "4000 Goods for resale" ]

                        messageOf event state =
                            Grid.view identity (attributes own) state
                                |> Query.fromHtml
                                |> Query.find [ S.id (inputOf "l1" account) ]
                                |> Event.simulate event
                                |> Event.toResult
                    in
                    on own (cellOf "l1" account) (plain "Enter") start
                        |> Result.andThen
                            (\editing ->
                                -- both messages come from the same view: the Enter's view
                                -- had not seen "1920" yet, and its start text was picked
                                Result.map2
                                    (\typed enter ->
                                        Grid.update enter (Tuple.first (Grid.update typed editing))
                                            |> Tuple.first
                                    )
                                    (messageOf (Event.input "1920") editing)
                                    (messageOf (plain "Enter") editing)
                            )
                        |> Result.map (Grid.query account)
                        |> Expect.equal (Ok (Just "1920"))
            , test "an undo of the searched text ends the search" <|
                \_ ->
                    committed Remote.NotAsked "1920"
                        |> Result.andThen (on Remote.NotAsked (cellOf "l2" account) (key { ctrl = True, shift = False, alt = False } "z"))
                        |> Result.map (Grid.query account)
                        |> Expect.equal (Ok Nothing)
            , test "Escape ends the search" <|
                \_ ->
                    typing Remote.NotAsked "19"
                        |> Result.andThen (on Remote.NotAsked (inputOf "l1" account) (plain "Escape"))
                        |> Result.map (Grid.query account)
                        |> Expect.equal (Ok Nothing)
            ]
        , describe "the view while editing"
            [ test "the text box suggests the labels of the answer (not the disabled one)" <|
                \_ ->
                    typing (Remote.Loaded answer) "1"
                        |> Result.map
                            (\state ->
                                Grid.view identity (attributes (Remote.Loaded answer)) state
                                    |> Query.fromHtml
                                    |> Query.findAll [ S.tag "option" ]
                                    |> Query.count (Expect.equal 2)
                            )
                        |> Result.withDefault (Expect.fail "no edit")
            , test "the status line says Searching… while the answer is on its way" <|
                \_ ->
                    typing Remote.Loading "19"
                        |> Result.map (statusOf Locale.en Remote.Loading >> Query.has [ S.text "Searching…" ])
                        |> Result.withDefault (Expect.fail "no edit")
            , test "and while an earlier answer is refreshed" <|
                \_ ->
                    typing (Remote.refresh (Remote.Loaded answer)) "19"
                        |> Result.map (statusOf Locale.en (Remote.refresh (Remote.Loaded answer)) >> Query.has [ S.text "Searching…" ])
                        |> Result.withDefault (Expect.fail "no edit")
            , test "the text being searched for is not called invalid before its answer" <|
                \_ ->
                    typing Remote.Loading "77"
                        |> Result.map
                            (\state ->
                                Grid.view identity (attributes Remote.Loading) state
                                    |> Query.fromHtml
                                    |> Query.find [ S.id (inputOf "l1" account) ]
                                    |> Query.hasNot [ S.attribute (Html.Attributes.attribute "aria-invalid" "true") ]
                            )
                        |> Result.withDefault (Expect.fail "no edit")
            , test "No matches on an empty answer" <|
                \_ ->
                    typing (Remote.Loaded []) "zz"
                        |> Result.map (statusOf Locale.en (Remote.Loaded []) >> Query.has [ S.text "No matches" ])
                        |> Result.withDefault (Expect.fail "no edit")
            , test "in Norwegian" <|
                \_ ->
                    typing (Remote.Loaded []) "zz"
                        |> Result.map (statusOf Locale.nb (Remote.Loaded []) >> Query.has [ S.text "Ingen treff" ])
                        |> Result.withDefault (Expect.fail "no edit")
            , test "a failed search says so, with the key that tries again" <|
                \_ ->
                    typing failed "19"
                        |> Result.map (statusOf Locale.en failed >> Query.has [ S.text "The search failed. Press Alt+Down in the cell to try again." ])
                        |> Result.withDefault (Expect.fail "no edit")
            , test "and so does old data whose refresh failed" <|
                \_ ->
                    let
                        stale =
                            Remote.refreshWith (Remote.Loaded answer) (Err (Remote.problem Remote.network)) (Time.millisToPosix 0)
                    in
                    typing stale "19"
                        |> Result.map (statusOf Locale.en stale >> Query.has [ S.text "The search failed. Press Alt+Down in the cell to try again." ])
                        |> Result.withDefault (Expect.fail "no edit")
            , test "Alt+ArrowDown after a failure makes query go away, so it comes back as a change" <|
                \_ ->
                    typing failed "19"
                        |> Result.andThen (on failed (inputOf "l1" account) (key { ctrl = False, shift = False, alt = True } "ArrowDown"))
                        |> Result.map (Grid.query account)
                        |> Expect.equal (Ok Nothing)
            , test "no word about the search while no cell of the column is edited" <|
                \_ ->
                    statusOf Locale.en Remote.Loading start
                        |> Query.hasNot [ S.class "klar-data-grid__search-note" ]
            ]
        ]
