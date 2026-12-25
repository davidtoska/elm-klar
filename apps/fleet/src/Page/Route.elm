module Page.Route exposing (Model, Msg, failure, init, loaded, overlays, reload, update, view)

{-| One route (plan screen 13): its numbers, the state machine, the rules it breaks, the load,
the stops with their times, the schematic and the trail. A move in the state machine never posts by
itself: it opens a `ConfirmDialog`, and the server's answer, or its refusal in the server's own
words, is shown in that dialog. The page owns its dialog and toasts; Main gives them to the shell
with `overlays`.
-}

import Api exposing (Failure)
import Api.CloseOut as CloseOut
import Api.Routes as Routes exposing (Detail, Stop)
import Context exposing (Context)
import Copy
import Copy.CloseOut as CloseOutWords
import Copy.Driver as DriverWords
import Copy.Proposal as ProposalWords
import Copy.Routes as Words
import Copy.Trail as Trail
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.StateMachine as Machine
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Klar.Toast as Toast
import Page.CloseOut as PageCloseOut
import RouteState
import Ui
import Ui.Detail as Detail
import Ui.MoveStops as MoveStops
import Ui.ReportProblem as ReportProblem
import Ui.RouteNotices as RouteNotices
import Ui.Schematic as Schematic


type alias Model =
    { id : Int
    , detail : Remote Detail
    , stops : Table.State Int
    , dialog : ConfirmDialog.State
    , pending : Maybe String
    , toasts : Toast.State Msg
    , seed : String
    , counter : Int
    , attempt : Ui.Attempt
    , move : MoveStops.Model
    , closeOut : Remote CloseOut.Sheet
    , report : ReportProblem.Model
    , reported : Bool
    }


type Msg
    = Got Int (Result Failure Detail)
    | Reload
    | StopsMsg Table.Msg
    | Ask String String
    | Run
    | Done String (Result Failure Detail)
    | CancelDialog
    | DialogMsg ConfirmDialog.Msg
    | ToastMsg Toast.Msg
    | MoveOpen
    | MoveMsg MoveStops.Msg
    | MoveCancel
    | CloseOutGot (Result Failure CloseOut.Sheet)
    | ReportMsg ReportProblem.Msg
    | NoOp


init : String -> Int -> ( Model, Cmd Msg )
init seed id =
    ( { id = id
      , detail = Remote.Loading
      , stops = Table.init "route-stops"
      , dialog = ConfirmDialog.init "route-dialog"
      , pending = Nothing
      , toasts = Toast.init "route-toasts"
      , seed = seed
      , counter = 0
      , attempt = Nothing
      , move = MoveStops.init seed "route-move"
      , closeOut = Remote.Loading
      , report = ReportProblem.init seed ("/api/routes/" ++ String.fromInt id ++ "/problem")
      , reported = False
      }
    , loadAll id
    )


load : Int -> Cmd Msg
load id =
    Api.get ("/api/routes/" ++ String.fromInt id) Routes.decoder (Got id)


{-| The route, and its vehicle check and close-out.
-}
loadAll : Int -> Cmd Msg
loadAll id =
    Cmd.batch [ load id, PageCloseOut.load id CloseOutGot ]


{-| The message of the page's Refresh button, for Main's own Reload.
-}
reload : Msg
reload =
    Reload


{-| What the page has loaded, for the run sheet that prints it.
-}
loaded : Model -> Remote Detail
loaded model =
    model.detail


{-| The failure of a reply, so that Main can end the session on a 401. A refused move is shown in
its dialog and does not end anything.
-}
failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        Done _ (Err f) ->
            Just f

        MoveMsg inner ->
            MoveStops.failure inner

        ReportMsg inner ->
            ReportProblem.failure inner

        _ ->
            Nothing



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none )

            else
                ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result), reported = False }
                , if model.reported then
                    Cmd.map ReportMsg (ReportProblem.focus "route-problem")

                  else
                    Cmd.none
                )

        Reload ->
            ( { model | detail = Remote.refresh model.detail, closeOut = Remote.refresh model.closeOut }, loadAll model.id )

        CloseOutGot result ->
            ( { model | closeOut = Remote.settle model.closeOut (Result.mapError Api.failureProblem result) }, Cmd.none )

        ReportMsg inner ->
            let
                ( report, cmd ) =
                    ReportProblem.update inner model.report
            in
            if ReportProblem.sent inner then
                ( { model | report = report, reported = True, detail = Remote.refresh model.detail }, Cmd.batch [ Cmd.map ReportMsg cmd, load model.id ] )

            else
                ( { model | report = report }, Cmd.map ReportMsg cmd )

        StopsMsg inner ->
            let
                ( stops, cmd ) =
                    Table.update inner model.stops
            in
            ( { model | stops = stops }, Cmd.map StopsMsg cmd )

        Ask opener to ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open opener model.dialog
            in
            ( { model | dialog = dialog, pending = Just to }, Cmd.map DialogMsg cmd )

        Run ->
            send model

        Done to result ->
            let
                answered =
                    { model | attempt = Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt }
            in
            case result of
                Ok detail ->
                    let
                        ( closed, closeCmd ) =
                            closeDialog answered

                        ( toasts, toastCmd ) =
                            Toast.push
                                [ Toast.tone Theme.Success
                                , Toast.message (Words.moved ctx.locale detail.route.code to)
                                , Toast.settings ctx.settings
                                ]
                                closed.toasts
                    in
                    ( { closed | detail = Remote.Loaded detail, toasts = toasts }
                      -- the pressed button is not one of the new state's: the focus goes to the diagram
                    , Cmd.batch [ closeCmd, Cmd.map ToastMsg toastCmd, Klar.focus "route-states" NoOp ]
                    )

                Err problem ->
                    -- The server's words stay in the dialog and the status stays as it was. A
                    -- stale version also fetches the route again, so the next try is on its news.
                    ( { answered | dialog = ConfirmDialog.setFailed (Api.failureProblem problem) answered.dialog }
                    , if problem.code == "conflict" then
                        load model.id

                      else
                        Cmd.none
                    )

        NoOp ->
            ( model, Cmd.none )

        CancelDialog ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none )

            else
                closeDialog model

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )

        MoveOpen ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        ( move, cmd ) =
                            MoveStops.open "route-move-open" detail model.move
                    in
                    ( { model | move = move }, Cmd.map MoveMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        MoveCancel ->
            let
                ( move, cmd ) =
                    MoveStops.close model.move
            in
            ( { model | move = move }, Cmd.map MoveMsg cmd )

        MoveMsg inner ->
            let
                ( move, cmd ) =
                    MoveStops.update inner model.move

                reloaded =
                    case inner of
                        MoveStops.Done (Ok _) ->
                            ( { model | move = move, detail = Remote.refresh model.detail }, Cmd.batch [ Cmd.map MoveMsg cmd, load model.id ] )

                        _ ->
                            ( { model | move = move }, Cmd.map MoveMsg cmd )
            in
            reloaded


swap : Result a b -> Result b a
swap result =
    case result of
        Ok a ->
            Err a

        Err b ->
            Ok b


closeDialog : Model -> ( Model, Cmd Msg )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, pending = Nothing }, Cmd.map DialogMsg cmd )


{-| The move the person confirmed, with the version they saw. A retry of the same move reuses its
Idempotency-Key.
-}
send : Model -> ( Model, Cmd Msg )
send model =
    case ( Remote.toMaybe model.detail, model.pending ) of
        ( Just detail, Just to ) ->
            let
                move =
                    Routes.statusBody to detail.route.version

                fresh =
                    model.seed ++ "-route-" ++ String.fromInt model.counter

                ( key, attempt ) =
                    Ui.attemptKey fresh model.attempt (E.encode 0 move)
            in
            ( { model | counter = model.counter + 1, attempt = attempt, dialog = ConfirmDialog.setBusy model.dialog }
            , Api.send "POST" ("/api/routes/" ++ String.fromInt detail.route.id ++ "/status") (Just key) (Just move) Routes.decoder (Done to)
            )

        _ ->
            ( model, Cmd.none )



-- VIEW


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        code =
            Remote.toMaybe model.detail |> Maybe.map (.route >> .code) |> Maybe.withDefault ""

        to =
            Maybe.withDefault "" model.pending

        dialog =
            [ ConfirmDialog.message (Words.moveMessage ctx.locale code to)
            , ConfirmDialog.consequences (Words.moveConsequences ctx.locale to)
            , ConfirmDialog.confirmLabel (Words.moveConfirm ctx.locale to)
            , ConfirmDialog.onConfirm Run
            , ConfirmDialog.onCancel CancelDialog
            , ConfirmDialog.settings ctx.settings
            ]
                ++ (if to == "cancelled" then
                        [ ConfirmDialog.tone Theme.Danger ]

                    else
                        []
                   )
    in
    [ ConfirmDialog.view DialogMsg dialog model.dialog (Words.moveTitle ctx.locale to)
    , Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    , MoveStops.overlay ctx { toMsg = MoveMsg, onCancel = MoveCancel } model.move
    ]


view : Context -> List String -> Model -> Html Msg
view ctx all model =
    case Remote.toMaybe model.detail of
        Just detail ->
            let
                permissions =
                    Context.allowed detail.route.depotId all ctx
            in
            Detail.frame
                { back = { href = "/routes", label = Words.word ctx.locale "back" }
                , title = detail.route.code
                , badges = badges ctx detail
                , actions = actions ctx permissions detail
                }
                ((if permissions /= all && List.member "route.plan" all then
                    [ Ui.otherDepot ctx detail.route.depotName ]

                  else
                    []
                 )
                    ++ body ctx permissions model detail
                )

        Nothing ->
            Detail.frame
                { back = { href = "/routes", label = Words.word ctx.locale "back" }, title = Words.routes ctx.locale, badges = [], actions = [] }
                (RemoteView.view [ RemoteView.id "route-detail", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.detail (\_ -> []))


badges : Context -> Detail -> List (Html msg)
badges ctx detail =
    let
        route =
            detail.route
    in
    List.concat
        [ [ Badge.status (Ui.routeTone route.status) (Words.statusName ctx.locale route.status) ]
        , if route.hardViolations > 0 then
            [ Badge.status Theme.Danger (Words.violationBadge ctx.locale route.hardViolations) ]

          else
            []
        ]


actions : Context -> List String -> Detail -> List (Html Msg)
actions ctx permissions detail =
    (if List.member "route.plan" permissions then
        [ Button.view
            [ Button.secondary
            , Button.id "route-sequence"
            , Button.icon Icon.edit
            , Button.href (Link.internal ("/routes/" ++ String.fromInt detail.route.id ++ "/sequence"))
            , Button.settings ctx.settings
            ]
            (Words.word ctx.locale "sequence")
        , Button.view
            [ Button.secondary
            , Button.id "route-move-open"
            , Button.onClick MoveOpen
            , Button.ariaDisabled (not (List.member detail.route.status [ "draft", "published", "loading", "out" ]))
            , Button.settings ctx.settings
            ]
            (ProposalWords.word ctx.locale "move")
        ]

     else
        []
    )
        ++ [ Button.view
                [ Button.secondary
                , Button.id "route-print"
                , Button.icon Icon.print
                , Button.href (Link.internal ("/print/run-sheet/" ++ String.fromInt detail.route.id))
                , Button.newTab
                , Button.settings ctx.settings
                ]
                (Words.word ctx.locale "print")
           , Button.view [ Button.ghost, Button.id "route-reload", Button.icon Icon.refresh, Button.onClick Reload, Button.settings ctx.settings ] (Copy.refresh ctx.locale)
           ]


body : Context -> List String -> Model -> Detail -> List (Html Msg)
body ctx permissions model detail =
    let
        word key =
            Words.word ctx.locale key

        can to =
            List.member (RouteState.permission to) permissions

        machine =
            RouteState.machine ctx.locale detail.route.status can
    in
    [ RouteNotices.view ctx detail
    , if detail.route.status == "out" && String.isEmpty detail.problem && List.member "route.execute" permissions then
        ReportProblem.view ctx model.report |> Html.map ReportMsg

      else
        Html.text ""
    , tiles ctx detail
    , Detail.card ctx
        (word "state")
        [ Machine.view
            [ Machine.settings ctx.settings
            , Machine.id "route-states"
            , Machine.onTransition (\to -> Ask (Machine.eventId "route-states" to machine) to)
            ]
            machine
        ]
    , violations ctx detail
    , Detail.card ctx (word "factsTitle") [ facts ctx detail ]
    , Detail.card ctx (CloseOutWords.word ctx.locale "startAndEnd") (closeOut ctx permissions model detail)
    , Detail.card ctx (word "load") [ load_ ctx detail ]
    , Detail.card ctx (word "stopsTitle") [ Layout.stack [ Layout.gap 3 ] [ RouteNotices.short ctx detail.stops, stopsTable ctx model detail ] ]
    , Detail.card ctx (word "schematic") [ schematic ctx detail ]
    , Detail.card ctx (word "history") [ trail ctx detail ]
    ]


{-| The vehicle check and the close-out, with the way to close out a route whose driver could not.
-}
closeOut : Context -> List String -> Model -> Detail -> List (Html Msg)
closeOut ctx permissions model detail =
    [ Layout.stack [ Layout.gap 3 ]
        (RemoteView.view [ RemoteView.id "route-closeout", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
            model.closeOut
            (\sheet ->
                PageCloseOut.summary ctx sheet
                    ++ (if (detail.route.status == "published" || detail.route.status == "loading") && detail.route.vehicleId /= Nothing && List.member "route.execute" permissions then
                            [ Layout.row []
                                [ Button.view
                                    [ Button.secondary, Button.id "route-check", Button.href (Link.internal ("/routes/" ++ String.fromInt model.id ++ "/check")), Button.settings ctx.settings ]
                                    (CloseOutWords.word ctx.locale "checkOpen")
                                ]
                            ]

                        else if detail.route.status == "out" && sheet.openStops == 0 && List.member "route.execute" permissions then
                            [ Layout.row []
                                [ Button.view
                                    [ Button.primary, Button.id "route-close-out", Button.href (Link.internal ("/routes/" ++ String.fromInt model.id ++ "/close-out")), Button.settings ctx.settings ]
                                    (CloseOutWords.word ctx.locale
                                        (if sheet.closed == Nothing then
                                            "closeOutOpen"

                                         else
                                            "complete"
                                        )
                                    )
                                ]
                            ]

                        else
                            []
                       )
            )
        )
    ]


tiles : Context -> Detail -> Html msg
tiles ctx detail =
    let
        plan =
            detail.plan

        word key =
            Words.word ctx.locale key

        tile label value =
            Stat.view [ Stat.label label, Stat.value value, Stat.settings ctx.settings ]
    in
    Stat.row
        [ Stat.view
            [ Stat.label (word "kilometres")
            , Stat.decimal 1 (toFloat plan.kmX10 / 10)
            , Stat.unit "km"
            , Stat.settings ctx.settings
            ]
        , tile (word "tileDriving") (Words.durationText ctx.locale plan.driveMin)
        , tile (word "tileService") (Words.durationText ctx.locale plan.serviceMin)
        , tile (word "tileWaiting") (Words.durationText ctx.locale plan.waitMin)
        , tile (word "tileBreak") (Words.durationText ctx.locale plan.breakMin)
        , tile (word "tileStops") (String.fromInt detail.route.stopsDone ++ " / " ++ String.fromInt detail.route.stopsTotal)
        ]


{-| The rules the plan breaks, one alert each, with the rule named. Hard rules are errors, the
others warnings.
-}
violations : Context -> Detail -> Html msg
violations ctx detail =
    if List.isEmpty detail.plan.violations then
        Layout.stack [] []

    else
        Layout.stack [ Layout.gap 2 ]
            (List.map
                (\v ->
                    Alert.view
                        [ Alert.tone
                            (if v.hard then
                                Theme.Danger

                             else
                                Theme.Warning
                            )
                        , Alert.polite
                        , Alert.title (Words.violationTitle ctx.locale v.hard ++ " · " ++ Words.violationName ctx.locale v.code)
                        , Alert.settings ctx.settings
                        ]
                        (Words.violationText ctx.locale v)
                )
                detail.plan.violations
            )


facts : Context -> Detail -> Html msg
facts ctx detail =
    let
        word key =
            Words.word ctx.locale key

        route =
            detail.route
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
        [ DescriptionList.text (word "depot") route.depotName
        , DescriptionList.text (word "day") (Ui.dateText ctx.settings route.plannedOn)
        , DescriptionList.text (word "driver") (Maybe.withDefault (Words.unassigned ctx.locale) route.driverName)
        , DescriptionList.text (word "vehicle") (Maybe.withDefault (Words.unassigned ctx.locale) route.plate)
        , DescriptionList.text (word "shift") (shiftText ctx route.shiftStatus)
        , DescriptionList.text (word "departs") (Settings.dateTime ctx.settings detail.plan.departsAt)
        , DescriptionList.text (word "returns") (Settings.dateTime ctx.settings detail.plan.returnsAt)
        , DescriptionList.maybe (word "note")
            (if String.isEmpty (String.trim route.note) then
                Nothing

             else
                Just route.note
            )
        ]


shiftText : Context -> Maybe String -> String
shiftText ctx status =
    case status of
        Just "confirmed" ->
            Words.word ctx.locale "shiftConfirmed"

        Just "planned" ->
            Words.word ctx.locale "shiftPlanned"

        Just "worked" ->
            Words.word ctx.locale "shiftWorked"

        Just "cancelled" ->
            Words.word ctx.locale "shiftCancelled"

        _ ->
            Words.word ctx.locale "shiftNone"


{-| The peak load of the route against what the vehicle carries.
-}
load_ : Context -> Detail -> Html msg
load_ ctx detail =
    let
        route =
            detail.route

        bar label used capacity unit =
            Progress.view
                [ Progress.outOf used (Maybe.withDefault 0 capacity)
                , Progress.label label
                , Progress.valueText
                    (case capacity of
                        Just cap ->
                            Words.loadText ctx.locale used cap unit

                        Nothing ->
                            String.fromInt used ++ " " ++ unit
                    )
                , Progress.tone (loadTone used capacity)
                , Progress.settings ctx.settings
                ]
    in
    Layout.stack [ Layout.gap 3 ]
        [ bar (Words.word ctx.locale "loadWeight") (Ui.kilos route.peakG) (Maybe.map Ui.kilos route.capacityG) "kg"
        , bar (Words.word ctx.locale "loadVolume") route.peakL route.capacityL "l"
        ]


loadTone : Int -> Maybe Int -> Theme.Tone
loadTone used capacity =
    case capacity of
        Just cap ->
            if used > cap then
                Theme.Danger

            else if used * 10 > cap * 9 then
                Theme.Warning

            else
                Theme.Success

        Nothing ->
            Theme.Neutral


stopsTable : Context -> Model -> Detail -> Html Msg
stopsTable ctx model detail =
    let
        word key =
            Words.word ctx.locale key

        clock =
            Maybe.map (Settings.time ctx.settings) >> Maybe.withDefault ""
    in
    Table.view StopsMsg
        [ Table.remote (Remote.Loaded detail.stops)
        , Table.rowId Ids.int .id
        , Table.rowLabel .orderNumber
        , Table.columns
            [ Table.int (Table.columnId "seq") (word "colSeq") .seq [ Table.width 78 ]
            , Table.link (Table.columnId "order")
                (word "colOrder")
                { text = .orderNumber, target = \s -> Link.internal ("/orders/" ++ String.fromInt s.orderId) }
                [ Table.width 105, Table.footer (\rows -> Words.stopCount ctx.locale (List.length rows)) ]
            , Table.text (Table.columnId "customer") (word "colCustomer") .customer [ Table.minWidth 140 ]
            , Table.status (Table.columnId "status") (Copy.statusLabel ctx.locale) (\s -> ( Ui.stopTone s.status, stopResult ctx s )) [ Table.width 135 ]
            , Table.text (Table.columnId "window") (word "colWindow") (\s -> Ui.windowMinutes s.windowFromMin s.windowToMin) [ Table.width 115 ]

            -- the day is the route's own: the clock alone leaves room for the status and the delay
            , Table.text (Table.columnId "planned") (word "colPlanned") (.plannedArrivalAt >> Settings.time ctx.settings) [ Table.width 110 ]
            , Table.text (Table.columnId "eta") (word "colEta") (.etaAt >> Settings.time ctx.settings) [ Table.width 105 ]
            , Table.int (Table.columnId "late") (word "colLate") .lateMin [ Table.width 95, Table.alignRight ]
            , Table.text (Table.columnId "actual") (word "colActual") (.arrivedAt >> clock) [ Table.width 90 ]
            , Table.badge (Table.columnId "ontime") (word "colOnTime") (onTime ctx) []
            , Table.int (Table.columnId "weight") (word "colWeight") (.weightG >> Ui.kilos) [ Table.alignRight, Table.footerSum ]
            , Table.int (Table.columnId "parcels") (word "colParcels") .parcels [ Table.alignRight, Table.footerSum ]
            , Table.text (Table.columnId "counted") (word "colCounted") (DriverWords.countedParcels ctx.locale) [ Table.minWidth 190 ]
            , Table.text (Table.columnId "city") (word "colCity") .city []
            ]
        , Table.ariaLabel (word "stopsTitle")
        , Table.emptyState [ EmptyState.title (word "noStops") ]
        , Table.settings ctx.settings
        ]
        model.stops


{-| A pickup is collected, not delivered.
-}
stopResult : Context -> Stop -> String
stopResult ctx stop =
    if stop.service == "pickup" && List.member stop.status [ "delivered", "partial", "failed" ] then
        DriverWords.outcome ctx.locale stop.service stop.status

    else
        Words.stopStatus ctx.locale stop.status


onTime : Context -> Stop -> ( Theme.Tone, String )
onTime ctx stop =
    case stop.onTime of
        Just True ->
            ( Theme.Success, Words.word ctx.locale "onTime" )

        Just False ->
            ( Theme.Danger, Words.word ctx.locale "late" )

        Nothing ->
            if List.member stop.status [ "failed", "skipped" ] then
                -- nothing was delivered, so there is nothing to be on time with
                ( Theme.Neutral, "–" )

            else if stop.lateMin > 0 then
                ( Theme.Warning, Words.word ctx.locale "late" )

            else
                ( Theme.Neutral, Words.word ctx.locale "notYet" )


schematic : Context -> Detail -> Html msg
schematic ctx detail =
    Schematic.view ctx { id = "route-schematic", extentKm = detail.plan.extentKm, points = detail.plan.points }


trail : Context -> Detail -> Html msg
trail ctx detail =
    if not (Context.can "audit.read" ctx) then
        Text.muted (Copy.historyHidden ctx.locale)

    else if List.isEmpty detail.trail then
        EmptyState.view [ EmptyState.title (Words.word ctx.locale "noHistory"), EmptyState.settings ctx.settings ]

    else
        Timeline.view [ Timeline.settings ctx.settings, Timeline.ariaLabel (Words.word ctx.locale "history"), Timeline.headingLevel 3, Timeline.ungrouped ]
            (List.indexedMap
                (\i t -> Timeline.event (String.fromInt i) t.at (Trail.sentence ctx.locale t.summary) |> Timeline.withAuthor t.userName)
                detail.trail
            )
