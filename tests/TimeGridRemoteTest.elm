module TimeGridRemoteTest exposing (suite)

{-| The time grid's events in every state of their `Remote`: loading, failed (with
Try again), empty, data, refreshing and old. The root is the same `Freshness.region`
with the grid's id in every state, the events are drawn inside `Freshness.wrap`
whatever their freshness (the same buttons fresh, refreshing and old), data for
another range than the one shown is drawn as loading, the slots work in every state,
and the root's live region says the state, with the period when it just moved, in
English and Norwegian.
-}

import Expect
import Html.Attributes as Attr
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg
    | Retry


suite : Test
suite =
    describe "Klar.TimeGrid remote states"
        [ everyStateTests
        , stateTests
        , rangeTests
        , liveTests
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


ids : Ids String
ids =
    Ids.string


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc


state : TimeGrid.State
state =
    TimeGrid.init "bookings" |> TimeGrid.showDate tuesday


planning : TimeGrid.Event String
planning =
    TimeGrid.event "a" { title = "Planning", when = TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 11 30 } } []


network : Remote.Problem
network =
    Remote.problem Remote.network


{-| The six states, named.
-}
loading : Remote (List (TimeGrid.Event String))
loading =
    Remote.Loading


failed : Remote (List (TimeGrid.Event String))
failed =
    Remote.Failed network


empty : Remote (List (TimeGrid.Event String))
empty =
    Remote.Loaded []


data : Remote (List (TimeGrid.Event String))
data =
    Remote.Loaded [ planning ]


refreshing : Remote (List (TimeGrid.Event String))
refreshing =
    Remote.refresh data


old : Remote (List (TimeGrid.Event String))
old =
    Remote.settle refreshing (Err network)


everyState : List ( String, Remote (List (TimeGrid.Event String)) )
everyState =
    [ ( "loading", loading ), ( "failed", failed ), ( "empty", empty ), ( "data", data ), ( "refreshing", refreshing ), ( "old", old ) ]


attributes : Settings -> { from : Date, to : Date } -> Remote (List (TimeGrid.Event String)) -> List (TimeGrid.Attribute String Msg)
attributes given range remote =
    [ TimeGrid.settings given
    , TimeGrid.remote ids range remote
    , TimeGrid.hours { from = 8, to = 12 }
    , TimeGrid.slotMinutes 30
    , TimeGrid.onRetry Retry
    ]


renderIn : Settings -> { from : Date, to : Date } -> Remote (List (TimeGrid.Event String)) -> TimeGrid.State -> Query.Single Msg
renderIn given range remote current =
    TimeGrid.view GridMsg (attributes given range remote) current |> Query.fromHtml


render : Remote (List (TimeGrid.Event String)) -> Query.Single Msg
render remote =
    renderIn settings (TimeGrid.visibleRange state) remote state


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


spoken : Query.Single Msg -> Query.Single Msg
spoken root =
    root |> Query.children [ attr "role" "status" ] |> Query.first


eventButtons : Selector
eventButtons =
    S.all [ S.tag "button", S.class "klar-time-grid__event" ]


eachState : String -> (Query.Single Msg -> Expect.Expectation) -> Test
eachState name check =
    describe name
        (List.map (\( label, remote ) -> test label (\_ -> check (render remote))) everyState)



-- EVERY STATE


everyStateTests : Test
everyStateTests =
    describe "in every state"
        [ eachState "the root is the region with the grid's id"
            (Query.has [ S.id "bookings", S.class "klar-time-grid", S.class "klar-region", S.attribute (Attr.tabindex -1) ])
        , eachState "the live region is the root's first child, always there"
            (Query.children [] >> Query.first >> Query.has [ attr "role" "status" ])
        , eachState "the body is inside the freshness wrapper"
            (Query.find [ S.class "klar-fresh" ] >> Query.findAll [ S.id "bookings-body" ] >> Query.count (Expect.equal 1))
        , eachState "the events layer is there"
            (Query.findAll [ S.class "klar-time-grid__events" ] >> Query.count (Expect.equal 1))
        , eachState "the slot grid is there with its Tab stop"
            (Query.find [ attr "role" "grid" ] >> Query.findAll [ S.class "klar-time-grid__cell", S.attribute (Attr.tabindex 0) ] >> Query.count (Expect.equal 1))
        ]



-- EACH STATE


stateTests : Test
stateTests =
    describe "each state"
        [ test "loading: said, the events busy, no events" <|
            \_ ->
                render loading
                    |> Expect.all
                        [ spoken >> Query.has [ S.text "Loading events" ]
                        , Query.find [ S.class "klar-time-grid__status" ] >> Query.has [ S.text "Loading events" ]
                        , Query.find [ S.class "klar-time-grid__events" ] >> Query.has [ attr "aria-busy" "true" ]
                        , Query.findAll [ eventButtons ] >> Query.count (Expect.equal 0)
                        ]
        , test "not asked is loading" <|
            \_ ->
                render Remote.NotAsked
                    |> Expect.all
                        [ spoken >> Query.has [ S.text "Loading events" ]
                        , Query.find [ S.class "klar-time-grid__events" ] >> Query.has [ attr "aria-busy" "true" ]
                        ]
        , test "failed: said, with Try again that sends onRetry, and no events" <|
            \_ ->
                render failed
                    |> Expect.all
                        [ spoken >> Query.has [ S.text "Events could not be loaded: Can't reach the service" ]
                        , Query.find [ S.class "klar-time-grid__status" ] >> Query.has [ S.text "Events could not be loaded: Can't reach the service" ]
                        , Query.find [ S.tag "button", S.containing [ S.text "Try again" ] ] >> Event.simulate Event.click >> Event.expect Retry
                        , Query.findAll [ eventButtons ] >> Query.count (Expect.equal 0)
                        , Query.find [ S.class "klar-time-grid__events" ] >> Query.hasNot [ attr "aria-busy" "true" ]
                        ]
        , test "failed: the detail the server gave is shown too" <|
            \_ ->
                render (Remote.Failed (Remote.problem Remote.notFound |> Remote.withDetail "No person is called Berit."))
                    |> Query.has [ S.text "No person is called Berit." ]
        , test "failed for a reason a retry cannot fix: no Try again" <|
            \_ ->
                render (Remote.Failed (Remote.problem Remote.forbidden))
                    |> Query.findAll [ S.tag "button", S.containing [ S.text "Try again" ] ]
                    |> Query.count (Expect.equal 0)
        , test "failed and being tried again: the same Try again, busy" <|
            \_ ->
                render (Remote.refresh failed)
                    |> Query.findAll [ S.tag "button", S.containing [ S.text "Try again" ] ]
                    |> Query.count (Expect.equal 1)
        , test "empty: said quietly, the slots still usable" <|
            \_ ->
                render empty
                    |> Expect.all
                        [ spoken >> Query.has [ S.text "No events in this period" ]
                        , Query.find [ S.class "klar-time-grid__status" ] >> Query.has [ S.text "No events in this period" ]
                        , Query.find [ S.class "klar-time-grid__cell", S.attribute (Attr.tabindex 0) ] >> Query.has [ attr "data-minute" "480" ]
                        ]
        , test "data: the events, nothing said, no status" <|
            \_ ->
                render data
                    |> Expect.all
                        [ Query.findAll [ eventButtons ] >> Query.count (Expect.equal 1)
                        , Query.find [ S.class "klar-time-grid__status" ] >> Query.children [] >> Query.count (Expect.equal 0)
                        , Query.find [ S.class "klar-fresh" ] >> Query.hasNot [ attr "aria-busy" "true" ]
                        ]
        , test "refreshing: the same events, busy and dimmed, no marker" <|
            \_ ->
                render refreshing
                    |> Expect.all
                        [ Query.findAll [ S.id "bookings-event-a" ] >> Query.count (Expect.equal 1)
                        , Query.find [ S.class "klar-fresh" ] >> Query.has [ attr "aria-busy" "true", S.class "klar-refreshing" ]
                        , Query.findAll [ S.class "klar-stale" ] >> Query.count (Expect.equal 0)
                        ]
        , test "old: the same events, the old-data marker with Try again" <|
            \_ ->
                render old
                    |> Expect.all
                        [ Query.findAll [ S.id "bookings-event-a" ] >> Query.count (Expect.equal 1)
                        , Query.find [ S.class "klar-stale" ] >> Query.has [ S.text "Refresh failed: Can't reach the service" ]
                        , Query.find [ S.class "klar-stale" ] >> Query.find [ S.tag "button" ] >> Event.simulate Event.click >> Event.expect Retry
                        , Query.find [ S.class "klar-fresh__slot" ] >> Query.find [ attr "role" "status" ] >> Query.has [ S.text "Old data. Refresh failed: Can't reach the service." ]
                        ]
        , test "the event is the same element with data, refreshing and old" <|
            \_ ->
                Expect.all
                    (List.map
                        (\remote ->
                            \_ ->
                                render remote
                                    |> Query.find [ S.class "klar-fresh" ]
                                    |> Query.find [ S.class "klar-time-grid__body" ]
                                    |> Query.find [ S.class "klar-time-grid__events" ]
                                    |> Query.findAll [ S.id "bookings-event-a" ]
                                    |> Query.count (Expect.equal 1)
                        )
                        [ data, refreshing, old ]
                    )
                    ()
        ]



-- THE RANGE


rangeTests : Test
rangeTests =
    let
        lastWeek =
            { from = date 2026 12 7, to = date 2026 12 11 }
    in
    describe "data for another range than the one shown"
        [ test "data of last week is drawn as loading on this week" <|
            \_ ->
                renderIn settings lastWeek data state
                    |> Expect.all
                        [ Query.findAll [ eventButtons ] >> Query.count (Expect.equal 0)
                        , spoken >> Query.has [ S.text "Loading events" ]
                        , Query.find [ S.class "klar-time-grid__events" ] >> Query.has [ attr "aria-busy" "true" ]
                        ]
        , test "old data of last week too" <|
            \_ ->
                renderIn settings lastWeek old state
                    |> Expect.all
                        [ Query.findAll [ eventButtons ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ S.class "klar-stale" ] >> Query.count (Expect.equal 0)
                        ]
        , test "a failure of last week is not this week's: loading" <|
            \_ ->
                renderIn settings lastWeek failed state
                    |> Expect.all
                        [ Query.findAll [ S.tag "button", S.containing [ S.text "Try again" ] ] >> Query.count (Expect.equal 0)
                        , spoken >> Query.has [ S.text "Loading events" ]
                        ]
        , test "a range that holds this week (the whole week) is drawn" <|
            \_ ->
                renderIn settings { from = date 2026 12 14, to = date 2026 12 20 } data state
                    |> Expect.all
                        [ Query.findAll [ eventButtons ] >> Query.count (Expect.equal 1)
                        , spoken >> Query.hasNot [ S.text "Loading events" ]
                        ]
        , test "a range that misses the last shown day is drawn as loading" <|
            \_ ->
                renderIn settings { from = date 2026 12 14, to = date 2026 12 17 } data state
                    |> Query.findAll [ eventButtons ]
                    |> Query.count (Expect.equal 0)
        ]



-- LIVE TEXT


{-| The grid after Page Down: the work week of 21 December.
-}
nextWeek : TimeGrid.State
nextWeek =
    TimeGrid.update (Core.SlotMsg (Core.SlotPeriod (date 2026 12 22) { date = date 2026 12 22, resource = Nothing, minute = 480 })) state
        |> Tuple.first


liveTests : Test
liveTests =
    let
        thisWeek =
            TimeGrid.visibleRange state

        shown =
            TimeGrid.visibleRange nextWeek
    in
    describe "what the root's live region says"
        [ test "a new period that loads says the dates and that it loads" <|
            \_ ->
                renderIn settings thisWeek data nextWeek
                    |> spoken
                    |> Query.has [ S.text "Showing Monday 21 December to Friday 25 December. Loading events" ]
        , test "then that it is empty" <|
            \_ ->
                renderIn settings shown empty nextWeek
                    |> spoken
                    |> Query.has [ S.text "Showing Monday 21 December to Friday 25 December. No events in this period" ]
        , test "or that it failed" <|
            \_ ->
                renderIn settings shown failed nextWeek
                    |> spoken
                    |> Query.has [ S.text "Showing Monday 21 December to Friday 25 December. Events could not be loaded: Can't reach the service" ]
        , test "or only the dates once its events are there" <|
            \_ ->
                renderIn settings shown data nextWeek
                    |> spoken
                    |> Expect.all
                        [ Query.has [ S.text "Showing Monday 21 December to Friday 25 December." ]
                        , Query.hasNot [ S.text "Loading" ]
                        , Query.hasNot [ S.text "No events" ]
                        ]
        , test "a gesture's step is said alone" <|
            \_ ->
                let
                    cell =
                        { date = tuesday, resource = Nothing, minute = 540 }

                    selecting =
                        TimeGrid.update (Core.SlotMsg (Core.SlotSelect { anchor = cell, end = cell, slot = 30 })) state |> Tuple.first
                in
                renderIn settings thisWeek empty selecting
                    |> spoken
                    |> Expect.all
                        [ Query.has [ S.text "New event, Tuesday 15 December, 09:00 to 09:30." ]
                        , Query.hasNot [ S.text "No events in this period" ]
                        ]
        , test "in Norwegian" <|
            \_ ->
                Expect.all
                    [ \_ -> renderIn (Settings.withLocale Locale.nb settings) thisWeek loading state |> spoken |> Query.has [ S.text "Laster hendelser" ]
                    , \_ -> renderIn (Settings.withLocale Locale.nb settings) thisWeek empty state |> spoken |> Query.has [ S.text "Ingen hendelser i denne perioden" ]
                    , \_ -> renderIn (Settings.withLocale Locale.nb settings) thisWeek failed state |> spoken |> Query.has [ S.text "Kunne ikke laste hendelser: Ingen kontakt med tjenesten" ]
                    , \_ ->
                        renderIn (Settings.withLocale Locale.nb settings) thisWeek data nextWeek
                            |> spoken
                            |> Query.has [ S.text "Viser mandag 21. desember til fredag 25. desember. Laster hendelser" ]
                    ]
                    ()
        ]
