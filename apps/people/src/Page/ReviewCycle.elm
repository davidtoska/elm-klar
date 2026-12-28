module Page.ReviewCycle exposing (Model, Msg, init, overlays, update, view)

{-| One review cycle (screen 19): the phase stepper with the dates, completion by
department, the participants with their form states, and "Advance" with the count of
forms that are not submitted. Leaving the manager phase with forms open asks again and
sends `force`.
-}

import Api
import Api.Review as Review exposing (CycleDetail, Participant)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.ServerList as ServerList
import Klar.Stat as Stat
import Klar.Stepper as Stepper
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui
import Ui.Review as Texts


{-| `asked` is the phase the question was about, and whether it was to be left with unfinished forms, as they
were when the dialog was opened. The server moves on from that phase only, so a page that is behind never
skips one, and "try again" is the same write.
-}
type alias Model =
    { id : Int
    , detail : Remote CycleDetail
    , list : ServerList.State Int Participant
    , dialog : ConfirmDialog.State
    , notice : Maybe ( Theme.Tone, String )
    , keys : KlarApi.Keys
    , asked : { from : String, force : Bool }
    }


type Msg
    = Got (Result Remote.Problem CycleDetail)
    | ListMsg (ServerList.Msg Participant)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Participant))
    | OpenAdvance
    | DialogMsg ConfirmDialog.Msg
    | ConfirmAdvance
    | CloseAdvance
    | Advanced (KlarApi.Reply Review.Cycle)
    | Retry
    | NoOp


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    let
        step =
            ServerList.init ("review-participants-" ++ String.fromInt id) []

        model =
            { id = id
            , detail = Remote.Loading
            , list = step.state
            , dialog = ConfirmDialog.init "review-advance-dialog"
            , notice = Nothing
            , keys = Context.keys ctx "cycle"
            , asked = { from = "", force = False }
            }
    in
    ( model
    , Cmd.batch
        [ load ctx id
        , Cmd.map ListMsg step.cmd
        , Cmd.batch (List.map (fetch ctx id) step.requests)
        ]
    )


load : Context -> Int -> Cmd Msg
load ctx id =
    Api.get (Ui.lang ctx) ("/api/review-cycles/" ++ String.fromInt id) Review.cycleDetailDecoder Got


fetch : Context -> Int -> ServerList.Request -> Cmd Msg
fetch ctx id request =
    Api.get (Ui.lang ctx) (Api.listUrl ("review-cycles/" ++ String.fromInt id ++ "/participants") [] request) Review.participantsAnswer (Answered request)


follow : Context -> Model -> ServerList.Step Int Participant -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx model.id) step.requests)
    , []
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got result ->
            ( { model | detail = Remote.settle model.detail result }, Cmd.none, ended result )

        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Answered request result ->
            if Ui.expired result then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request result) model.list)

        OpenAdvance ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "advance-cycle" model.dialog

                asked =
                    Remote.toMaybe model.detail
                        |> Maybe.map (\detail -> { from = detail.cycle.status, force = needsForce detail })
                        |> Maybe.withDefault model.asked
            in
            ( { model | dialog = dialog, notice = Nothing, asked = asked }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        CloseAdvance ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.dialog
                in
                -- after a failure the cycle may have moved on all the same
                ( { model | dialog = dialog }, Cmd.batch [ Cmd.map DialogMsg cmd, load ctx model.id ], [] )

        ConfirmAdvance ->
            case Remote.toMaybe model.detail of
                Just _ ->
                    let
                        payload =
                            E.object [ ( "force", E.bool model.asked.force ), ( "from", E.string model.asked.from ) ]

                        ( keys, cmd ) =
                            Api.write (Ui.lang ctx)
                                { method = "POST", url = "/api/review-cycles/" ++ String.fromInt model.id ++ "/advance", body = Just payload }
                                Review.cycleDecoder
                                Advanced
                                model.keys
                    in
                    ( { model | keys = keys, dialog = ConfirmDialog.setBusy model.dialog }, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Advanced reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok _ ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog

                        step =
                            ServerList.refresh model.list

                        focus =
                            if (Remote.toMaybe model.detail |> Maybe.andThen (.cycle >> .status >> Review.nextPhase)) == Just "closed" then
                                -- nothing comes after the last phase, so its button goes away
                                Klar.focus "open-calibration" NoOp

                            else
                                Cmd.none
                    in
                    ( { model | keys = keys, dialog = dialog, detail = Remote.refresh model.detail, list = step.state }
                    , Cmd.batch [ Cmd.map DialogMsg cmd, focus, load ctx model.id, Cmd.map ListMsg step.cmd, Cmd.batch (List.map (fetch ctx model.id) step.requests) ]
                    , [ RefreshPages [ "review" ] ]
                    )

                Err failure ->
                    ( { model | keys = keys, dialog = ConfirmDialog.setFailed failure model.dialog }, Cmd.none, ended result )

        Retry ->
            ( { model | detail = Remote.refresh model.detail }, load ctx model.id, [] )

        NoOp ->
            ( model, Cmd.none, [] )


ended : Result Remote.Problem a -> List Out
ended result =
    if Ui.expired result then
        [ SessionEnded ]

    else
        []


needsForce : CycleDetail -> Bool
needsForce d =
    d.cycle.status == "manager" && d.cycle.unfinished > 0


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        t =
            Ui.pick ctx

        detail =
            Remote.toMaybe model.detail

        next =
            detail |> Maybe.andThen (\d -> Review.nextPhase d.cycle.status)

        text =
            case detail of
                Just d ->
                    if needsForce d then
                        Ui.count ctx d.cycle.unfinished ( "skjema er ikke levert.", "skjemaer er ikke levert." ) ( "form is not submitted.", "forms are not submitted." ) ++ t " Gå videre likevel?" " Move on anyway?"

                    else if d.cycle.status == "draft" then
                        t "Skjemaene opprettes for " "Forms are created for " ++ Ui.count ctx d.cycle.audienceCount ( "person", "personer" ) ( "person", "people" ) ++ t " i målgruppen." " in the audience."

                    else
                        t "Du kan ikke gå tilbake til en tidligere fase." "There is no way back."

                Nothing ->
                    ""
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message text
        , ConfirmDialog.confirmLabel (t "Gå videre" "Advance")
        , ConfirmDialog.onConfirm ConfirmAdvance
        , ConfirmDialog.onCancel CloseAdvance
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (Ui.pick ctx "Gå videre til " "Advance to " ++ (next |> Maybe.map (Texts.phaseLabel ctx) |> Maybe.withDefault ""))
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        title =
            Remote.toMaybe model.detail |> Maybe.map (.cycle >> .name) |> Maybe.withDefault (t "Vurderingssyklus" "Review cycle")
    in
    Layout.stack [ Layout.gap 6 ]
        ([ PageHeader.view
            ([ PageHeader.title title
             , PageHeader.backLink { href = Route.href Route.Reviews, label = t "Vurderinger" "Reviews" }
             ]
                ++ headerActions ctx model
            )
         , case model.notice of
            Just ( tone, text ) ->
                Alert.view [ Alert.tone tone, Alert.id "cycle-notice", Alert.settings ctx.settings ] text

            Nothing ->
                Html.text ""
         ]
            ++ Ui.block ctx Retry "review-cycle" model.detail (body ctx model)
        )


headerActions : Context -> Model -> List (PageHeader.Attribute Msg)
headerActions ctx model =
    case Remote.toMaybe model.detail of
        Just d ->
            let
                t =
                    Ui.pick ctx
            in
            [ PageHeader.actions
                ((if List.member d.cycle.status [ "calibration", "shared", "closed" ] then
                    [ Button.view [ Button.secondary, Button.id "open-calibration", Button.href (Link.internal (Route.href (Route.Calibration d.cycle.id))), Button.settings ctx.settings ] (t "Kalibrering" "Calibration") ]

                  else
                    []
                 )
                    ++ (if d.cycle.status == "draft" then
                            [ Button.view [ Button.secondary, Button.id "edit-cycle", Button.href (Link.internal (Route.href (Route.ReviewCycleEdit d.cycle.id))), Button.settings ctx.settings ] (t "Endre" "Edit") ]

                        else
                            []
                       )
                    ++ (case Review.nextPhase d.cycle.status of
                            Just next ->
                                [ Button.view [ Button.primary, Button.id "advance-cycle", Button.onClick OpenAdvance, Button.settings ctx.settings ]
                                    (t "Gå videre til " "Advance to " ++ Texts.phaseLabel ctx next)
                                ]

                            Nothing ->
                                []
                       )
                )
            ]

        Nothing ->
            []


body : Context -> Model -> CycleDetail -> List (Html Msg)
body ctx model d =
    let
        t =
            Ui.pick ctx

        c =
            d.cycle

        current =
            Review.phases |> List.indexedMap Tuple.pair |> List.filter (\( _, p ) -> p == c.status) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0

        due phase =
            case phase of
                "self" ->
                    t "Frist " "Due " ++ Ui.day ctx c.selfDue

                "manager" ->
                    t "Frist " "Due " ++ Ui.day ctx c.managerDue

                "calibration" ->
                    t "Frist " "Due " ++ Ui.day ctx c.calibrationDue

                _ ->
                    ""

        step phase =
            Stepper.step (Texts.phaseLabel ctx phase) |> Stepper.withDescription (due phase)
    in
    [ Text.muted (Ui.day ctx c.periodFrom ++ " - " ++ Ui.day ctx c.periodTo ++ " · " ++ Texts.phaseLabel ctx c.status)
    , Stepper.view [ Stepper.current current, Stepper.ariaLabel (t "Faser" "Phases"), Stepper.settings ctx.settings ] (List.map step Review.phases)
    , Layout.grid [ Layout.columns 3, Layout.minColumn 200, Layout.gap 4 ]
        [ stat ctx (t "Målgruppe" "Audience") c.audienceCount
        , stat ctx (t "Skjemaer levert" "Forms submitted") c.formsSubmitted
        , stat ctx (t "Ikke levert" "Not submitted") c.unfinished
        ]
    , Card.view [ Card.title (t "Fremdrift per avdeling" "Progress by department"), Card.id "cycle-progress" ]
        [ if List.isEmpty d.byDepartment then
            EmptyState.view [ EmptyState.title (t "Ingen skjemaer ennå" "No forms yet"), EmptyState.settings ctx.settings ]

          else
            Chart.bar
                [ Chart.categories (List.map .department d.byDepartment)
                , Chart.stacked
                , Chart.horizontal
                , Chart.showTable
                , Chart.ariaLabel (t "Fremdrift per avdeling" "Progress by department")
                , Chart.settings ctx.settings
                ]
                [ Chart.series (t "Levert" "Submitted") (List.map (.submitted >> toFloat) d.byDepartment)
                , Chart.series (t "Åpne" "Open") (List.map (\p -> toFloat (p.total - p.submitted)) d.byDepartment)
                ]
        ]
    , Card.view [ Card.title (t "Deltakere" "Participants"), Card.id "cycle-participants" ]
        [ participants ctx model ]
    ]


stat : Context -> String -> Int -> Html Msg
stat ctx label value =
    Stat.view [ Stat.label label, Stat.int value, Stat.settings ctx.settings ]


participants : Context -> Model -> Html Msg
participants ctx model =
    let
        t =
            Ui.pick ctx

        form kind id =
            if id == 0 then
                Html.text "-"

            else
                Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.ReviewForm id))) (Texts.formStatus ctx kind)
    in
    ServerList.viewTable ListMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel .name
        , Table.columns
            [ Table.text (Table.columnId "name") (t "Person" "Person") .name [ Table.minWidth 180 ]
            , Table.text (Table.columnId "department") (t "Avdeling" "Department") .department [ Table.minWidth 140 ]
            , Table.text (Table.columnId "selfStatus") (t "Egenvurdering" "Self review") (\p -> Texts.formStatus ctx p.selfStatus) [ Table.cell (\p -> form p.selfStatus p.selfFormId) ]
            , Table.text (Table.columnId "managerStatus") (t "Ledervurdering" "Manager review") (\p -> Texts.formStatus ctx p.managerStatus) [ Table.cell (\p -> form p.managerStatus p.managerFormId) ]
            ]
        , Table.searchable
        , Table.searchPlaceholder (t "Søk etter person" "Search by person")
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.settings ctx.settings
        , Table.ariaLabel (t "Deltakere" "Participants")
        , Table.emptyState [ EmptyState.title (t "Ingen deltakere" "No participants") ]
        ]
        model.list
