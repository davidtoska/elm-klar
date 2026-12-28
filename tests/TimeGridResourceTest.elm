module TimeGridResourceTest exposing (suite)

{-| Crowded time grids: the "+n" list of events past the overlap columns a cluster may
draw (`Layout.limit` and its popup), and "+n more" of the all-day row.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Klar.TimeGrid.Layout as Layout
import Set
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
    describe "Klar.TimeGrid crowded"
        [ limitTests
        , keepTests
        , overflowTests
        , allDayTests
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
    Settings.default |> Settings.withZone Time.utc


state : TimeGrid.State
state =
    TimeGrid.init "bookings" |> TimeGrid.showDate tuesday


render : List (TimeGrid.Event String) -> TimeGrid.State -> Query.Single Msg
render list current =
    TimeGrid.view GridMsg
        [ TimeGrid.settings settings
        , TimeGrid.ariaLabel "Room bookings"
        , TimeGrid.hours { from = 8, to = 14 }
        , TimeGrid.onOpen Open
        , TimeGrid.remote Ids.string (TimeGrid.visibleRange current) (Remote.Loaded list)
        ]
        current
        |> Query.fromHtml


{-| Six bookings at the same time on Tuesday: a week has 7 columns, so 4 overlap
columns are drawn, three of them events and the last "+3".
-}
crowd : List (TimeGrid.Event String)
crowd =
    List.range 1 6
        |> List.map
            (\i ->
                TimeGrid.event ("e" ++ String.fromInt i)
                    { title = "Booking " ++ String.fromInt i, when = TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 11 (i * 5) } }
                    []
            )


allDays : Int -> List (TimeGrid.Event String)
allDays n =
    List.range 1 n
        |> List.map (\i -> TimeGrid.event ("d" ++ String.fromInt i) { title = "Offsite " ++ String.fromInt i, when = TimeGrid.AllDay { from = tuesday, to = tuesday } } [])


cls : String -> Selector
cls =
    S.class


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


{-| Sends the message a handler gives, through `update`, and returns the new state.
-}
step : Query.Single Msg -> ( String, Encode.Value ) -> TimeGrid.State -> TimeGrid.State
step target event current =
    case Event.simulate event target |> Event.toResult of
        Ok (GridMsg m) ->
            TimeGrid.update m current |> Tuple.first

        _ ->
            current


timedButtons : Selector
timedButtons =
    S.all [ cls "klar-time-grid__event--timed", S.tag "button" ]



-- LAYOUT.LIMIT


piece : String -> Int -> Int -> Layout.Piece
piece key top bottom =
    { key = key
    , day = 0
    , top = top
    , bottom = bottom
    , continuesBefore = False
    , continuesAfter = False
    , cutTop = False
    , cutBottom = False
    , edge = Layout.Inside
    , first = True
    }


limitTests : Test
limitTests =
    describe "Layout.limit"
        [ test "a cluster within the cap is unchanged" <|
            \_ ->
                let
                    placed =
                        Layout.layoutDay [ piece "a" 600 660, piece "b" 600 660 ]
                in
                Layout.limit 4 placed
                    |> Expect.equal { shown = placed, more = [] }
        , test "a wider cluster keeps cap - 1 columns and gives the last to +n" <|
            \_ ->
                let
                    result =
                        List.range 1 6
                            |> List.map (\i -> piece ("e" ++ String.fromInt i) 600 (660 + i))
                            |> Layout.layoutDay
                            |> Layout.limit 4
                in
                Expect.all
                    [ \r -> List.map (\pl -> pl.piece.key) r.shown |> Expect.equal [ "e6", "e5", "e4" ]
                    , \r -> List.map (\pl -> pl.columns) r.shown |> Expect.equal [ 4, 4, 4 ]
                    , \r ->
                        r.more
                            |> Expect.equal [ { day = 0, top = 600, bottom = 663, column = 3, columns = 4, keys = [ "e3", "e2", "e1" ] } ]
                    ]
                    result
        , test "an event that spanned into hidden columns is cut to the drawn ones" <|
            \_ ->
                -- a long event, three short ones beside it, then one that widens over
                -- the four columns when the short ones are over
                let
                    result =
                        [ piece "long" 600 720, piece "s1" 600 630, piece "s2" 600 630, piece "s3" 600 630, piece "wide" 630 700 ]
                            |> Layout.layoutDay
                            |> Layout.limit 3
                in
                Expect.all
                    [ \r -> List.all (\pl -> pl.column + pl.span <= 2) r.shown |> Expect.equal True
                    , \r -> List.concatMap .keys r.more |> List.sort |> Expect.equal [ "s2", "s3" ]
                    ]
                    result
        , test "separate clusters are limited on their own" <|
            \_ ->
                [ piece "a" 480 540, piece "b" 480 540, piece "c" 480 540, piece "d" 600 630 ]
                    |> Layout.layoutDay
                    |> Layout.limit 2
                    |> .more
                    |> List.map .keys
                    |> Expect.equal [ [ "b", "c" ] ]
        , test "marks at the edges pass through" <|
            \_ ->
                let
                    mark =
                        { piece = { pieceAbove | edge = Layout.Above }, column = 0, span = 1, columns = 1 }

                    pieceAbove =
                        piece "early" 480 480
                in
                Layout.limit 2 [ mark ]
                    |> Expect.equal { shown = [ mark ], more = [] }
        , test "a cap below 2 is taken as 2" <|
            \_ ->
                [ piece "a" 600 660, piece "b" 600 660, piece "c" 600 660 ]
                    |> Layout.layoutDay
                    |> Layout.limit 0
                    |> .more
                    |> List.map .column
                    |> Expect.equal [ 1 ]
        ]



-- NOTHING IS DROPPED (HANDOFF-B B27, Northstar N10)


{-| `n` bookings from 10:00 on Tuesday, each 5 minutes longer than the one before,
then `mover` from 10:00 to 10:30 (the shortest, so the layout puts it last).
-}
crowdWith : Int -> List (TimeGrid.Event String)
crowdWith n =
    List.take n crowd
        ++ [ TimeGrid.event "mover" { title = "Mover", when = TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 10 30 } } [] ]


keyPress : String -> ( String, Encode.Value )
keyPress key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


keepTests : Test
keepTests =
    describe "every overlapping event is drawn or listed under +n"
        [ test "four overlapping events in a week are all drawn, with no +n" <|
            \_ ->
                render (crowdWith 3) state
                    |> Expect.all
                        [ Query.findAll [ timedButtons ] >> Query.count (Expect.equal 4)
                        , Query.findAll [ cls "klar-time-grid__more-button" ] >> Query.count (Expect.equal 0)
                        , Query.has [ S.id "bookings-event-mover" ]
                        ]
        , test "in one day, six overlapping events are all drawn" <|
            \_ ->
                render (crowdWith 5) (TimeGrid.setSpan TimeGrid.day state)
                    |> Expect.all
                        [ Query.findAll [ timedButtons ] >> Query.count (Expect.equal 6)
                        , Query.findAll [ cls "klar-time-grid__more-button" ] >> Query.count (Expect.equal 0)
                        ]
        , test "past the cap, the drawn events and the +n count add up to all of them" <|
            \_ ->
                render (crowdWith 4) state
                    |> Expect.all
                        [ Query.findAll [ timedButtons ] >> Query.count (Expect.equal 3)
                        , Query.find [ cls "klar-time-grid__more-button" ] >> Query.has [ S.text "+2", attr "aria-label" "2 more events, Tuesday 15 December 10:00–11:05" ]
                        ]
        , test "without the focus, the shortest event of a full cluster is behind +n" <|
            \_ ->
                render (crowdWith 4) state
                    |> Query.findAll [ S.id "bookings-event-mover" ]
                    |> Query.count (Expect.equal 0)
        , test "a focus alone does not lay a full cluster out again (a press that starts a drag must not move events)" <|
            \_ ->
                let
                    focused =
                        TimeGrid.update (Core.GrabMsg (Core.EventFocus "mover")) state |> Tuple.first
                in
                render (crowdWith 4) focused
                    |> Expect.all
                        [ Query.findAll [ S.id "bookings-event-mover" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ timedButtons ] >> Query.count (Expect.equal 3)
                        , Query.find [ cls "klar-time-grid__more-button" ] >> Query.has [ S.text "+2" ]
                        ]
        , test "Layout.limitKeeping draws the kept piece in the last drawn column and hides the one there" <|
            \_ ->
                let
                    result =
                        List.range 1 6
                            |> List.map (\i -> piece ("e" ++ String.fromInt i) 600 (660 + i))
                            |> Layout.layoutDay
                            |> Layout.limitKeeping { last = Just "e1", first = Set.empty } 4
                in
                Expect.all
                    [ \r -> List.map (\pl -> ( pl.piece.key, pl.column, pl.span )) r.shown |> Expect.equal [ ( "e6", 0, 1 ), ( "e5", 1, 1 ), ( "e1", 2, 1 ) ]
                    , \r -> List.concatMap .keys r.more |> Expect.equal [ "e4", "e3", "e2" ]
                    , \r -> List.map .column r.more |> Expect.equal [ 3 ]
                    ]
                    result
        , test "Layout.limitKeeping gives the first columns to the events to keep in sight" <|
            \_ ->
                -- the two short ones, last in the usual order, are drawn; the long ones go behind +n
                let
                    result =
                        [ piece "a" 540 660, piece "b" 540 660, piece "c" 540 660, piece "mine" 570 600, piece "mine too" 610 640 ]
                            |> Layout.layoutDay
                            |> Layout.limitKeeping { last = Nothing, first = Set.fromList [ "mine", "mine too" ] } 3
                in
                Expect.all
                    [ \r -> List.map (\pl -> ( pl.piece.key, pl.column )) r.shown |> List.sort |> Expect.equal [ ( "a", 1 ), ( "mine", 0 ), ( "mine too", 0 ) ]
                    , \r -> List.concatMap .keys r.more |> List.sort |> Expect.equal [ "b", "c" ]
                    ]
                    result
        , test "an event with keepInSight is drawn in a full cluster, and hidden without it" <|
            \_ ->
                let
                    long n =
                        TimeGrid.event ("long" ++ String.fromInt n) { title = "Long", when = TimeGrid.Timed { start = utc tuesday 12 0, end = utc tuesday 14 0 } } []

                    drawn attributes =
                        render
                            (TimeGrid.event "mine" { title = "Mine", when = TimeGrid.Timed { start = utc tuesday 12 30, end = utc tuesday 13 0 } } attributes
                                :: List.map long (List.range 1 7)
                            )
                            state
                            |> Query.findAll [ S.id "bookings-event-mine" ]
                in
                Expect.all
                    [ \_ -> drawn [] |> Query.count (Expect.equal 0)
                    , \_ -> drawn [ TimeGrid.keepInSight ] |> Query.count (Expect.equal 1)
                    ]
                    ()
        , test "Layout.limitKeeping cuts an event that spanned over the kept piece's column" <|
            \_ ->
                let
                    result =
                        [ piece "long" 600 720, piece "s1" 600 630, piece "s2" 600 630, piece "s3" 600 630, piece "wide" 630 700, piece "late" 640 650 ]
                            |> Layout.layoutDay
                            |> Layout.limitKeeping { last = Just "late", first = Set.empty } 3
                in
                Expect.all
                    [ \r -> List.filter (\pl -> pl.piece.key == "late") r.shown |> List.map (\pl -> ( pl.column, pl.span )) |> Expect.equal [ ( 1, 1 ) ]
                    , \r -> List.all (\pl -> pl.column + pl.span <= 2) r.shown |> Expect.equal True
                    , \r -> List.member "late" (List.concatMap .keys r.more) |> Expect.equal False
                    ]
                    result
        , test "Layout.limitKeeping loses no event, for any key kept" <|
            \_ ->
                let
                    all =
                        List.range 1 7 |> List.map (\i -> piece ("e" ++ String.fromInt i) (600 + i * 7) (650 + i * 11))

                    keys =
                        List.map .key all |> List.sort

                    accounted keep =
                        Layout.layoutDay all
                            |> Layout.limitKeeping { last = keep, first = Set.fromList (List.filterMap identity [ keep, Just "e7" ]) } 3
                            |> (\r -> List.map (\pl -> pl.piece.key) r.shown ++ List.concatMap .keys r.more)
                            |> List.sort
                in
                (Nothing :: List.map Just keys)
                    |> List.map accounted
                    |> Expect.equal (List.repeat 8 keys)
        , test "an event moved with the keyboard into a full cluster stays drawn after the drop" <|
            \_ ->
                let
                    atNoon =
                        List.take 4 crowd
                            ++ [ TimeGrid.event "mover" { title = "Mover", when = TimeGrid.Timed { start = utc tuesday 12 0, end = utc tuesday 12 30 } } [] ]

                    mover current =
                        render atNoon current |> Query.find [ S.id "bookings-event-mover" ]

                    press key current =
                        step (mover current) (keyPress key) current

                    held =
                        state
                            |> (\s -> step (mover s) Event.focus s)
                            |> press " "
                            |> press "ArrowUp"
                            |> press "ArrowUp"
                            |> press "ArrowUp"
                            |> press "ArrowUp"

                    dropped =
                        press "Enter" held
                in
                Expect.all
                    [ \_ ->
                        TimeGrid.change Ids.string held dropped
                            |> Maybe.map TimeGrid.changeWhen
                            |> Expect.equal (Just (TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 10 30 }))

                    -- the application saves the move: the data now has it at 10:00
                    , \_ ->
                        render (crowdWith 4) dropped
                            |> Expect.all
                                [ Query.has [ S.id "bookings-event-mover" ]
                                , Query.find [ cls "klar-time-grid__more-button" ] >> Query.has [ S.text "+2" ]
                                ]

                    -- the focus going on to another event keeps the layout
                    , \_ ->
                        render (crowdWith 4) (TimeGrid.update (Core.GrabMsg (Core.EventFocus "e4")) dropped |> Tuple.first)
                            |> Query.has [ S.id "bookings-event-mover" ]
                    ]
                    ()
        , test "an event moved out of a full cluster is laid out again from the data: all drawn, no +n" <|
            \_ ->
                let
                    away =
                        List.take 4 crowd
                            ++ [ TimeGrid.event "mover" { title = "Mover", when = TimeGrid.Timed { start = utc tuesday 12 0, end = utc tuesday 12 30 } } [] ]
                in
                render away state
                    |> Expect.all
                        [ Query.findAll [ timedButtons ] >> Query.count (Expect.equal 5)
                        , Query.findAll [ cls "klar-time-grid__more-button" ] >> Query.count (Expect.equal 0)
                        ]
        ]



-- THE +N LIST


moreButton : Query.Single Msg -> Query.Single Msg
moreButton =
    Query.find [ cls "klar-time-grid__more-button" ]


opened : TimeGrid.State
opened =
    step (moreButton (render crowd state)) Event.click state


overflowTests : Test
overflowTests =
    describe "the +n list"
        [ test "a week draws three of six overlapping events and +3" <|
            \_ ->
                render crowd state
                    |> Expect.all
                        [ Query.findAll [ timedButtons ] >> Query.count (Expect.equal 3)
                        , moreButton >> Query.has [ S.text "+3", attr "aria-expanded" "false", attr "aria-haspopup" "dialog" ]
                        , moreButton >> Query.has [ attr "aria-label" "3 more events, Tuesday 15 December 10:00–11:15" ]
                        ]
        , test "the +n button is a stop of the events' roving" <|
            \_ ->
                render crowd state
                    |> moreButton
                    |> Query.has [ S.id "bookings-event-%01more-20802--600" ]
        , test "ArrowDown from the last event of the cluster goes to +n" <|
            \_ ->
                let
                    next =
                        step
                            (render crowd state |> Query.find [ S.id "bookings-event-e6" ])
                            (Event.custom "keydown"
                                (Encode.object
                                    [ ( "key", Encode.string "ArrowDown" )
                                    , ( "ctrlKey", Encode.bool False )
                                    , ( "metaKey", Encode.bool False )
                                    , ( "shiftKey", Encode.bool False )
                                    , ( "altKey", Encode.bool False )
                                    ]
                                )
                            )
                            state
                in
                render crowd next
                    |> moreButton
                    |> Query.has [ S.attribute (Attr.tabindex 0) ]
        , test "a day draws six overlap columns" <|
            \_ ->
                render crowd (TimeGrid.setSpan TimeGrid.day state)
                    |> Expect.all
                        [ Query.findAll [ timedButtons ] >> Query.count (Expect.equal 6)
                        , Query.findAll [ cls "klar-time-grid__more-button" ] >> Query.count (Expect.equal 0)
                        ]
        , test "no +n when the events fit" <|
            \_ ->
                render (List.take 4 crowd) state
                    |> Query.findAll [ cls "klar-time-grid__more-button" ]
                    |> Query.count (Expect.equal 0)
        , test "a click opens a dialog that lists the hidden events" <|
            \_ ->
                render crowd opened
                    |> Expect.all
                        [ Query.find [ cls "klar-time-grid__more-list" ]
                            >> Query.has [ attr "role" "dialog", S.id "bookings-more-list", S.attribute (Attr.tabindex -1) ]
                        , Query.find [ cls "klar-time-grid__more-list" ]
                            >> Query.findAll [ cls "klar-time-grid__more-item" ]
                            >> Query.count (Expect.equal 3)
                        , moreButton >> Query.has [ attr "aria-expanded" "true" ]
                        , Query.find [ cls "klar-anchor", cls "klar-time-grid__more" ] >> Query.has [ S.containing [ cls "klar-layer" ] ]
                        ]
        , test "picking a hidden event opens it" <|
            \_ ->
                render crowd opened
                    |> Query.find [ cls "klar-time-grid__more-list" ]
                    |> Query.findAll [ cls "klar-time-grid__more-item" ]
                    |> Query.first
                    |> Event.simulate Event.click
                    |> Event.expect (Open "e3")
        , test "a click on the layer closes the list" <|
            \_ ->
                let
                    closed =
                        step (Query.find [ cls "klar-layer" ] (render crowd opened)) Event.click opened
                in
                render crowd closed
                    |> Query.findAll [ cls "klar-time-grid__more-list" ]
                    |> Query.count (Expect.equal 0)
        , test "Escape on the layer closes the list" <|
            \_ ->
                let
                    escape =
                        Event.custom "keydown" (Encode.object [ ( "key", Encode.string "Escape" ), ( "defaultPrevented", Encode.bool False ), ( "target", Encode.object [ ( "id", Encode.string "bookings-more-list" ) ] ) ])

                    closed =
                        step (Query.find [ cls "klar-layer" ] (render crowd opened)) escape opened
                in
                render crowd closed
                    |> Query.findAll [ cls "klar-time-grid__more-list" ]
                    |> Query.count (Expect.equal 0)
        , test "the list closes when the period changes" <|
            \_ ->
                render crowd (TimeGrid.showDate tuesday opened)
                    |> Query.findAll [ cls "klar-time-grid__more-list" ]
                    |> Query.count (Expect.equal 0)
        ]



-- ALL-DAY +N MORE


toggle : Query.Single Msg -> Query.Single Msg
toggle =
    Query.find [ cls "klar-time-grid__all-day-toggle" ]


barButtons : Selector
barButtons =
    S.all [ cls "klar-time-grid__event--bar", S.tag "button" ]


allDayTests : Test
allDayTests =
    describe "all-day +n more"
        [ test "three lanes are shown, the rest is behind +n more" <|
            \_ ->
                render (allDays 5) state
                    |> Expect.all
                        [ Query.findAll [ barButtons ] >> Query.count (Expect.equal 3)
                        , toggle >> Query.has [ S.text "+2 more", attr "aria-expanded" "false" ]
                        ]
        , test "no toggle with three lanes or fewer" <|
            \_ ->
                render (allDays 3) state
                    |> Query.findAll [ cls "klar-time-grid__all-day-toggle" ]
                    |> Query.count (Expect.equal 0)
        , test "the toggle shows every lane and then fewer again" <|
            \_ ->
                let
                    open =
                        step (toggle (render (allDays 5) state)) Event.click state

                    closedAgain =
                        step (toggle (render (allDays 5) open)) Event.click open
                in
                Expect.all
                    [ \_ -> render (allDays 5) open |> Query.findAll [ barButtons ] |> Query.count (Expect.equal 5)
                    , \_ -> render (allDays 5) open |> toggle |> Query.has [ S.text "Show fewer", attr "aria-expanded" "true" ]
                    , \_ -> render (allDays 5) closedAgain |> Query.findAll [ barButtons ] |> Query.count (Expect.equal 3)
                    ]
                    ()
        , test "the toggle is the row's first child, so it stays the same element" <|
            \_ ->
                render (allDays 5) state
                    |> Query.find [ cls "klar-time-grid__all-day" ]
                    |> Query.children []
                    |> Query.first
                    |> Query.has [ cls "klar-time-grid__all-day-toggle" ]
        , test "Norwegian" <|
            \_ ->
                TimeGrid.view GridMsg
                    [ TimeGrid.settings (Settings.withLocale Locale.nb settings)
                    , TimeGrid.remote Ids.string (TimeGrid.visibleRange state) (Remote.Loaded (allDays 5 ++ crowd))
                    ]
                    state
                    |> Query.fromHtml
                    |> Expect.all
                        [ toggle >> Query.has [ S.text "+2 til" ]
                        , moreButton >> Query.has [ S.text "+3" ]
                        ]
        ]
