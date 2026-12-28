module Page.Slo exposing (Model, Msg, init, update, view)

{-| Screen 28, one SLO: the numbers of its budget as tiles, the budget used on a meter, the burn-down and
the burn-rate lines of the last 48 hours (`Chart.lineRemote`), and the incidents inside the window. Edit
opens the shared modal; Delete asks first.
-}

import Api
import Api.Slos as Slos exposing (BurnPoint, Detail, Incident)
import Context exposing (Context, Out(..))
import Copy.Slos as Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Page.SloForm as SloForm
import Route
import Teams
import Ui


type alias Model =
    { id : Int
    , detail : Remote Detail
    , form : SloForm.Model
    , confirm : ConfirmDialog.State
    , keys : KlarApi.Keys
    }


type Msg
    = GotDetail Int (Result Remote.Problem Detail)
    | Retry
    | Edit
    | FormMsg SloForm.Msg
    | AskDelete
    | ConfirmMsg ConfirmDialog.Msg
    | DeleteConfirmed
    | Deleted (KlarApi.Reply ())


init : Context -> Int -> ( Model, Cmd Msg, List Out )
init ctx id =
    ( { id = id
      , detail = Remote.Loading
      , form = SloForm.init (ctx.keySeed ++ "-form")
      , confirm = ConfirmDialog.init "slo-delete"
      , keys = KlarApi.keys ctx.keySeed
      }
    , Slos.loadDetail (Settings.locale ctx.settings) id (GotDetail id)
    , []
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        GotDetail id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case Api.settle model.detail result of
                    ( detail, ended ) ->
                        ( { model | detail = detail }
                        , Cmd.none
                        , if ended then
                            [ SessionEnded ]

                          else
                            []
                        )

        Retry ->
            ( { model | detail = Remote.refresh model.detail }, Slos.loadDetail l model.id (GotDetail model.id), [] )

        Edit ->
            case Remote.toMaybe model.detail of
                Just d ->
                    let
                        ( form, cmd ) =
                            SloForm.open ctx (Just d.slo) model.form
                    in
                    ( { model | form = form }, Cmd.map FormMsg cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        FormMsg inner ->
            let
                ( form, cmd, event ) =
                    SloForm.update ctx inner model.form

                kept =
                    { model | form = form }
            in
            case event of
                SloForm.Done text ->
                    ( { kept | detail = Remote.refresh model.detail }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Slos.loadDetail l model.id (GotDetail model.id) ]
                    , [ Notify Theme.Success text ]
                    )

                SloForm.Conflicted ->
                    ( { kept | detail = Remote.refresh model.detail }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Slos.loadDetail l model.id (GotDetail model.id) ]
                    , []
                    )

                SloForm.SessionOver ->
                    ( kept, Cmd.map FormMsg cmd, [ SessionEnded ] )

                SloForm.NoEvent ->
                    ( kept, Cmd.map FormMsg cmd, [] )

        AskDelete ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open "slo-delete-open" model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        DeleteConfirmed ->
            let
                ( keys, cmd ) =
                    Slos.delete l model.id Deleted model.keys
            in
            ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, cmd, [] )

        Deleted reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> deleted l result { model | keys = keys })


deleted : Locale -> Result Remote.Problem () -> Model -> ( Model, Cmd Msg, List Out )
deleted l result model =
    case result of
        Ok () ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm

                name =
                    Remote.toMaybe model.detail |> Maybe.map (.slo >> .name) |> Maybe.withDefault ""
            in
            ( { model | confirm = confirm }
            , Cmd.map ConfirmMsg cmd
            , [ Notify Theme.Success (Copy.deleted l name), Go Route.Slos ]
            )

        Err failure ->
            if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model | confirm = ConfirmDialog.setFailed failure model.confirm }, Cmd.none, [] )


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "outOfBudget" ->
            Theme.Danger

        "burning" ->
            Theme.Warning

        "noData" ->
            Theme.Neutral

        _ ->
            Theme.Success


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        title =
            Remote.toMaybe model.detail |> Maybe.map (.slo >> .name) |> Maybe.withDefault (Copy.slosTitle l)
    in
    { header =
        PageHeader.view
            ([ PageHeader.title title
             , PageHeader.backLink { href = Route.href Route.Slos, label = Copy.backToSlos l }
             ]
                ++ (case Remote.toMaybe model.detail of
                        Just d ->
                            [ PageHeader.badges
                                [ Badge.view [ Badge.tone (statusTone d.slo.status), Badge.dot, Badge.settings ctx.settings ] (Copy.statusName l d.slo.status)
                                , Badge.view [ Badge.tone Theme.Neutral, Badge.outline, Badge.settings ctx.settings ] (Copy.sliName l d.slo.sli)
                                ]
                            , PageHeader.actions (headerActions ctx d)
                            ]

                        Nothing ->
                            []
                   )
            )
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "slo", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.detail
                (sections ctx)
            )
    , overlays =
        [ Overlay.map FormMsg (SloForm.view ctx model.form)
        , ConfirmDialog.view ConfirmMsg
            [ ConfirmDialog.message (Copy.deleteBody l)
            , ConfirmDialog.confirmLabel (Copy.deleteLabel l)
            , ConfirmDialog.cancelLabel (Copy.cancel l)
            , ConfirmDialog.tone Theme.Danger
            , ConfirmDialog.onConfirm DeleteConfirmed
            , ConfirmDialog.settings ctx.settings
            ]
            model.confirm
            (Copy.deleteLabel l)
        ]
    }


headerActions : Context -> Detail -> List (Html Msg)
headerActions ctx d =
    let
        l =
            Settings.locale ctx.settings
    in
    (if ctx.can "alert.edit" then
        [ Button.view
            [ Button.id "slo-alert"
            , Button.href (Link.internal (Route.href Route.AlertRuleNew ++ "?service=" ++ d.slo.serviceKey ++ "&burn=1h"))
            , Button.settings ctx.settings
            ]
            (Copy.createAlert l)
        ]

     else
        []
    )
        ++ (if ctx.can "slo.edit" then
                Teams.ownedActions ctx
                    d.slo.team
                    (\owned ->
                        [ Button.view [ Button.id "slo-delete-open", Button.danger, Button.disabled (not owned), Button.onClick AskDelete, Button.settings ctx.settings ] (Copy.deleteLabel l)
                        , Button.view [ Button.primary, Button.id "slo-edit", Button.disabled (not owned), Button.onClick Edit, Button.settings ctx.settings ] (Copy.editSlo l)
                        ]
                    )

            else
                []
           )


burnText : Maybe Float -> Context -> String
burnText burn ctx =
    case burn of
        Just b ->
            Format.decimal (Settings.locale ctx.settings) 2 b ++ "x"

        Nothing ->
            "-"


sections : Context -> Detail -> List (Html Msg)
sections ctx d =
    let
        l =
            Settings.locale ctx.settings

        slo =
            d.slo

        data =
            Remote.Loaded d
    in
    [ Stat.row
        [ Stat.view
            [ Stat.label (Copy.attainment l)
            , Stat.value (slo.sliValue |> Maybe.map (\v -> Format.decimal l 3 (v * 100) ++ " %") |> Maybe.withDefault "-")
            , Stat.caption (Copy.targetColumn l ++ " " ++ Copy.targetText l slo.targetPpm ++ ", " ++ Copy.windowDays l slo.windowDays)
            , Stat.id "slo-attainment"
            , Stat.settings ctx.settings
            ]
        , Stat.view
            [ Stat.label (Copy.budgetLeft l)
            , Stat.value (Copy.budgetValue l slo.unit slo.remaining)
            , Stat.caption (Copy.pick l "of " "av " ++ Copy.budgetValue l slo.unit slo.budget)
            , Stat.id "slo-budget"
            , Stat.settings ctx.settings
            ]
        , Stat.view
            [ Stat.label (Copy.burnRate l "1 h")
            , Stat.value (burnText slo.burn1h ctx)
            , Stat.id "slo-burn-1h"
            , Stat.settings ctx.settings
            ]
        , Stat.view
            [ Stat.label (Copy.burnRate l "6 h")
            , Stat.value (burnText slo.burn6h ctx)
            , Stat.id "slo-burn-6h"
            , Stat.settings ctx.settings
            ]
        ]
    , Card.view [ Card.title (Copy.budgetMeter l), Card.headingLevel 2 ]
        [ Chart.meter
            [ Chart.id "slo-meter"
            , Chart.title (Copy.budgetMeter l)
            , Chart.range 0 100
            , Chart.unit "%"
            , Chart.emptyText (Copy.noData l)
            , Chart.thresholds
                [ { upTo = 70, label = Copy.pick l "Plenty left" "God margin", tone = Theme.Success }
                , { upTo = 99.99, label = Copy.pick l "Running low" "Lite igjen", tone = Theme.Warning }
                , { upTo = 100, label = Copy.outOfBudget l, tone = Theme.Danger }
                ]
            , Chart.settings ctx.settings
            ]
            (if slo.status == "noData" then
                0 / 0

             else
                min 100 (slo.consumedShare * 100)
            )
        ]
    , Card.view [ Card.title (Copy.burnDownHeading l), Card.headingLevel 2 ]
        [ Chart.lineRemote
            [ Chart.id "slo-burn-down"
            , Chart.title (Copy.burnDownHeading l)
            , Chart.ariaLabel (Copy.burnDownAria l)
            , Chart.height 240
            , Chart.unit "%"
            , Chart.referenceLine 0 (Copy.overspent l)
            , Chart.onRetry Retry
            , Chart.settings ctx.settings
            ]
            (Remote.map
                (\x ->
                    Chart.byTime (List.map .at x.burnDown)
                        [ Chart.seriesMaybe (Copy.burnDownSeries l) (List.map (.remaining >> Maybe.map (\r -> r * 100)) x.burnDown) ]
                )
                data
            )
        ]
    , Card.view [ Card.title (Copy.burnHeading l), Card.headingLevel 2 ]
        [ Chart.lineRemote
            [ Chart.id "slo-burn"
            , Chart.title (Copy.burnHeading l)
            , Chart.ariaLabel (Copy.burnAria l)
            , Chart.height 240
            , Chart.referenceLine 1 (Copy.thresholdSeries l)
            , Chart.onRetry Retry
            , Chart.settings ctx.settings
            ]
            (Remote.map (burnData l) data)
        ]
    , Card.view [ Card.title (Copy.incidentsHeading l), Card.headingLevel 2 ]
        [ incidents ctx d.incidents ]
    ]


burnData : Locale -> Detail -> Chart.Data
burnData l d =
    let
        points : List BurnPoint
        points =
            d.burn
    in
    Chart.byTime (List.map .at points)
        [ Chart.seriesMaybe (Copy.burnSeries l "1 h") (List.map .burn1h points)
        , Chart.seriesMaybe (Copy.burnSeries l "6 h") (List.map .burn6h points)
        ]


incidents : Context -> List Incident -> Html Msg
incidents ctx list =
    let
        l =
            Settings.locale ctx.settings
    in
    if List.isEmpty list then
        Text.muted (Copy.incidentsEmpty l)

    else
        Layout.stack [ Layout.gap 2 ]
            (List.map
                (\i ->
                    Layout.row [ Layout.gap 2 ]
                        [ Link.view [ Link.settings ctx.settings ]
                            (Link.internal (Route.href (Route.Incident i.number)))
                            ("INC-" ++ String.fromInt i.number ++ " " ++ i.title)
                        , Text.muted (Ui.timeText ctx.settings i.openedAt)
                        ]
                )
                list
            )
