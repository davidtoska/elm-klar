module TimeGridFixesTest exposing (suite)

{-| The LOW findings of the review before exposure (REVIEW16): a pick in the "+n"
list closes it without taking the focus back (L3), a keyboard selection does not
survive the focus leaving the slot grid (L4), the all-day cells are not focusable
(L5), the last of `tone` and `category` wins (L6), and the slot rows are drawn from
plain values (L7: the markup is the same as before).
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Tone(..))
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg
    | Open String


suite : Test
suite =
    describe "Klar.TimeGrid review fixes"
        [ pickTests
        , selectionTests
        , allDayCellTests
        , colorTests
        , rowTests
        ]



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


tuesday : Date
tuesday =
    date 2026 12 15


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc |> Settings.withNow (utc tuesday 7 0)


state : TimeGrid.State
state =
    TimeGrid.init "bookings" |> TimeGrid.showDate tuesday


renderWith : List (TimeGrid.Attribute String Msg) -> List (TimeGrid.Event String) -> TimeGrid.State -> Query.Single Msg
renderWith extra list current =
    TimeGrid.view GridMsg
        ([ TimeGrid.settings settings
         , TimeGrid.ariaLabel "Room bookings"
         , TimeGrid.hours { from = 8, to = 14 }
         , TimeGrid.remote Ids.string (TimeGrid.visibleRange current) (Remote.Loaded list)
         ]
            ++ extra
        )
        current
        |> Query.fromHtml


render : List (TimeGrid.Event String) -> TimeGrid.State -> Query.Single Msg
render =
    renderWith [ TimeGrid.onOpen Open ]


crowd : List (TimeGrid.Event String)
crowd =
    List.range 1 6
        |> List.map
            (\i ->
                TimeGrid.event ("e" ++ String.fromInt i)
                    { title = "Booking " ++ String.fromInt i, when = TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 11 (i * 5) } }
                    []
            )


cls : String -> Selector
cls =
    S.class


step : Query.Single Msg -> ( String, Encode.Value ) -> TimeGrid.State -> TimeGrid.State
step target event current =
    case Event.simulate event target |> Event.toResult of
        Ok (GridMsg m) ->
            TimeGrid.update m current |> Tuple.first

        _ ->
            current


keydown : String -> ( String, Encode.Value )
keydown key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


focusout : Encode.Value -> ( String, Encode.Value )
focusout related =
    Event.custom "focusout" (Encode.object [ ( "relatedTarget", related ) ])


stopCell : Query.Single Msg -> Query.Single Msg
stopCell =
    Query.find [ S.attribute (Attr.attribute "role" "gridcell"), S.attribute (Attr.tabindex 0) ]


grid : Query.Single Msg -> Query.Single Msg
grid =
    Query.find [ S.id "bookings-grid" ]



-- L3


opened : TimeGrid.State
opened =
    step (Query.find [ cls "klar-time-grid__more-button" ] (render crowd state)) Event.click state


firstItem : Query.Single Msg -> Query.Single Msg
firstItem =
    Query.find [ cls "klar-time-grid__more-items" ]
        >> Query.children []
        >> Query.first


pickTests : Test
pickTests =
    describe "L3: a pick in the +n list"
        [ test "closes the list without taking the focus back" <|
            \_ ->
                render crowd opened
                    |> firstItem
                    |> Event.simulate Event.click
                    |> Event.expect (GridMsg (Core.LayoutMsg Core.LeaveOverflow))
        , test "stops the click before the layer" <|
            \_ ->
                render crowd opened
                    |> firstItem
                    |> Event.simulate Event.click
                    |> Event.expectStopPropagation
        , test "the list is gone after the pick" <|
            \_ ->
                render crowd (step (firstItem (render crowd opened)) Event.click opened)
                    |> Query.findAll [ cls "klar-time-grid__more-list" ]
                    |> Query.count (Expect.equal 0)
        , test "the item still opens the event" <|
            \_ ->
                render crowd opened
                    |> firstItem
                    |> Query.find [ cls "klar-time-grid__more-item" ]
                    |> Event.simulate Event.click
                    |> Event.expect (Open "e3")
        , test "with no onOpen nothing opens, so the focus goes back to +n" <|
            \_ ->
                renderWith [] crowd opened
                    |> firstItem
                    |> Event.simulate Event.click
                    |> Event.expect (GridMsg (Core.LayoutMsg Core.CloseOverflow))
        ]



-- L4


selecting : TimeGrid.State
selecting =
    step (stopCell (render [] state)) (keydown "Enter") state


selectionTests : Test
selectionTests =
    describe "L4: a keyboard selection and the focus"
        [ test "Enter draws a selection" <|
            \_ ->
                render [] selecting
                    |> Query.findAll [ cls "klar-time-grid__cell--selected" ]
                    |> Query.count (Expect.equal 1)
        , test "focus that goes to another control cancels it" <|
            \_ ->
                render [] selecting
                    |> grid
                    |> Event.simulate (focusout (Encode.object [ ( "id", Encode.string "save" ) ]))
                    |> Event.expect (GridMsg (Core.SlotMsg Core.SlotCancel))
        , test "after Tab no cell is selected" <|
            \_ ->
                let
                    left =
                        step (grid (render [] selecting)) (focusout (Encode.object [ ( "id", Encode.string "save" ) ])) selecting
                in
                render [] left
                    |> Query.findAll [ cls "klar-time-grid__cell--selected" ]
                    |> Query.count (Expect.equal 0)
        , test "focus that moves to another cell keeps it" <|
            \_ ->
                render [] selecting
                    |> grid
                    |> Event.simulate
                        (focusout
                            (Encode.object
                                [ ( "id", Encode.string "bookings-cell-x" )
                                , ( "parentElement", Encode.object [ ( "id", Encode.string "bookings-grid" ) ] )
                                ]
                            )
                        )
                    |> Event.toResult
                    |> Expect.err
        , test "focus that leaves the window keeps it" <|
            \_ ->
                render [] selecting
                    |> grid
                    |> Event.simulate (focusout Encode.null)
                    |> Event.toResult
                    |> Expect.err
        , test "with no selection the grid does not listen" <|
            \_ ->
                render [] state
                    |> grid
                    |> Event.simulate (focusout (Encode.object [ ( "id", Encode.string "save" ) ]))
                    |> Event.toResult
                    |> Expect.err
        ]



-- L5


allDayCellTests : Test
allDayCellTests =
    describe "L5: the all-day cells"
        [ test "are drawn, one per column" <|
            \_ ->
                render [] state
                    |> Query.findAll [ cls "klar-time-grid__cell--all-day" ]
                    |> Query.count (Expect.equal 5)
        , test "are not focusable" <|
            \_ ->
                render [] state
                    |> Query.findAll [ cls "klar-time-grid__cell--all-day" ]
                    |> Query.each (Query.hasNot [ S.attribute (Attr.tabindex -1) ])
        ]



-- L6


colorTests : Test
colorTests =
    let
        colored attributes =
            render [ TimeGrid.event "c" { title = "Colored", when = TimeGrid.Timed { start = utc tuesday 9 0, end = utc tuesday 10 0 } } attributes ] state
                |> Query.find [ S.id "bookings-event-c" ]
    in
    describe "L6: tone and category"
        [ test "a category after a tone wins" <|
            \_ ->
                colored [ TimeGrid.tone Warning, TimeGrid.category 3 ]
                    |> Expect.all
                        [ Query.has [ cls "klar-time-grid__event--category-3" ]
                        , Query.hasNot [ cls "klar-time-grid__event--warning" ]
                        ]
        , test "a tone after a category wins" <|
            \_ ->
                colored [ TimeGrid.category 3, TimeGrid.tone Warning ]
                    |> Expect.all
                        [ Query.has [ cls "klar-time-grid__event--warning" ]
                        , Query.hasNot [ cls "klar-time-grid__event--category-3" ]
                        ]
        ]



-- L7


rowTests : Test
rowTests =
    describe "L7: the lazy slot rows"
        [ test "every cell has its id, column and minute" <|
            \_ ->
                render [] state
                    |> Query.find [ S.id "bookings-time-540" ]
                    |> Query.findAll [ S.attribute (Attr.attribute "role" "gridcell") ]
                    |> Expect.all
                        [ Query.count (Expect.equal 5)
                        , Query.index 1 >> Query.has [ S.id ("bookings-cell-" ++ String.fromInt (Date.toEpochDay tuesday) ++ "--540"), S.attribute (Attr.attribute "data-column" "1"), S.attribute (Attr.attribute "data-minute" "540") ]
                        ]
        , test "today's cells are marked (12 slots and the all-day cell)" <|
            \_ ->
                render [] state
                    |> Query.findAll [ cls "klar-time-grid__cell--today" ]
                    |> Query.count (Expect.equal 13)
        , test "only the Tab stop is in the tab order, named and with keys" <|
            \_ ->
                render [] state
                    |> Expect.all
                        [ Query.findAll [ S.attribute (Attr.attribute "role" "gridcell"), S.attribute (Attr.tabindex 0) ] >> Query.count (Expect.equal 1)
                        , stopCell >> Query.has [ S.attribute (Attr.attribute "aria-label" "Monday 14 December, 08:00, no events") ]
                        ]
        , test "a resource's cell ids carry the resource key" <|
            \_ ->
                renderWith [ TimeGrid.resources Ids.string [ { id = "Room A", label = "Room A" } ] ] [] (TimeGrid.setSpan TimeGrid.day state)
                    |> Query.has [ S.id ("bookings-cell-" ++ String.fromInt (Date.toEpochDay tuesday) ++ "-Room%20A-480") ]
        ]
