module Page.Home exposing (Model, Msg, init, update, view)

{-| The home page: the existing tiles and charts, company figures for those who may see
reports and team figures for those who lead a team.
-}

import Api exposing (Dashboard, Failure)
import Context exposing (Context)
import Copy
import Copy.Labels as Labels
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Route
import Ui


type alias Model =
    { dashboard : Remote Dashboard }


type Msg
    = Got (Result Failure Dashboard)
    | Refresh


init : Context -> ( Model, Cmd Msg )
init ctx =
    if showsFigures ctx then
        ( { dashboard = Remote.Loading }, load (Ui.lang ctx) )

    else
        ( { dashboard = Remote.NotAsked }, Cmd.none )


showsFigures : Context -> Bool
showsFigures ctx =
    ctx.can "reports.view" || ctx.can "leave.viewTeam"


load : Locale.Locale -> Cmd Msg
load locale =
    Api.get locale "/api/dashboard" Api.dashboardDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        Got result ->
            ( { model | dashboard = Ui.settle model.dashboard result }, Cmd.none, Ui.expired result )

        Refresh ->
            ( { model | dashboard = Remote.refresh model.dashboard |> startIfEmpty }, load (Ui.lang ctx), False )


startIfEmpty : Remote a -> Remote a
startIfEmpty remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.t ctx
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t Copy.navDashboard)
            , PageHeader.subtitle (t (Copy.signedInAs ctx.user.name))
            , PageHeader.actions [ Button.view [ Button.secondary, Button.settings ctx.settings, Button.icon Icon.refresh, Button.onClick Refresh ] (t Copy.retry) ]
            ]
        , if showsFigures ctx then
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.id "dashboard", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
                    model.dashboard
                    (\d ->
                        [ Text.muted
                            (t
                                (if d.scope == "company" then
                                    Copy.dashboardCompany

                                 else
                                    Copy.dashboardTeam
                                )
                            )
                        , Layout.grid [ Layout.minColumn 200, Layout.gap 4 ]
                            [ Ui.statCard ctx.settings (t Copy.headcount) d.headcount Icon.users
                            , Ui.statCard ctx.settings (t Copy.onLeaveToday) d.onLeaveToday Icon.user
                            , Ui.statCard ctx.settings (t Copy.pendingApprovals) d.pendingLeave Icon.refresh
                            , Ui.statCard ctx.settings (t Copy.openReviews) d.openReviews Icon.layers
                            , Ui.statCard ctx.settings (t Copy.onboardingOpen) d.onboarding Icon.building
                            ]
                        , charts ctx d
                        ]
                    )
                )

          else
            EmptyState.view
                [ EmptyState.icon Icon.home
                , EmptyState.title (t (Copy.signedInAs ctx.user.name))
                , EmptyState.actions [ Button.view [ Button.primary, Button.settings ctx.settings, Button.href (Link.internal (Route.href Route.Directory)) ] (t Copy.navDirectory) ]
                , EmptyState.settings ctx.settings
                ]
        ]


{-| Headcount by department, hires per month and leave days by kind. The numbers
come from the server, scoped to the company or the manager's team.
-}
charts : Context -> Dashboard -> Html Msg
charts ctx d =
    let
        lang =
            Ui.lang ctx

        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        values items =
            List.map (.value >> toFloat) items
    in
    Layout.grid [ Layout.minColumn 420, Layout.gap 4 ]
        [ Card.view [ Card.title (pick "Ansatte per avdeling" "Headcount by department") ]
            [ Chart.bar
                [ Chart.categories (List.map .label d.byDepartment)
                , Chart.horizontal
                , Chart.valueLabels
                , Chart.hideLegend
                , Chart.id "chart-headcount"
                , Chart.ariaLabel (pick "Ansatte per avdeling" "Headcount by department")
                , Chart.emptyText (pick "Ingen data" "No data")
                , Chart.settings ctx.settings
                ]
                [ Chart.series (pick "Ansatte" "Employees") (values d.byDepartment) ]
            ]
        , Card.view [ Card.title (pick "Ansettelser per måned" "Hires per month") ]
            [ Chart.bar
                [ Chart.categories (List.map .label d.hiresPerMonth)
                , Chart.hideLegend
                , Chart.id "chart-hires"
                , Chart.includeZero
                , Chart.ariaLabel (pick "Ansettelser per måned, siste 12 måneder" "Hires per month, last 12 months")
                , Chart.emptyText (pick "Ingen data" "No data")
                , Chart.settings ctx.settings
                ]
                [ Chart.series (pick "Ansettelser" "Hires") (values d.hiresPerMonth) ]
            ]
        , Card.view [ Card.title (pick "Fraværsdager etter type i år" "Leave days by kind this year") ]
            [ Chart.donut
                [ Chart.id "chart-leave"
                , Chart.centerCaption (pick "dager" "days")
                , Chart.ariaLabel (pick "Fraværsdager etter type" "Leave days by kind")
                , Chart.emptyText (pick "Ingen godkjent fravær i år" "No approved leave this year")
                , Chart.settings ctx.settings
                ]
                (List.map (\k -> Chart.segment (Labels.leaveKindLabel lang k.label) (toFloat k.value)) d.leaveByKind)
            ]
        ]
