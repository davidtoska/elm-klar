module Page.Reports.Csat exposing (Msg, State, init, open, update, view)

{-| Report: customer satisfaction (screen 25). The share of good ratings with the response
rate, how the ratings are spread, the trend, and what customers wrote with a link to the
ticket. The number is the dashboard tile's for the same days.
-}

import Api
import Api.Ratings as Ratings
import Context exposing (Context, Out(..))
import Copy
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Dashboard exposing (ticketsRoute)
import Route


type alias State =
    { report : Remote Ratings.Report
    , address : String
    , comments : Table.State Int
    }


type Msg
    = Got String (Result Api.Failure Ratings.Report)
    | CommentsMsg Table.Msg
    | Retry


init : State
init =
    { report = Remote.NotAsked, address = "", comments = Table.init "csat-comments" }


open : Context -> String -> State -> ( State, Cmd Msg )
open context address state =
    ( { state | report = Remote.refresh state.report, address = address }
    , Api.get (Context.locale context) ("/api/reports/csat?" ++ address) Ratings.report (Got address)
    )


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    case msg of
        Got address result ->
            if address /= state.address then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok report ->
                        ( { state | report = Remote.settle state.report (Ok report) }, Cmd.none, Nothing )

                    Err failure ->
                        ( { state | report = Remote.settle state.report (Err failure.problem) }
                        , Cmd.none
                        , if Api.expired failure then
                            Just SessionEnded

                          else
                            Nothing
                        )

        CommentsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.comments
            in
            ( { state | comments = table }, Cmd.map CommentsMsg cmd, Nothing )

        Retry ->
            open context state.address state |> (\( next, cmd ) -> ( next, cmd, Nothing ))


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings

        percent share =
            Format.percent l 0 (share / 100)

        stat id label read =
            Stat.view [ Stat.id id, Stat.label label, Stat.settings settings, Stat.onRetry Retry, Stat.remote state.report read ]
    in
    Layout.stack [ Layout.gap 4, Layout.id "report-csat" ]
        [ Layout.grid [ Layout.columns 3, Layout.minColumn 220, Layout.gap 4 ]
            [ stat "stat-csat-good"
                (Copy.p l "Gode vurderinger (4 eller 5)" "Good ratings (4 or 5)")
                (\r ->
                    [ Stat.value
                        (if r.score.ratings == 0 then
                            "-"

                         else
                            percent r.score.good
                        )
                    , Stat.caption (Copy.p l (String.fromInt r.score.ratings ++ " vurderinger") (String.fromInt r.score.ratings ++ " ratings"))
                    ]
                )
            , stat "stat-csat-rate"
                (Copy.p l "Svarprosent" "Response rate")
                (\r ->
                    [ Stat.value (percent r.score.responseRate)
                    , Stat.caption (Copy.p l ("av " ++ String.fromInt r.score.requests ++ " spurte kunder") ("of " ++ String.fromInt r.score.requests ++ " customers asked"))
                    ]
                )
            , stat "stat-csat-bad"
                (Copy.p l "Dårlige vurderinger (1 eller 2)" "Bad ratings (1 or 2)")
                (\r ->
                    Stat.int r.bad
                        :: (if r.bad == 0 then
                                []

                            else
                                [ Stat.href (Link.internal (Route.href (ticketsRoute r.badQuery))) ]
                           )
                )
            ]
        , Layout.grid [ Layout.columns 3, Layout.minColumn 280, Layout.gap 4 ]
            [ Layout.stack [ Layout.gap 2, Layout.id "csat-spread" ]
                [ Text.headingAt 2 (Copy.p l "Fordeling" "Distribution")
                , Chart.donutRemote
                    [ Chart.id "chart-csat-spread"
                    , Chart.ariaLabel (Copy.p l "Vurderinger etter poeng" "Ratings by score")
                    , Chart.settings settings
                    , Chart.onRetry Retry
                    , Chart.emptyText (noRatings settings)
                    ]
                    (Remote.map segments state.report |> Remote.map (List.map (\( n, count ) -> segment settings n count)))
                ]
            , Layout.stack [ Layout.gap 2, Layout.columnSpan 2, Layout.id "csat-trend" ]
                [ Text.headingAt 2 (Copy.p l "Utvikling" "Trend")
                , trend settings state
                ]
            ]
        , Layout.stack [ Layout.gap 2, Layout.id "csat-comments-section" ]
            [ Text.headingAt 2 (Copy.p l "Hva kundene skrev" "What customers wrote")
            , comments settings state
            ]
        ]


noRatings : Settings -> String
noRatings settings =
    Copy.p (Settings.locale settings) "Ingen vurderinger i perioden." "No ratings in the period."


{-| Scores 5 to 1 with their counts; empty when nothing was rated, so the chart says so.
-}
segments : Ratings.Report -> List ( Int, Int )
segments report =
    if report.score.ratings == 0 then
        []

    else
        List.indexedMap (\i n -> ( i + 1, n )) report.scores |> List.reverse


segment : Settings -> Int -> Int -> Chart.Segment
segment settings n count =
    Chart.segment (String.fromInt n ++ " " ++ Copy.p (Settings.locale settings) "av 5" "of 5") (toFloat count)
        |> Chart.segmentTone
            (if n >= 4 then
                Theme.Success

             else if n == 3 then
                Theme.Warning

             else
                Theme.Danger
            )


trend : Settings -> State -> Html Msg
trend settings state =
    let
        l =
            Settings.locale settings

        label granularity key =
            if granularity == "month" then
                key

            else
                String.dropLeft 5 key
    in
    Chart.comboRemote
        [ Chart.id "chart-csat"
        , Chart.ariaLabel (Copy.p l "Antall vurderinger og andel gode" "Number of ratings and the share that is good")
        , Chart.settings settings
        , Chart.onRetry Retry
        , Chart.legend
        , Chart.maxLabels 12
        , Chart.secondaryUnit "%"
        , Chart.secondaryYMin 0
        , Chart.secondaryYMax 100
        , Chart.emptyText (noRatings settings)
        ]
        (Remote.map
            (\r ->
                Chart.byCategory (List.map (.key >> label r.granularity) r.buckets)
                    [ Chart.series (Copy.p l "Vurderinger" "Ratings") (List.map (.ratings >> toFloat) r.buckets) |> Chart.asBars
                    , Chart.seriesMaybe (Copy.p l "Andel gode" "Good share")
                        (List.map
                            (\b ->
                                if b.ratings == 0 then
                                    Nothing

                                else
                                    Just b.good
                            )
                            r.buckets
                        )
                        |> Chart.secondaryAxis
                    ]
            )
            state.report
        )


comments : Settings -> State -> Html Msg
comments settings state =
    let
        l =
            Settings.locale settings
    in
    Table.view CommentsMsg
        [ Table.columns
            [ Table.badge (Table.columnId "score") (Copy.p l "Poeng" "Score") (\c -> ( scoreTone c.score, String.fromInt c.score )) [ Table.width 90, Table.sortNumber (.score >> toFloat) ]
            , Table.text (Table.columnId "comment") (Copy.p l "Kommentar" "Comment") .comment [ Table.minWidth 260 ]
            , Table.custom (Table.columnId "ticket")
                (Copy.p l "Sak" "Ticket")
                (\c -> Html.a [ Attr.href (Route.href (Route.Ticket c.id)) ] [ Html.text ("#" ++ String.fromInt c.id ++ " " ++ c.subject) ])
                [ Table.minWidth 220, Table.sortText .subject ]
            , Table.text (Table.columnId "customer") (Copy.p l "Kunde" "Customer") .customer [ Table.minWidth 160 ]
            , Table.text (Table.columnId "at") (Copy.p l "Vurdert" "Rated") (.at >> Fmt.dateTime settings) [ Table.unsortable, Table.minWidth 150 ]
            ]
        , Table.rowId Ids.int .id
        , Table.rowLabel .subject
        , Table.remote (Remote.map .comments state.report)
        , Table.onRetry Retry
        , Table.exportCsv "ratings.csv"
        , Table.ariaLabel (Copy.p l "Kommentarer fra kunder" "Comments from customers")
        , Table.settings settings
        , Table.emptyState [ EmptyState.title (Copy.p l "Ingen kommentarer i perioden" "No comments in the period"), EmptyState.settings settings ]
        ]
        state.comments


scoreTone : Int -> Theme.Tone
scoreTone n =
    if n >= 4 then
        Theme.Success

    else if n == 3 then
        Theme.Warning

    else
        Theme.Danger
