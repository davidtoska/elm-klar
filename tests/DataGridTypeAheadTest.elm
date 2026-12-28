module DataGridTypeAheadTest exposing (suite)

{-| Keys that come faster than the page is drawn (a scanner, a numeric keypad, a slow
machine): the grid does with them what it does when each is drawn before the next.

`Page` is a small browser: the view that was drawn last, the element in it that has the focus,
and the text of the text box. A key goes to that element although the state has moved on; a
handler that stops the propagation draws the state at once (as virtual-dom does) and the focus
stays where it was, on the page's body when its element is gone. `frame` draws the state and
gives the focus to the text box or to the focused cell.

It cannot see commands, so `frame` sends a focus event also where the browser needs one asked for
(`Woke`): `scripts/datagrid-browser.test.mjs` covers that.

-}

import Expect
import Fuzz exposing (Fuzzer)
import Html exposing (Html)
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Remote as Remote
import Test exposing (Test, describe, fuzz, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S
import Test.Runner as Runner


type alias Line =
    { id : String, name : String, quantity : Maybe Float, price : Maybe Float, closed : Bool }


lines : List Line
lines =
    [ { id = "a", name = "Hammer", quantity = Nothing, price = Just 5, closed = False }
    , { id = "b", name = "Nail", quantity = Nothing, price = Just 6, closed = False }
    , { id = "c", name = "Saw", quantity = Just 7, price = Nothing, closed = True }
    , { id = "d", name = "Drill", quantity = Nothing, price = Nothing, closed = False }
    ]


price : Grid.ColumnId
price =
    Grid.columnId "price"


quantity : Grid.ColumnId
quantity =
    Grid.columnId "quantity"


attributes : List (Grid.Attribute String Line Grid.Msg)
attributes =
    [ Grid.ariaLabel "Count"
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded lines)
    , Grid.columns
        [ Grid.text (Grid.columnId "name") { header = "Name", get = .name, set = \v r -> { r | name = v } } |> Grid.readOnly
        , Grid.number quantity { header = "Quantity", get = .quantity, set = \v r -> { r | quantity = v } } |> Grid.whole |> Grid.readOnlyWhen .closed
        , Grid.number price { header = "Price", get = .price, set = \v r -> { r | price = v } }
        ]
    ]


type Key
    = Text String
    | Named String
    | Shifted String


type alias Page =
    { state : Grid.State String
    , drawn : Grid.State String
    , box : String
    , focus : Focus

    -- how many keys were pressed, and at which of them a Tab left the grid (that of an edit in
    -- the first or the last cell is the browser's in the view it was pressed on)
    , keys : Int
    , left : List Int
    , atEdge : List Int
    }


type Focus
    = OnCell { row : String, column : Grid.ColumnId }
    | InText { row : String, column : Grid.ColumnId }


view : Grid.State String -> Html Grid.Msg
view =
    Grid.view identity attributes


{-| The first quantity has the focus.
-}
start : Page
start =
    let
        state =
            Grid.focusCell attributes "a" quantity (Grid.init "count") |> Tuple.first
    in
    { state = state, drawn = state, box = "", focus = OnCell { row = "a", column = quantity }, keys = 0, left = [], atEdge = [] } |> frame


send : ( String, Encode.Value ) -> Page -> { page : Page, prevented : Bool }
send event page =
    let
        html =
            view page.drawn |> Query.fromHtml

        cellOf at =
            Query.find [ S.id (Grid.cellId Ids.string page.drawn at.row at.column) ] html

        found =
            case page.focus of
                InText at ->
                    cellOf at |> Query.find [ S.class "klar-data-grid__input" ]

                OnCell at ->
                    -- its keys come from the clipboard box in it (nothing is heard without one)
                    if holds "klar-data-grid__clipboard" (cellOf at) || holds "klar-data-grid__clipboard-left" (cellOf at) then
                        cellOf at

                    else
                        Query.find [ S.class "the focus is on the page's body" ] html

        simulated =
            Event.simulate event found

        passes expectation =
            Runner.getFailureReason expectation == Nothing
    in
    case Event.toResult simulated of
        Ok msg ->
            let
                state =
                    Grid.update msg page.state |> Tuple.first
            in
            { page =
                if passes (Event.expectStopPropagation simulated) then
                    { page | state = state, drawn = state }

                else
                    { page | state = state }
            , prevented = passes (Event.expectPreventDefault simulated)
            }

        Err _ ->
            { page = page, prevented = False }


holds : String -> Query.Single msg -> Bool
holds name cell =
    Query.has [ S.class name ] cell |> Runner.getFailureReason |> (==) Nothing


strike : Key -> Page -> Page
strike key page =
    let
        keyDown name shift =
            Event.custom "keydown"
                (Encode.object
                    [ ( "key", Encode.string name )
                    , ( "ctrlKey", Encode.bool False )
                    , ( "metaKey", Encode.bool False )
                    , ( "shiftKey", Encode.bool shift )
                    , ( "altKey", Encode.bool False )
                    , ( "target", Encode.object [ ( "id", Encode.string "count_-_clipboard" ) ] )
                    ]
                )

        pressed name shift =
            let
                sent =
                    send (keyDown name shift) page

                next =
                    sent.page
            in
            { next
                | keys = page.keys + 1
                , atEdge =
                    if List.member (Grid.editing Ids.string page.drawn) [ Just { row = "a", column = quantity }, Just { row = "d", column = price } ] then
                        page.keys :: page.atEdge

                    else
                        page.atEdge
                , left =
                    if name == "Tab" && not sent.prevented then
                        page.keys :: page.left

                    else
                        page.left
            }

        -- the text box takes the key itself: its text changes and it says so
        typed text next =
            case page.focus of
                InText _ ->
                    send (Event.input text) { next | box = text } |> .page

                OnCell _ ->
                    next
    in
    case key of
        Text text ->
            pressed text False |> typed (page.box ++ text)

        Named "Backspace" ->
            pressed "Backspace" False |> typed (String.dropRight 1 page.box)

        Named name ->
            pressed name False

        Shifted name ->
            pressed name True


frame : Page -> Page
frame page =
    { page
        | drawn = page.state
        , box = typedNow page.state
        , focus =
            case ( Grid.editing Ids.string page.state, Grid.focusedCell Ids.string page.state ) of
                ( Just at, _ ) ->
                    InText at

                ( Nothing, Just at ) ->
                    OnCell at

                _ ->
                    page.focus
    }
        |> send Event.focus
        |> .page


{-| The text of the cell being edited: what a text box just drawn holds.
-}
typedNow : Grid.State String -> String
typedNow state =
    case Grid.editing Ids.string state of
        Just cell ->
            -- the typed text, else the row's own
            (cellsOf state ++ List.concatMap (\line -> [ textIn quantity line, textIn price line ]) lines)
                |> List.filter (\c -> c.row == cell.row && c.column == cell.column)
                |> List.head
                |> Maybe.map .text
                |> Maybe.withDefault ""

        Nothing ->
            ""


textIn : Grid.ColumnId -> Line -> { row : String, column : Grid.ColumnId, text : String }
textIn column line =
    { row = line.id
    , column = column
    , text =
        (if column == quantity then
            line.quantity

         else
            line.price
        )
            |> Maybe.map String.fromFloat
            |> Maybe.withDefault ""
    }


{-| Every changed cell with its text as typed: a valid one from the number, an invalid one
from its problem.
-}
cellsOf : Grid.State String -> List { row : String, column : Grid.ColumnId, text : String }
cellsOf state =
    List.concatMap (\change -> List.map (\column -> textIn column change.after) change.columns) (Grid.changes attributes state)
        ++ List.map (\p -> { row = p.id, column = p.column, text = p.typed }) (Grid.problems attributes state)


frames : Int -> Page -> Page
frames count page =
    List.foldl (\_ -> frame) page (List.range 1 count)


{-| Every key before the next frame.
-}
rushed : List Key -> Page
rushed keys =
    List.foldl strike start keys |> frames (2 * List.length keys + 2)


calm : List Key -> Page
calm keys =
    List.foldl (\key page -> page |> strike key |> frames 3) start keys


{-| What the user sees and what would be saved.
-}
outcome : Page -> { cells : List ( String, String, String ), focus : Maybe ( String, String ), editing : Maybe String }
outcome page =
    { cells = cellsOf page.state |> List.map (\c -> ( c.row, Grid.columnName c.column, c.text ))
    , focus = Grid.focusedCell Ids.string page.state |> Maybe.map (\c -> ( c.row, Grid.columnName c.column ))
    , editing = Grid.editing Ids.string page.state |> Maybe.map .row
    }


digits : String -> List Key
digits =
    String.toList >> List.map (String.fromChar >> Text)


enter : Key
enter =
    Named "Enter"


key_ : Fuzzer Key
key_ =
    Fuzz.frequency
        [ ( 6, Fuzz.map Text (Fuzz.oneOfValues [ "1", "2", "3" ]) )
        , ( 1, Fuzz.constant (Text "x") )
        , ( 4, Fuzz.constant enter )
        , ( 1, Fuzz.constant (Shifted "Enter") )
        , ( 1, Fuzz.constant (Named "Tab") )
        , ( 1, Fuzz.constant (Shifted "Tab") )
        , ( 1, Fuzz.constant (Named "Escape") )
        , ( 1, Fuzz.constant (Named "Backspace") )
        , ( 2, Fuzz.map Named (Fuzz.oneOfValues [ "ArrowDown", "ArrowUp", "ArrowRight", "ArrowLeft", "Delete" ]) )
        , ( 1, Fuzz.constant (Shifted "ArrowDown") )
        ]


suite : Test
suite =
    describe "keys faster than the page is drawn"
        [ test "a quantity, Enter and the next quantity land in two cells" <|
            \_ ->
                rushed (digits "19" ++ enter :: digits "46" ++ [ enter ])
                    |> outcome
                    |> Expect.equal { cells = [ ( "a", "quantity", "19" ), ( "b", "quantity", "46" ) ], focus = Just ( "c", "quantity" ), editing = Nothing }
        , test "Enter pressed in the text box, then the next quantity" <|
            \_ ->
                List.foldl strike (List.foldl strike start (digits "19") |> frames 3) (enter :: digits "46" ++ [ enter ])
                    |> frames 10
                    |> outcome
                    |> Expect.equal { cells = [ ( "a", "quantity", "19" ), ( "b", "quantity", "46" ) ], focus = Just ( "c", "quantity" ), editing = Nothing }
        , test "Shift+Enter goes up and Tab sideways" <|
            \_ ->
                rushed (enter :: digits "1" ++ enter :: digits "2" ++ Shifted "Enter" :: digits "3" ++ Named "Tab" :: digits "4" ++ [ enter ])
                    |> outcome
                    |> Expect.equal { cells = [ ( "a", "quantity", "3" ), ( "a", "price", "4" ), ( "b", "quantity", "2" ) ], focus = Just ( "b", "price" ), editing = Nothing }
        , test "digits, Tab and digits: two cells side by side, and no Tab leaves the grid" <|
            \_ ->
                rushed (digits "19" ++ Named "Tab" :: digits "46" ++ Named "Tab" :: digits "5" ++ [ enter ])
                    |> Expect.all
                        [ outcome >> Expect.equal { cells = [ ( "a", "quantity", "19" ), ( "a", "price", "46" ), ( "b", "quantity", "5" ) ], focus = Just ( "c", "quantity" ), editing = Nothing }
                        , .left >> Expect.equal []
                        ]
        , test "Tab after a move and a digit, and after a read-only cell" <|
            \_ ->
                rushed (Named "ArrowLeft" :: Named "ArrowRight" :: digits "4" ++ Named "Tab" :: Named "ArrowLeft" :: Named "ArrowLeft" :: digits "7" ++ Named "ArrowRight" :: digits "6" ++ [ Named "Tab" ])
                    |> Expect.all
                        [ outcome >> Expect.equal { cells = [ ( "a", "quantity", "6" ) ], focus = Just ( "a", "price" ), editing = Nothing }
                        , .left >> Expect.equal []
                        ]
        , test "Tab after Shift+Arrow moves inside the range" <|
            \_ ->
                rushed [ Shifted "ArrowDown", Named "Tab", Named "Tab" ]
                    |> Expect.all [ .left >> Expect.equal [], .state >> Grid.selection Ids.string >> Expect.notEqual Nothing ]
        , test "Tab on the last cell of the grid leaves it once, as it does with a pause" <|
            \_ ->
                rushed (Named "ArrowDown" :: Named "ArrowDown" :: Named "ArrowDown" :: Named "ArrowRight" :: [])
                    |> strike (Text "8")
                    |> strike (Named "Tab")
                    |> frames 4
                    |> Expect.all
                        [ outcome >> Expect.equal { cells = [ ( "d", "price", "8" ) ], focus = Just ( "d", "price" ), editing = Nothing }
                        , .left >> Expect.equal [ 5 ]
                        ]
        , test "Escape cancels, and Backspace takes the last character" <|
            \_ ->
                rushed (digits "19" ++ Named "Escape" :: digits "467" ++ [ Named "Backspace", enter ])
                    |> outcome
                    |> Expect.equal { cells = [ ( "a", "quantity", "46" ) ], focus = Just ( "b", "quantity" ), editing = Nothing }
        , test "a text that is not a number stays in its cell with its problem, and the next goes on" <|
            \_ ->
                rushed (digits "1x" ++ enter :: digits "46" ++ [ enter ])
                    |> outcome
                    |> Expect.equal { cells = [ ( "b", "quantity", "46" ), ( "a", "quantity", "1x" ) ], focus = Just ( "c", "quantity" ), editing = Nothing }
        , test "a read-only cell takes nothing" <|
            \_ ->
                rushed (digits "1" ++ enter :: digits "2" ++ enter :: digits "3" ++ [ enter, Named "ArrowDown" ] ++ digits "4" ++ [ enter ])
                    |> outcome
                    |> Expect.equal { cells = [ ( "a", "quantity", "1" ), ( "b", "quantity", "2" ), ( "d", "quantity", "4" ) ], focus = Just ( "d", "quantity" ), editing = Nothing }
        , test "on the last row Enter stays, and the next quantity replaces the text, as it does at any speed" <|
            \_ ->
                rushed (Named "ArrowDown" :: Named "ArrowDown" :: Named "ArrowDown" :: digits "19" ++ enter :: digits "46" ++ [ enter ])
                    |> outcome
                    |> Expect.equal { cells = [ ( "d", "quantity", "46" ) ], focus = Just ( "d", "quantity" ), editing = Nothing }
        , test "each quantity is one undo step" <|
            \_ ->
                rushed (digits "19" ++ enter :: digits "46" ++ [ enter ])
                    |> (\page -> { page | state = Grid.undo page.state })
                    |> outcome
                    |> .cells
                    |> Expect.equal [ ( "a", "quantity", "19" ) ]
        , fuzz (Fuzz.listOfLengthBetween 0 16 (Fuzz.pair key_ (Fuzz.intRange 0 2))) "whenever the page is drawn, the keys do the same" <|
            \keys ->
                let
                    slow =
                        calm (List.map Tuple.first keys)

                    fast =
                        List.foldl (\( key, count ) page -> page |> strike key |> frames count) start keys
                            |> frames (2 * List.length keys + 2)
                in
                Expect.all
                    [ outcome >> Expect.equal (outcome slow)
                    , .left >> List.filter (\at -> not (List.member at slow.left || List.member at fast.atEdge)) >> Expect.equal []
                    ]
                    fast
        ]
