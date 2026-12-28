module StaleDataTest exposing (suite)

{-| Old and refreshing data (`Remote.Kept`): the pure functions of `Klar.Remote`,
and what each data component draws for it.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.CommandPalette as CommandPalette
import Klar.ErrorState as ErrorState
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote(..))
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.StatusPage as StatusPage
import Klar.Table as Table
import Klar.Timeline as Timeline
import Klar.Tree as Tree
import Support.Orders as Orders
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type Msg
    = Retry
    | TreeMsg Tree.Msg
    | PaletteMsg CommandPalette.Msg


suite : Test
suite =
    describe "Stale and refreshing data"
        [ transitions
        , retrying
        , reading
        , components
        , containers
        , palette
        , traps
        ]


at : Int -> Time.Posix
at minutes =
    Time.millisToPosix (minutes * 60 * 1000)


{-| 14:05 in UTC.
-}
fourteenOhFive : Time.Posix
fourteenOhFive =
    at (14 * 60 + 5)


failure : Remote.Problem
failure =
    Remote.problem Remote.network


look : Remote a -> { data : Maybe a, at : Maybe Time.Posix, stale : Bool, refreshing : Bool }
look remote =
    { data = Remote.toMaybe remote, at = Remote.loadedAt remote, stale = Remote.isStale remote, refreshing = Remote.isRefreshing remote }


stale : Remote Int
stale =
    Remote.refreshWith (Remote.refreshWith Loading (Ok 7) fourteenOhFive) (Err failure) (at 1000)


transitions : Test
transitions =
    describe "refresh and refreshWith"
        [ test "the first answer is fresh data that knows when it came" <|
            \_ ->
                let
                    first =
                        Remote.refreshWith Loading (Ok 7) fourteenOhFive
                in
                Expect.equal { data = Just 7, at = Just fourteenOhFive, stale = False, refreshing = False } (look first)
        , test "a failure with nothing to show is a plain Failed" <|
            \_ ->
                Expect.equal
                    [ Failed failure, Failed failure, Failed failure ]
                    [ Remote.refreshWith NotAsked (Err failure) (at 1)
                    , Remote.refreshWith Loading (Err failure) (at 1)
                    , Remote.refreshWith (Failed failure) (Err failure) (at 1)
                    ]
        , test "a failure while data is shown keeps the data, the time and the reason" <|
            \_ ->
                Expect.equal ( { data = Just 7, at = Just fourteenOhFive, stale = True, refreshing = False }, Just failure )
                    ( look stale, Remote.staleProblem stale )
        , test "a failure on plain Loaded data keeps it, without a time" <|
            \_ ->
                let
                    old =
                        Remote.refreshWith (Loaded 3) (Err failure) (at 5)
                in
                Expect.equal ( Just 3, Nothing, True ) ( Remote.toMaybe old, Remote.loadedAt old, Remote.isStale old )
        , test "refresh keeps the data and marks it busy" <|
            \_ ->
                let
                    busy =
                        Remote.refresh (Remote.refreshWith Loading (Ok 7) fourteenOhFive)
                in
                Expect.equal ( { data = Just 7, at = Just fourteenOhFive, stale = False, refreshing = True }, False ) ( look busy, Remote.isLoading busy )
        , test "refresh of old data keeps it old, and busy" <|
            \_ ->
                let
                    busy =
                        Remote.refresh stale
                in
                Expect.equal { data = Just 7, at = Just fourteenOhFive, stale = True, refreshing = True } (look busy)
        , test "refresh of nothing goes to Loading" <|
            \_ -> Expect.equal [ Loading, Loading ] [ Remote.refresh NotAsked, Remote.refresh Loading ]
        , test "plain Loaded data can be refreshed" <|
            \_ -> Expect.equal ( Just 1, True ) ( Remote.toMaybe (Remote.refresh (Loaded 1)), Remote.isRefreshing (Remote.refresh (Loaded 1)) )
        , test "the next good answer makes old data fresh again" <|
            \_ ->
                let
                    again =
                        Remote.refreshWith (Remote.refresh stale) (Ok 9) (at 2000)
                in
                Expect.equal { data = Just 9, at = Just (at 2000), stale = False, refreshing = False } (look again)
        , test "another failure keeps the first time" <|
            \_ ->
                Expect.equal (Just fourteenOhFive) (Remote.loadedAt (Remote.refreshWith (Remote.refresh stale) (Err failure) (at 3000)))
        ]


retrying : Test
retrying =
    let
        again =
            Remote.refresh (Failed failure)

        busyRetry =
            Query.find [ Selector.tag "button", Selector.class "klar-button--loading" ]
                >> Query.has [ text "Try again", ariaBusy ]
    in
    describe "trying a failure again"
        [ test "refresh of a failure keeps it, marked as on its way" <|
            \_ ->
                Expect.equal ( True, True, False )
                    ( Remote.isFailed again, Remote.isRefreshing again, Remote.isLoading again )
        , test "the kind and the texts of the problem stay" <|
            \_ ->
                case again of
                    Failed problem ->
                        Expect.equal ( Remote.kind failure, Remote.title Locale.en failure ) ( Remote.kind problem, Remote.title Locale.en problem )

                    _ ->
                        Expect.fail "not a failure"
        , test "a plain failure is not on its way" <|
            \_ -> Expect.equal False (Remote.isRefreshing (Failed failure))
        , test "a good answer replaces it" <|
            \_ -> Expect.equal (Loaded 3) (Remote.settle again (Ok 3))
        , test "a bad answer is a plain failure again" <|
            \_ ->
                Expect.equal ( Failed failure, False )
                    ( Remote.settle again (Err failure), Remote.isRefreshing (Remote.settle again (Err failure)) )
        , test "refreshing twice is the same as once" <|
            \_ -> Expect.equal again (Remote.refresh again)
        , test "map keeps the mark" <|
            \_ -> Expect.equal True (Remote.isRefreshing (Remote.map ((+) 1) (Remote.refresh (Failed failure))))
        , test "an error state of a failure tried again keeps its button, busy" <|
            \_ ->
                case again of
                    Failed problem ->
                        html (ErrorState.view [ ErrorState.onRetry Retry ] problem)
                            |> busyRetry

                    _ ->
                        Expect.fail "not a failure"
        , test "the button of a plain failure is not busy" <|
            \_ ->
                html (ErrorState.view [ ErrorState.onRetry Retry ] failure)
                    |> Expect.all
                        [ Query.has [ Selector.tag "button", text "Try again" ]
                        , Query.hasNot [ Selector.class "klar-button--loading" ]
                        ]
        , test "a status page of a failure tried again keeps its button, busy" <|
            \_ ->
                case again of
                    Failed problem ->
                        html (StatusPage.view [ StatusPage.onRetry Retry ] (StatusPage.fromProblem problem))
                            |> busyRetry

                    _ ->
                        Expect.fail "not a failure"
        , test "RemoteView keeps the failure, not a skeleton, while it is tried again" <|
            \_ ->
                Html.div [] (RemoteView.view [ RemoteView.onRetry Retry ] again (\n -> [ Html.text (String.fromInt n) ]))
                    |> html
                    |> busyRetry
        , test "RemoteView says Loading while a failure is tried again, and the failure when it comes back" <|
            \_ ->
                let
                    status remote =
                        Html.div [] (RemoteView.view [ RemoteView.onRetry Retry ] remote (\n -> [ Html.text (String.fromInt n) ]))
                            |> html
                            |> Query.findAll [ Selector.class "klar-sr-only", Selector.attribute (Attr.attribute "role" "status") ]
                            |> Query.first
                in
                Expect.all
                    [ \_ -> status again |> Query.has [ text "Loading" ]
                    , \_ -> status (Remote.settle again (Err failure)) |> Query.has [ text "Can't reach the service" ]
                    ]
                    ()
        , test "a table keeps its failure row while it is tried again" <|
            \_ ->
                Orders.render [ Table.remote (Remote.refresh (Failed failure)), Table.onRetry Orders.Retried ] (Table.init "orders")
                    |> Query.fromHtml
                    |> busyRetry
        , test "a tile keeps its failure while it is tried again" <|
            \_ ->
                html (Stat.view [ Stat.label "Open orders", Stat.onRetry Retry, Stat.remote (Remote.refresh (Failed failure)) (\n -> [ Stat.int n ]) ])
                    |> busyRetry
        ]


reading : Test
reading =
    describe "reading kept data"
        [ test "map, toMaybe and withDefault see the data" <|
            \_ -> Expect.equal ( Just 8, 7, True ) ( Remote.toMaybe (Remote.map ((+) 1) stale), Remote.withDefault 0 stale, Remote.isLoaded stale )
        , test "map keeps the time and the reason" <|
            \_ ->
                let
                    mapped =
                        Remote.map String.fromInt stale
                in
                Expect.equal ( Just fourteenOhFive, True ) ( Remote.loadedAt mapped, Remote.isStale mapped )
        , test "only old data is stale" <|
            \_ ->
                Expect.equal [ False, False, False, False, True ]
                    (List.map Remote.isStale [ NotAsked, Loading, Loaded 1, Remote.refresh (Loaded 1), stale ])
        , test "staleIn names the stale parts, for the notice of the page" <|
            \_ ->
                Expect.equal [ "figures" ]
                    (List.concat [ Remote.staleIn "orders" (Loaded 1), Remote.staleIn "figures" stale, Remote.staleIn "stock" Loading ])
        ]


html : Html Msg -> Query.Single Msg
html =
    Query.fromHtml


text : String -> Selector.Selector
text =
    Selector.text


ariaBusy : Selector.Selector
ariaBusy =
    Selector.attribute (Attr.attribute "aria-busy" "true")


components : Test
components =
    let
        orders data extra =
            Orders.render (Table.remote data :: Table.onRetry Orders.Retried :: extra) (Table.init "orders")
                |> Query.fromHtml

        oldOrders =
            Remote.refreshWith (Remote.refreshWith Loading (Ok Orders.curated) fourteenOhFive) (Err failure) (at 1000)

        tile extra =
            Stat.view ([ Stat.label "Open orders", Stat.onRetry Retry ] ++ extra)

        history extra =
            Timeline.viewRemote extra (Remote.map (\_ -> []) stale)
    in
    describe "the components"
        [ test "a table keeps its rows and says how old they are" <|
            \_ ->
                orders oldOrders []
                    |> Expect.all
                        [ Query.has [ text "Old data from 14:05" ]
                        , Query.has [ text "ORD-2001" ]
                        , Query.has [ Selector.tag "button", text "Try again" ]
                        ]
        , test "a table that refreshes is busy and shows the progress line" <|
            \_ ->
                orders (Remote.refresh (Loaded Orders.curated)) []
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-table--refreshing" ]
                        , Query.find [ Selector.class "klar-table__progress" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                        ]
        , test "a table with fresh data says nothing about age" <|
            \_ -> orders (Remote.refreshWith Loading (Ok Orders.curated) fourteenOhFive) [] |> Query.hasNot [ text "Old data" ]
        , test "the table speaks Norwegian when asked" <|
            \_ -> orders oldOrders [ Table.settings (Settings.withLocale Locale.nb Settings.default) ] |> Query.has [ text "Gamle data fra kl. 14:05" ]
        , test "the zone decides the time" <|
            \_ -> orders oldOrders [ Table.settings (Settings.withZone (Time.customZone 120 []) Settings.default) ] |> Query.has [ text "Old data from 16:05" ]
        , test "a zone that was never given says so: the time ends in UTC" <|
            \_ -> orders oldOrders [] |> Query.has [ text "Old data from 14:05 UTC" ]
        , test "a known zone, even UTC, does not" <|
            \_ -> orders oldOrders [ Table.settings (Settings.withZone Time.utc Settings.default) ] |> Query.hasNot [ text "UTC" ]
        , test "a tile shows the old number with the time, and is a plain block with its retry" <|
            \_ ->
                html (tile [ Stat.remote stale (\n -> [ Stat.int n ]), Stat.onClick Retry ])
                    |> Expect.all
                        [ Query.has [ text "7", text "Old data from 14:05" ]
                        , Query.hasNot [ Selector.tag "button", Selector.class "klar-stat--interactive" ]
                        ]
        , test "a tile that refreshes is busy" <|
            \_ ->
                html (tile [ Stat.remote (Remote.refresh (Loaded 4)) (\n -> [ Stat.int n ]) ])
                    |> Query.has [ ariaBusy, text "4" ]
        , test "a chart with old data keeps drawing it and says so" <|
            \_ ->
                html (Chart.lineRemote [ Chart.title "Sales", Chart.onRetry Retry ] (Remote.map (\_ -> Chart.byCategory [] [ Chart.series "2026" [ 1, 2, 3 ] ]) stale))
                    |> Query.has [ text "Old data from 14:05", Selector.class "klar-chart" ]
        , test "a sparkline says it in its label" <|
            \_ ->
                html (Chart.sparklineRemote [] (Remote.map (\_ -> [ 1, 2, 3 ]) stale))
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Trend: 3 points, low 1, high 3, from 1 to 3. Old data from 14:05 UTC") ]
        , test "a timeline marks old data" <|
            \_ ->
                html (history [ Timeline.onRetry Retry ])
                    |> Query.has [ text "Old data from 14:05" ]
        , test "a tree marks old data" <|
            \_ ->
                html
                    (Tree.viewRemote TreeMsg
                        [ Tree.onRetry Retry ]
                        (Tree.init "tree")
                        (Remote.refreshWith (Remote.refreshWith Loading (Ok [ Tree.leaf Ids.string "a" "Alpha" ]) fourteenOhFive) (Err failure) (at 1000))
                    )
                    |> Query.has [ text "Old data from 14:05", text "Alpha" ]
        , test "the marker is announced politely, says why, and has a retry button" <|
            \_ ->
                html (history [ Timeline.onRetry Retry ])
                    |> Query.find [ Selector.class "klar-fresh__slot" ]
                    |> Expect.all
                        [ Query.find [ Selector.attribute (Attr.attribute "role" "status") ]
                            >> Query.has [ text "Old data from 14:05 UTC. Refresh failed: Can't reach the service." ]
                        , Query.find [ Selector.class "klar-stale" ] >> Query.has [ text "Refresh failed: Can't reach the service" ]
                        , Query.has [ Selector.tag "button", text "Try again" ]
                        ]
        , test "a problem that retrying cannot fix has no retry button" <|
            \_ ->
                html
                    (Timeline.viewRemote
                        [ Timeline.onRetry Retry ]
                        (Remote.refreshWith (Loaded []) (Err (Remote.problem Remote.forbidden)) (at 1))
                    )
                    |> Expect.all [ Query.has [ text "Old data" ], Query.hasNot [ Selector.tag "button" ] ]
        ]


containers : Test
containers =
    let
        body data =
            Card.view [ Card.title "Order" ]
                (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.loadingLabel "Loading order" ] data (\n -> [ Html.text ("Order " ++ String.fromInt n) ]))
                |> Query.fromHtml
    in
    describe "RemoteView in a card"
        [ test "loading is busy and says what is loading" <|
            \_ ->
                body Loading
                    |> Expect.all
                        [ Query.has [ ariaBusy, text "Loading order" ]
                        , Query.hasNot [ text "Order 1" ]
                        ]
        , test "NotAsked looks the same" <|
            \_ -> body NotAsked |> Query.has [ ariaBusy ]
        , test "failure has a retry" <|
            \_ -> body (Failed failure) |> Query.has [ Selector.tag "button", text "Try again" ]
        , test "data calls the function" <|
            \_ -> body (Loaded 1) |> Query.has [ text "Order 1" ]
        , test "old data stays, marked" <|
            \_ -> body stale |> Query.has [ text "Order 7", text "Old data from 14:05" ]
        , test "refreshing data stays, busy" <|
            \_ -> body (Remote.refresh (Loaded 2)) |> Query.has [ text "Order 2", ariaBusy ]
        , test "the page notice names what is old" <|
            \_ ->
                Alert.stale [] Retry [ "orders", "figures" ]
                    |> Query.fromHtml
                    |> Query.has [ text "orders and figures", text "Try again" ]
        , test "the page notice is empty when nothing is old" <|
            \_ -> Alert.stale [] Retry [] |> Query.fromHtml |> Query.hasNot [ Selector.class "klar-alert" ]
        ]


palette : Test
palette =
    let
        open =
            CommandPalette.init "palette" |> CommandPalette.open "opener" |> Tuple.first |> CommandPalette.setQuery "ada"

        drawn state hits =
            CommandPalette.view PaletteMsg [ CommandPalette.sections [ CommandPalette.remote "Customers" hits ] ] state
                |> (\overlay -> Overlay.host { attributes = [], page = [], overlays = [ overlay ] })
                |> Query.fromHtml

        view hits =
            drawn open hits

        -- "ada" typed into the box, before the pause in the typing: the
        -- application has not been asked yet
        typing =
            case
                drawn (CommandPalette.init "palette" |> CommandPalette.open "opener" |> Tuple.first) NotAsked
                    |> Query.find [ Selector.id "palette-input" ]
                    |> Event.simulate (Event.input "ada")
                    |> Event.toResult
            of
                Ok (PaletteMsg inner) ->
                    CommandPalette.update inner (CommandPalette.init "palette" |> CommandPalette.open "opener" |> Tuple.first) |> Tuple.first

                _ ->
                    open
    in
    describe "the command palette"
        [ test "does not say No results before the answer is there" <|
            \_ ->
                Expect.all
                    [ \_ -> drawn typing NotAsked |> Query.hasNot [ text "No results" ]
                    , \_ -> view Loading |> Query.hasNot [ text "No results" ]
                    ]
                    ()
        , test "NotAsked while the typing has not paused shows a loading row" <|
            \_ -> drawn typing NotAsked |> Query.has [ Selector.class "klar-skeleton" ]
        , test "NotAsked once the query has settled shows no loading row: nothing is coming" <|
            \_ -> view NotAsked |> Query.hasNot [ Selector.class "klar-skeleton" ]
        , test "an empty answer does say it" <|
            \_ -> view (Loaded []) |> Query.has [ text "No results" ]
        , test "old hits stay, marked" <|
            \_ ->
                view (Remote.refreshWith (Remote.refreshWith Loading (Ok [ CommandPalette.item "Ada Lovelace" Retry ]) fourteenOhFive) (Err failure) (at 1000))
                    |> Query.has [ text " Lovelace", text "Old data from 14:05" ]
        ]


traps : Test
traps =
    describe "the data is given once, with its state: the Remote"
        [ test "a line chart from a loading Remote is busy" <|
            \_ ->
                html (Chart.lineRemote [] Loading)
                    |> Query.has [ ariaBusy ]
        , test "a line chart from a failed Remote shows the problem" <|
            \_ ->
                html (Chart.lineRemote [] (Failed failure))
                    |> Query.has [ text "Can't reach the service" ]
        , test "a line chart from a loaded Remote draws the data" <|
            \_ ->
                html (Chart.lineRemote [] (Loaded (Chart.byCategory [ "Jan" ] [ Chart.series "a" [ 1 ] ])))
                    |> Expect.all [ Query.hasNot [ ariaBusy ], Query.has [ Selector.class "klar-chart--line" ] ]
        , test "a donut, a gauge and a meter from a loading Remote are busy" <|
            \_ ->
                Expect.all
                    [ \_ -> html (Chart.donutRemote [] Loading) |> Query.has [ ariaBusy ]
                    , \_ -> html (Chart.gaugeRemote [] Loading) |> Query.has [ ariaBusy ]
                    , \_ -> html (Chart.meterRemote [] Loading) |> Query.has [ ariaBusy ]
                    , \_ -> html (Chart.sparklineRemote [] Loading) |> Query.has [ ariaBusy ]
                    ]
                    ()
        , test "a tile from a loading Remote is busy" <|
            \_ ->
                html (Stat.view [ Stat.label "x", Stat.remote Loading (\_ -> []) ])
                    |> Query.has [ ariaBusy ]
        , test "a tile from a failed Remote shows the problem" <|
            \_ ->
                html (Stat.view [ Stat.label "x", Stat.remote (Failed failure) (\_ -> []) ])
                    |> Query.has [ text "Can't reach the service" ]
        , test "a timeline from a loading Remote is busy" <|
            \_ ->
                html (Timeline.viewRemote [] Loading)
                    |> Query.has [ ariaBusy ]
        ]
