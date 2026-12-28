module TimelineTest exposing (suite)

{-| Benchmark run 1, T10: no "Load more" button when there is nothing more, the level of
the day headings, and an id that can take focus.
-}

import Expect
import Html.Attributes
import Klar.Date as Date exposing (Date)
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Timeline as Timeline
import Klar.Timeline.Days as Days
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type Msg
    = More


events : List (Timeline.Event Msg)
events =
    [ Timeline.event "a" (Time.millisToPosix 1000) "Order shipped" ]


{-| A day of October 2026.
-}
day : Int -> Date
day n =
    case Date.fromParts 2026 10 n of
        Just date ->
            date

        Nothing ->
            day 1


timeline : List (Timeline.Attribute Msg) -> Query.Single Msg
timeline attributes =
    Timeline.view attributes events |> Query.fromHtml


suite : Test
suite =
    describe "Timeline"
        [ test "Load more is a button while there is more" <|
            \_ -> timeline [ Timeline.loadMore More (Remote.Loaded True) ] |> Query.has [ Selector.text "Load more" ]
        , test "when there is nothing more the button stays, unavailable, so that its focus is kept" <|
            \_ ->
                timeline [ Timeline.loadMore More (Remote.Loaded False) ]
                    |> Expect.all
                        [ Query.find [ Selector.tag "button" ] >> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-disabled" "true") ]
                        , Query.find [ Selector.tag "button" ] >> Query.hasNot [ Selector.disabled True ]
                        , Query.has [ Selector.text "No more events" ]
                        ]
        , test "while the next page loads the button is the same, busy and not disabled" <|
            \_ ->
                timeline [ Timeline.loadMore More Remote.Loading ]
                    |> Expect.all
                        [ Query.find [ Selector.tag "button" ] >> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-busy" "true") ]
                        , Query.find [ Selector.tag "button" ] >> Query.hasNot [ Selector.disabled True ]
                        , Query.has [ Selector.text "Loading more events ..." ]
                        ]
        , test "a refresh of the next page (Remote.refresh) is loading too" <|
            \_ ->
                timeline [ Timeline.loadMore More (Remote.refresh (Remote.Loaded True)) ]
                    |> Query.has [ Selector.text "Loading more events ..." ]
        , test "a failed next page turns the button into Try again, which loads more" <|
            \_ ->
                timeline [ Timeline.loadMore More (Remote.Failed (Remote.problem Remote.server)) ]
                    |> Expect.all
                        [ Query.find [ Selector.tag "button" ] >> Query.has [ Selector.text "Try again" ]
                        , Query.find [ Selector.tag "button" ] >> Event.simulate Event.click >> Event.expect More
                        ]
        , test "with a total the footer counts against it" <|
            \_ ->
                timeline [ Timeline.loadMore More (Remote.Loaded True), Timeline.total 340 ]
                    |> Query.has [ Selector.text "Showing 1 of 340 events" ]
        , test "and in Norwegian" <|
            \_ ->
                timeline [ Timeline.loadMore More (Remote.Loaded True), Timeline.total 340, Timeline.settings (Settings.withLocale Locale.nb Settings.default) ]
                    |> Query.has [ Selector.text "Viser 1 av 340 hendelser" ]
        , test "withHref makes the title a link" <|
            \_ ->
                Timeline.view [] [ Timeline.event "a" (Time.millisToPosix 1000) "Order 1042 shipped" |> Timeline.withHref (Link.internal "/orders/1042") ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "a", Selector.class "klar-timeline__title" ]
                    |> Query.has [ Selector.attribute (Html.Attributes.href "/orders/1042"), Selector.text "Order 1042 shipped" ]
        , test "withOnClick makes the title a button that sends the message" <|
            \_ ->
                Timeline.view [] [ Timeline.event "a" (Time.millisToPosix 1000) "Order 1042 shipped" |> Timeline.withOnClick More ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button", Selector.class "klar-timeline__title" ]
                    |> Event.simulate Event.click
                    |> Event.expect More
        , test "a day after now is Tomorrow" <|
            \_ ->
                Timeline.view [ Timeline.settings (atTime (Time.millisToPosix 1000)) ] [ Timeline.event "a" (Time.millisToPosix (86400000 + 1000)) "Delivery" ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Tomorrow" ]
        , test "until the zone is known the time column is wide enough for UTC" <|
            \_ ->
                timeline [] |> Query.has [ Selector.class "klar-timeline--utc" ]
        , test "a known zone needs no wide column" <|
            \_ ->
                timeline [ Timeline.settings (Settings.withZone Time.utc Settings.default) ]
                    |> Query.hasNot [ Selector.class "klar-timeline--utc" ]
        , test "ungrouped, events of several days show their date before the time" <|
            \_ ->
                Expect.equal [ ( [ "2 Jan 00:00", "1 Jan" ], True ), ( [ "00:00", "" ], False ) ]
                    [ ungrouped inUtc [ Timeline.event "b" (Time.millisToPosix 86400000) "Later", Timeline.dayEvent "a" (Date.fromEpochDay 0) "Earlier" ] [ "2 Jan 00:00", "1 Jan" ]
                    , ungrouped inUtc [ Timeline.event "b" (Time.millisToPosix 1000) "Later", Timeline.dayEvent "a" (Date.fromEpochDay 0) "Earlier" ] [ "00:00", "" ]
                    ]
        , test "ungrouped, the date has its year when the events or the time now are of another year" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        ungrouped inUtc [ Timeline.event "b" (Time.millisToPosix (86400000 * 400)) "Later", Timeline.event "a" (Time.millisToPosix 1000) "Earlier" ] [ "1971-02-05 00:00", "1970-01-01 00:00" ]
                            |> Expect.equal ( [ "1971-02-05 00:00", "1970-01-01 00:00" ], True )
                    , \_ ->
                        ungrouped (Settings.withNow (Time.millisToPosix (86400000 * 400)) inUtc) [ Timeline.event "b" (Time.millisToPosix 86400000) "Later", Timeline.event "a" (Time.millisToPosix 1000) "Earlier" ] [ "1970-01-02 00:00", "1970-01-01 00:00" ]
                            |> Expect.equal ( [ "1970-01-02 00:00", "1970-01-01 00:00" ], True )
                    ]
                    ()
        , test "ungrouped, the days are those of the zone in the settings" <|
            \_ ->
                -- 22:30 and 23:30 UTC are 23:30 and 00:30 one hour to the east
                ungrouped (Settings.withZone (Time.customZone 60 []) Settings.default)
                    [ Timeline.event "b" (Time.millisToPosix (84600 * 1000)) "Later", Timeline.event "a" (Time.millisToPosix (81000 * 1000)) "Earlier" ]
                    [ "2 Jan 00:30", "1 Jan 23:30" ]
                    |> Expect.equal ( [ "2 Jan 00:30", "1 Jan 23:30" ], True )
        , test "there is a day group per day" <|
            \_ ->
                Timeline.view [ Timeline.settings Settings.default ]
                    [ Timeline.event "b" (Time.millisToPosix (86400000 * 2)) "Later"
                    , Timeline.event "a" (Time.millisToPosix 1000) "Earlier"
                    ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-timeline__day" ]
                    |> Query.count (Expect.equal 2)
        , test "the day groups are keyed by their date, so a day added on top keeps the keys below it" <|
            \_ ->
                let
                    keys groups =
                        List.map Tuple.first (Days.dayKeys groups)
                in
                Expect.all
                    [ \_ -> keys [ ( day 3, () ), ( day 1, () ) ] |> Expect.equal [ "2026-10-03", "2026-10-01" ]
                    , \_ -> keys [ ( day 4, () ), ( day 3, () ), ( day 1, () ) ] |> Expect.equal [ "2026-10-04", "2026-10-03", "2026-10-01" ]
                    ]
                    ()
        , test "a day that comes back later in the list gets a key of its own" <|
            \_ ->
                Days.dayKeys [ ( day 3, () ), ( day 1, () ), ( day 3, () ) ]
                    |> List.map Tuple.first
                    |> Expect.equal [ "2026-10-03", "2026-10-01", "2026-10-03#2" ]
        , test "a failed next page that retrying cannot fix keeps the button, unavailable, without Try again" <|
            \_ ->
                timeline [ Timeline.loadMore More (Remote.Failed (Remote.problem Remote.forbidden)) ]
                    |> Expect.all
                        [ Query.find [ Selector.tag "button" ] >> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-disabled" "true"), Selector.text "Load more" ]
                        , Query.hasNot [ Selector.text "Try again" ]
                        ]
        , test "there is one status region in every state, so a change of its text is announced" <|
            \_ ->
                Expect.all
                    (List.map
                        (\html _ -> html |> Query.fromHtml |> Query.findAll [ Selector.attribute (Html.Attributes.attribute "role" "status"), Selector.class "klar-sr-only" ] |> Query.count (Expect.equal 1))
                        [ Timeline.viewRemote [] Remote.Loading
                        , Timeline.viewRemote [] (Remote.Loaded events)
                        , Timeline.viewRemote [] (Remote.Loaded [])
                        , Timeline.viewRemote [] (Remote.Failed (Remote.problem Remote.network))
                        ]
                    )
                    ()
        , test "a failure is said by that status, and the error state has no role of its own" <|
            \_ ->
                Timeline.viewRemote [] (Remote.Failed (Remote.problem Remote.network))
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.attribute (Html.Attributes.attribute "role" "alert") ] >> Query.count (Expect.equal 0)
                        , Query.find [ Selector.attribute (Html.Attributes.attribute "role" "status") ] >> Query.has [ Selector.text (Remote.title Locale.en (Remote.problem Remote.network)) ]
                        ]
        , test "the day headings are h3 by default" <|
            \_ -> timeline [] |> Query.has [ Selector.tag "h3", Selector.class "klar-timeline__day-title" ]
        , test "headingLevel changes them" <|
            \_ -> timeline [ Timeline.headingLevel 2 ] |> Query.has [ Selector.tag "h2", Selector.class "klar-timeline__day-title" ]
        , test "headingLevel stays within 1 to 6" <|
            \_ -> timeline [ Timeline.headingLevel 9 ] |> Query.has [ Selector.tag "h6", Selector.class "klar-timeline__day-title" ]
        , test "an id puts the DOM id and a focus stop on the timeline in every state" <|
            \_ ->
                Expect.all
                    (List.map
                        (\attributes _ -> timeline attributes |> Query.has [ Selector.id "log", Selector.attribute (Html.Attributes.tabindex -1) ])
                        [ [ Timeline.id "log" ]
                        , [ Timeline.id "log", Timeline.loadMore More (Remote.Loaded False) ]
                        ]
                    )
                    ()
        ]


inUtc : Settings.Settings
inUtc =
    Settings.withZone Time.utc Settings.default


{-| Those of the expected texts that the time cells of an ungrouped timeline show (in
their place), and whether the time column is the wide one.
-}
ungrouped : Settings.Settings -> List (Timeline.Event Msg) -> List String -> ( List String, Bool )
ungrouped settings list expected =
    let
        html =
            Timeline.view [ Timeline.settings settings, Timeline.ungrouped ] list |> Query.fromHtml

        shows index text =
            html
                |> Query.findAll [ Selector.class "klar-timeline__time" ]
                |> Query.index index
                |> Query.has [ Selector.exactText text ]
                |> (==) Expect.pass
    in
    ( expected
        |> List.indexedMap Tuple.pair
        |> List.filter (\( index, text ) -> text == "" || shows index text)
        |> List.map Tuple.second
    , Query.has [ Selector.class "klar-timeline--dated" ] html == Expect.pass
    )


atTime : Time.Posix -> Settings.Settings
atTime time =
    Settings.default |> Settings.withNow time
