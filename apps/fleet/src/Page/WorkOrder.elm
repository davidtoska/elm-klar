module Page.WorkOrder exposing (Model, Msg, dirty, failure, open, overlays, update, view)

{-| One work order (plan screen 24): the facts, the lines with their totals, and the status
actions the server allows from the current status. "Schedule" opens a drawer with the two days in the
workshop (DatePickers, filled from the order; the server's refusal lands on the field); finishing asks for the odometer, which
the server refuses below the vehicle's. A scheduled order that hits a published route says which
exceptions it opened. Cancelling asks first, since a cancelled work order cannot be opened again.
-}

import Api exposing (Failure)
import Api.WorkOrders as WorkOrders exposing (Detail)
import Context exposing (Context)
import Copy.WorkOrders as Words
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Theme as Theme
import Ui
import Ui.Detail as Detail
import Ui.Discard as Discard
import Ui.Refused as Refused


type alias Model =
    { id : Int
    , detail : Remote Detail
    , lines : Table.State Int
    , odometer : NumberInput.State
    , drawer : Drawer.State
    , discard : ConfirmDialog.State
    , dialog : ConfirmDialog.State
    , from : DatePicker.State
    , to : DatePicker.State
    , saving : Bool
    , asking : Bool
    , problem : Maybe Failure
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    , flash : Maybe String
    }


type Msg
    = GotDetail (Result Failure Detail)
    | RetryDetail
    | LinesMsg Table.Msg
    | OdometerMsg NumberInput.Msg
    | Act String
    | AskCancel
    | KeepOrder
    | DialogMsg ConfirmDialog.Msg
    | Focused
    | AskDone
    | AskSchedule
    | SaveSchedule
    | CancelSchedule
    | DiscardMsg ConfirmDialog.Msg
    | Discard
    | DrawerMsg Drawer.Msg
    | FromMsg DatePicker.Msg
    | ToMsg DatePicker.Msg
    | Acted (Result Failure Detail)


open : String -> Maybe String -> Int -> ( Model, Cmd Msg )
open seed flash id =
    ( { id = id
      , detail = Remote.Loading
      , lines = Table.init "workorder-lines"
      , odometer = NumberInput.init odometerId
      , drawer = Drawer.init "workorder-schedule"
      , discard = Discard.init "workorder-discard"
      , dialog = ConfirmDialog.init "workorder-dialog"
      , from = DatePicker.init "workorder-from"
      , to = DatePicker.init "workorder-to"
      , saving = False
      , asking = False
      , problem = Nothing
      , attempt = Nothing
      , seed = seed
      , counter = 0
      , flash = flash
      }
    , load id
    )


load : Int -> Cmd Msg
load id =
    Api.get ("/api/work-orders/" ++ String.fromInt id) WorkOrders.detailDecoder GotDetail


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotDetail (Err f) ->
            Just f

        Acted (Err f) ->
            if f.status == 401 then
                Just f

            else
                Nothing

        _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result) }, Cmd.none )

        RetryDetail ->
            ( { model | detail = Remote.refresh model.detail }, load model.id )

        LinesMsg inner ->
            Table.update inner model.lines |> Tuple.mapBoth (\t -> { model | lines = t }) (Cmd.map LinesMsg)

        OdometerMsg inner ->
            NumberInput.update inner model.odometer |> Tuple.mapBoth (\s -> { model | odometer = s }) (Cmd.map OdometerMsg)

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> Tuple.mapBoth (\d -> { model | drawer = d }) (Cmd.map DrawerMsg)

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        AskCancel ->
            ConfirmDialog.open "workorder-cancelled" model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        KeepOrder ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none )

            else
                ConfirmDialog.close model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        Focused ->
            ( model, Cmd.none )

        FromMsg inner ->
            DatePicker.update inner model.from |> Tuple.mapBoth (\d -> { model | from = d }) (Cmd.map FromMsg)

        ToMsg inner ->
            DatePicker.update inner model.to |> Tuple.mapBoth (\d -> { model | to = d }) (Cmd.map ToMsg)

        AskSchedule ->
            case Remote.toMaybe model.detail of
                Just d ->
                    let
                        day =
                            Maybe.andThen Date.fromIso

                        ( drawer, cmd ) =
                            Drawer.open "workorder-scheduled" (Drawer.setInitialFocus [ "workorder-from" ] model.drawer)
                    in
                    ( { model
                        | drawer = drawer
                        , from = DatePicker.setValue (day d.row.fromOn) model.from
                        , to = DatePicker.setValue (day d.row.toOn) model.to
                        , problem = Nothing
                      }
                    , Cmd.map DrawerMsg cmd
                    )

                Nothing ->
                    ( model, Cmd.none )

        CancelSchedule ->
            if model.saving then
                ( model, Cmd.none )

            else if dirty model then
                Discard.ask DiscardMsg model.discard |> Tuple.mapFirst (\d -> { model | discard = d })

            else
                closeSchedule model

        DiscardMsg inner ->
            ConfirmDialog.update inner model.discard |> Tuple.mapBoth (\d -> { model | discard = d }) (Cmd.map DiscardMsg)

        Discard ->
            closeSchedule { model | discard = Tuple.first (ConfirmDialog.close model.discard) }

        SaveSchedule ->
            case Remote.toMaybe model.detail of
                Just d ->
                    if model.saving then
                        ( model, Cmd.none )

                    else
                        let
                            iso =
                                DatePicker.value >> Maybe.map Date.toIso >> Maybe.withDefault ""

                            ( next, cmd ) =
                                send model d [ ( "status", E.string "scheduled" ), ( "fromOn", E.string (iso model.from) ), ( "toOn", E.string (iso model.to) ) ]
                        in
                        ( { next | saving = True }, cmd )

                Nothing ->
                    ( model, Cmd.none )

        AskDone ->
            case Remote.toMaybe model.detail of
                Just d ->
                    if model.asking then
                        case NumberInput.value model.odometer of
                            Just km ->
                                send model d [ ( "status", E.string "done" ), ( "odometerKm", E.int (round km) ) ]

                            Nothing ->
                                ( { model | odometer = NumberInput.setValue (Just (toFloat d.vehicleKm)) model.odometer }, Cmd.none )

                    else
                        ( { model | asking = True, odometer = NumberInput.setValue (Just (toFloat d.vehicleKm)) model.odometer }, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        Act status ->
            case Remote.toMaybe model.detail of
                Just d ->
                    send
                        (if status == "cancelled" then
                            { model | dialog = ConfirmDialog.setBusy model.dialog }

                         else
                            model
                        )
                        d
                        [ ( "status", E.string status ) ]

                Nothing ->
                    ( model, Cmd.none )

        Acted (Ok d) ->
            let
                ( drawer, closing ) =
                    Drawer.close model.drawer

                ( dialog, dialogCmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model
                | detail = Remote.Loaded d
                , drawer = drawer
                , dialog = dialog
                , saving = False
                , asking = False
                , problem = Nothing
                , attempt = Nothing
                , flash =
                    if List.isEmpty d.opened then
                        Nothing

                    else
                        Just (Words.opened ctx.locale d.opened)
              }
            , Cmd.batch
                [ Cmd.map DrawerMsg closing
                , Cmd.map DialogMsg dialogCmd

                -- the button of a step that is taken is gone
                , if Maybe.map .actions (Remote.toMaybe model.detail) == Just d.actions then
                    Cmd.none

                  else
                    Klar.focus "workorder-detail" Focused
                ]
            )

        Acted (Err f) ->
            let
                answered =
                    { model | saving = False, attempt = Ui.attemptAnswered (Just f) model.attempt }
            in
            if ConfirmDialog.isOpen model.dialog then
                ( { answered | dialog = ConfirmDialog.setFailed (Api.failureProblem f) model.dialog }, Cmd.none )

            else
                ( { answered | problem = Just f }
                , if model.asking && Dict.member "odometerKm" f.fields then
                    Klar.focus odometerId Focused

                  else
                    Refused.focus [ ( "fromOn", "workorder-from" ), ( "toOn", "workorder-to" ) ] Focused f
                )


closeSchedule : Model -> ( Model, Cmd Msg )
closeSchedule model =
    Drawer.close model.drawer |> Tuple.mapBoth (\d -> { model | drawer = d, problem = Nothing }) (Cmd.map DrawerMsg)


{-| The drawer is open with other days than the order has.
-}
dirty : Model -> Bool
dirty model =
    case Remote.toMaybe model.detail of
        Just d ->
            Drawer.isOpen model.drawer
                && ( DatePicker.value model.from, DatePicker.value model.to )
                /= ( Maybe.andThen Date.fromIso d.row.fromOn, Maybe.andThen Date.fromIso d.row.toOn )

        Nothing ->
            False


odometerId : String
odometerId =
    "workorder-odometer"


send : Model -> Detail -> List ( String, E.Value ) -> ( Model, Cmd Msg )
send model d extra =
    let
        body =
            E.object (( "version", E.int d.row.version ) :: extra)

        ( key, attempt ) =
            Ui.attemptKey (model.seed ++ "-wo-status-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)
    in
    ( { model | counter = model.counter + 1, attempt = attempt, problem = Nothing }
    , Api.send "POST" ("/api/work-orders/" ++ String.fromInt model.id ++ "/status") (Just key) (Just body) WorkOrders.detailDecoder Acted
    )


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        word =
            Words.word ctx.locale

        detail =
            Remote.toMaybe model.detail

        canWrite =
            List.member "maintenance.write" permissions

        actions =
            case detail of
                Just d ->
                    if canWrite && not (List.isEmpty d.actions) then
                        Button.view [ Button.secondary, Button.id "workorder-edit", Button.icon Icon.edit, Button.href (Link.internal ("/work-orders/" ++ String.fromInt d.row.id ++ "/edit")), Button.settings ctx.settings ] (word "edit")
                            :: List.map (actionButton ctx model) d.actions

                    else
                        []

                Nothing ->
                    []

        badges =
            case detail of
                Just d ->
                    [ Badge.view [ Badge.tone (statusTone d.row.status), Badge.settings ctx.settings ] (Words.statusName ctx.locale d.row.status) ]

                Nothing ->
                    []
    in
    Detail.frame
        { back = { href = "/maintenance", label = word "back" }
        , title = detail |> Maybe.map (\d -> d.row.number) |> Maybe.withDefault (word "title")
        , badges = badges
        , actions = actions
        }
        (List.concat
            [ case model.flash of
                Just text ->
                    [ Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "workorder-flash", Alert.settings ctx.settings ] text ]

                Nothing ->
                    [ Html.text "" ]
            , case model.problem of
                Just f ->
                    if model.asking && Dict.member "odometerKm" f.fields then
                        [ Html.text "" ]

                    else
                        [ Ui.failureAlert ctx.settings f ]

                Nothing ->
                    [ Html.text "" ]
            , if model.asking then
                [ Layout.row [ Layout.gap 2, Layout.alignEnd ]
                    [ NumberInput.view OdometerMsg
                        [ NumberInput.label (word "odometer")
                        , NumberInput.suffixText "km"
                        , NumberInput.min 0
                        , NumberInput.decimals 0
                        , NumberInput.errorMaybe (model.problem |> Maybe.andThen (\f -> Dict.get "odometerKm" f.fields))
                        , NumberInput.settings ctx.settings
                        ]
                        model.odometer
                    ]
                ]

              else
                []
            , RemoteView.view [ RemoteView.id "workorder-detail", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ] model.detail (pageBody ctx model)
            ]
        )


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "done" ->
            Theme.Success

        "in_progress" ->
            Theme.Info

        "scheduled" ->
            Theme.Warning

        _ ->
            Theme.Neutral


actionButton : Context -> Model -> String -> Html Msg
actionButton ctx model status =
    let
        base =
            [ Button.id ("workorder-" ++ status), Button.settings ctx.settings ]
    in
    case status of
        "done" ->
            Button.view (Button.primary :: Button.onClick AskDone :: base) (Words.word ctx.locale "done")

        "scheduled" ->
            Button.view [ Button.primary, Button.onClick AskSchedule, Button.id "workorder-scheduled", Button.settings ctx.settings ] (Words.word ctx.locale status)

        "cancelled" ->
            Button.view [ Button.danger, Button.onClick AskCancel, Button.id "workorder-cancelled", Button.settings ctx.settings ] (Words.word ctx.locale "cancelled")

        _ ->
            Button.view (Button.primary :: Button.onClick (Act status) :: base) (Words.word ctx.locale status)


{-| The drawer that asks for the days in the workshop, and the question before a cancellation.
-}
overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        word =
            Words.word ctx.locale

        fieldError name =
            model.problem |> Maybe.andThen (\f -> Dict.get name f.fields)

        general =
            case model.problem of
                Just f ->
                    if Dict.isEmpty f.fields then
                        [ Ui.failureAlert ctx.settings f ]

                    else
                        [ Html.text "" ]

                Nothing ->
                    [ Html.text "" ]
    in
    [ Drawer.view DrawerMsg
        [ Drawer.medium
        , Drawer.busy model.saving
        , Drawer.onRequestClose CancelSchedule
        , Drawer.footer
            [ Button.view [ Button.secondary, Button.id "workorder-schedule-cancel", Button.onClick CancelSchedule, Button.settings ctx.settings ] (word "cancel")
            , Button.view [ Button.primary, Button.id "workorder-schedule-save", Button.onClick SaveSchedule, Button.loading model.saving, Button.settings ctx.settings ] (word "scheduled")
            ]
        , Drawer.settings ctx.settings
        ]
        model.drawer
        (word "scheduleTitle")
        (general
            ++ [ Layout.stack [ Layout.gap 4 ]
                    [ DatePicker.view FromMsg [ DatePicker.label (word "fromOn"), DatePicker.errorMaybe (fieldError "fromOn"), DatePicker.required, DatePicker.settings ctx.settings ] model.from
                    , DatePicker.view ToMsg [ DatePicker.label (word "toOn"), DatePicker.errorMaybe (fieldError "toOn"), DatePicker.required, DatePicker.settings ctx.settings ] model.to
                    ]
               ]
        )
    , ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (Remote.toMaybe model.detail |> Maybe.map (\d -> d.row.number ++ " " ++ d.row.title) |> Maybe.withDefault "")
        , ConfirmDialog.consequences [ word "cancelBody" ]
        , ConfirmDialog.confirmLabel (word "cancelled")
        , ConfirmDialog.cancelLabel (word "keep")
        , ConfirmDialog.onConfirm (Act "cancelled")
        , ConfirmDialog.onCancel KeepOrder
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (word "cancelTitle")
    , Discard.view ctx DiscardMsg Discard model.discard
    ]


pageBody : Context -> Model -> Detail -> List (Html Msg)
pageBody ctx model d =
    let
        word =
            Words.word ctx.locale

        r =
            d.row

        text key value =
            DescriptionList.text (word key)
                (if value == "" then
                    Detail.none ctx

                 else
                    value
                )

        day =
            Maybe.map (Ui.dateText ctx.settings) >> Maybe.withDefault ""
    in
    [ Layout.stack [ Layout.gap 4 ]
        [ Detail.card ctx
            (word "detailsSection")
            [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                [ text "vehicle" r.plate
                , text "kind" (Words.kindName ctx.locale r.kind)
                , text "workOrderTitle" r.title
                , text "plan" (Maybe.withDefault "" d.planTitle)
                , text "dueOn" (Ui.dateText ctx.settings r.dueOn)
                , text "fromOn" (day r.fromOn)
                , text "toOn" (day r.toOn)
                , text "workshop" r.workshop
                , text "odometer" (d.odometerKm |> Maybe.map (Ui.km ctx.settings) |> Maybe.withDefault "")
                , text "completedAt" (d.completedAt |> Maybe.map (Ui.dateTimeText ctx.settings) |> Maybe.withDefault "")
                , text "labour" (Detail.money ctx d.labourMinor)
                , text "parts" (Detail.money ctx d.partsMinor)
                , text "total" (Detail.money ctx r.totalMinor)
                , text "note" d.note
                ]
            ]
        , Detail.card ctx
            (word "linesSection")
            [ Table.view LinesMsg
                [ Table.remote (Remote.Loaded (List.indexedMap Tuple.pair d.lines))
                , Table.rowId Ids.int Tuple.first
                , Table.rowLabel (Tuple.second >> .description)
                , Table.columns
                    [ Table.text (Table.columnId "description") (word "description") (Tuple.second >> .description) [ Table.minWidth 220 ]
                    , Table.text (Table.columnId "qty") (word "qty") (Tuple.second >> (\l -> Format.decimalUpTo ctx.locale 2 (toFloat l.qtyX100 / 100))) [ Table.alignRight ]
                    , Table.text (Table.columnId "unit") (word "unit") (Tuple.second >> (\l -> Detail.money ctx l.unitMinor)) [ Table.alignRight ]
                    , Table.text (Table.columnId "lineTotal") (word "lineTotal") (Tuple.second >> (\l -> Detail.money ctx l.totalMinor)) [ Table.alignRight ]
                    ]
                , Table.ariaLabel (word "linesSection")
                , Table.emptyState [ EmptyState.title (word "noLines") ]
                , Table.settings ctx.settings
                ]
                model.lines
            ]
        ]
    ]
