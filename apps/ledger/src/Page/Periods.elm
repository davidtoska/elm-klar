module Page.Periods exposing (Model, Msg, init, overlays, update, view)

{-| The periods and their close workflow: an accountant requests the close, a different
controller approves or rejects it (the server enforces both rules and writes the audit row;
the screen only hides what the signed-in user may not do, and shows the server's answer).
-}

import Api
import Copy.Legacy exposing (Key(..))
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ui exposing (Effect(..), t)


type Action
    = DoRequest
    | DoApprove
    | DoReject


type alias Model =
    { periods : Remote (List Api.Period)
    , table : Table.State Int
    , status : String
    , dialog : ConfirmDialog.State
    , pending : Maybe ( Action, Api.Period )
    , text : String
    , fieldError : Maybe String
    , keys : Api.Keys
    }


type Msg
    = GotPeriods (Result Api.Failure ( List Api.Period, Int ))
    | Reload
    | StatusChosen String
    | TableMsg Table.Msg
    | Ask Action Api.Period
    | TextChanged String
    | Confirm
    | CancelDialog
    | DialogMsg ConfirmDialog.Msg
    | Done (Result Api.Failure Api.Period)
    | NoOp


init : String -> ( Model, Cmd Msg )
init seed =
    ( { periods = Remote.NotAsked |> Remote.refresh
      , table = Table.init "periods"
      , status = ""
      , dialog = ConfirmDialog.init "period-dialog"
      , pending = Nothing
      , text = ""
      , fieldError = Nothing
      , keys = Api.initKeys seed
      }
    , load ""
    )


load : String -> Cmd Msg
load status =
    Ui.get
        ("/api/periods?pageSize=200&sort=label&dir=desc"
            ++ (if status == "" then
                    ""

                else
                    "&status=" ++ status
               )
        )
        (Api.itemsDecoder Api.periodDecoder)
        GotPeriods


actionPath : Action -> String
actionPath action =
    case action of
        DoRequest ->
            "request-close"

        DoApprove ->
            "approve-close"

        DoReject ->
            "reject-close"


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        GotPeriods result ->
            let
                ( periods, effect ) =
                    Ui.settle model.periods (Result.map Tuple.first result)
            in
            ( { model | periods = periods }, Cmd.none, effect )

        Reload ->
            ( { model | periods = Remote.refresh model.periods }
            , Cmd.batch [ load model.status, Klar.focus "periods-body" NoOp ]
            , NoEffect
            )

        StatusChosen status ->
            ( { model | status = status, periods = Remote.refresh model.periods }, load status, NoEffect )

        Ask action period ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open ("period-" ++ actionPath action ++ "-" ++ String.fromInt period.id) (ConfirmDialog.clearFailure model.dialog)
            in
            ( { model | dialog = dialog, pending = Just ( action, period ), text = "", fieldError = Nothing }
            , Cmd.map DialogMsg cmd
            , NoEffect
            )

        TextChanged text ->
            ( { model | text = text, fieldError = Nothing }, Cmd.none, NoEffect )

        CancelDialog ->
            closeDialog model

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        Confirm ->
            case model.pending of
                Just ( action, period ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey model.keys

                        body =
                            case action of
                                DoRequest ->
                                    Encode.object [ ( "note", Encode.string model.text ) ]

                                DoApprove ->
                                    Encode.object []

                                DoReject ->
                                    Encode.object [ ( "reason", Encode.string model.text ) ]
                    in
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys, fieldError = Nothing }
                    , Api.request
                        { method = "POST"
                        , path = "/api/periods/" ++ String.fromInt period.id ++ "/" ++ actionPath action
                        , key = key
                        , body = Just body
                        , decoder = Api.periodDecoder
                        , toMsg = Done
                        }
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Done (Ok period) ->
            let
                replaced =
                    model.periods
                        |> Remote.map
                            (List.map
                                (\p ->
                                    if p.id == period.id then
                                        period

                                    else
                                        p
                                )
                            )

                ( closed, cmd, effect ) =
                    closeDialog { model | periods = replaced, keys = Api.settleKey (Ok period) model.keys }
            in
            ( closed, Cmd.batch [ cmd, load model.status ], effect )

        Done (Err failure) ->
            ( { model
                | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog
                , fieldError = Api.fieldMessage "reason" failure
                , keys = Api.settleKey (Err failure) model.keys
              }
            , Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )


closeDialog : Model -> ( Model, Cmd Msg, Effect )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, pending = Nothing, fieldError = Nothing }, Cmd.map DialogMsg cmd, NoEffect )



-- VIEW


statusOptions : Settings -> List (SegmentedControl.Option String)
statusOptions settings =
    [ SegmentedControl.option "" (t settings FilterAll)
    , SegmentedControl.option "open" (t settings PeriodOpen)
    , SegmentedControl.option "closing" (t settings PeriodClosing)
    , SegmentedControl.option "closed" (t settings PeriodClosed)
    ]


statusName : Settings -> String -> ( Theme.Tone, String )
statusName settings status =
    case status of
        "open" ->
            ( Theme.Success, t settings PeriodOpen )

        "closing" ->
            ( Theme.Warning, t settings PeriodClosing )

        _ ->
            ( Theme.Neutral, t settings PeriodClosed )


columns : Settings -> List String -> String -> List (Table.Column Api.Period Msg)
columns settings permissions me =
    [ Table.text (Table.columnId "label") (t settings ColPeriod) .label [ Table.width 110 ]
    , Table.badge (Table.columnId "status") (t settings ColStatus) (\p -> statusName settings p.status) []
    , Table.int (Table.columnId "entries") (t settings ColEntries) .entries [ Table.alignRight, Table.width 90 ]
    , Table.int (Table.columnId "drafts") (t settings ColDrafts) .drafts [ Table.alignRight, Table.width 90 ]
    , Table.text (Table.columnId "requestedBy") (t settings ColRequestedBy) .requestedBy [ Table.unsortable ]
    , Table.text (Table.columnId "closedBy") (t settings ColClosedBy) .closedBy [ Table.unsortable ]
    , Table.text (Table.columnId "note") (t settings ColNote) .note [ Table.unsortable, Table.minWidth 160 ]
    , Table.text (Table.columnId "actions") (t settings ColActions) (\_ -> "") [ Table.unsortable, Table.minWidth 220, Table.cell (actions settings permissions me) ]
    ]


actions : Settings -> List String -> String -> Api.Period -> Html Msg
actions settings permissions me p =
    let
        button action label tone =
            Button.view
                [ Button.small
                , tone
                , Button.id ("period-" ++ actionPath action ++ "-" ++ String.fromInt p.id)
                , Button.onClick (Ask action p)
                , Button.settings settings
                ]
                (label ++ " " ++ p.label)
    in
    case p.status of
        "open" ->
            if Ui.roleOf permissions "post" then
                button DoRequest (t settings RequestClose) Button.secondary

            else
                Html.text ""

        "closing" ->
            if Ui.roleOf permissions "approve" then
                Layout.row [ Layout.gap 2, Layout.wrap ]
                    [ if p.requestedBy == me then
                        Text.caption (t settings OwnRequestHint)

                      else
                        button DoApprove (t settings ApproveClose) Button.primary
                    , button DoReject (t settings RejectClose) Button.secondary
                    ]

            else
                Html.text ""

        _ ->
            Html.text ""


view : Settings -> List String -> String -> Model -> Html Msg
view settings permissions me model =
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = t settings PagePeriods, subtitle = t settings PeriodsIntro, back = Nothing, actions = [], badges = [] }
        , SegmentedControl.view
            [ SegmentedControl.label (t settings FilterStatus)
            , SegmentedControl.id "periods-status"
            , SegmentedControl.options (statusOptions settings)
            , SegmentedControl.selected model.status
            , SegmentedControl.onChange StatusChosen
            ]
        , Card.view [ Card.title (t settings ListLabelPeriods), Card.headingLevel 2, Card.id "periods-body" ]
            [ Table.view TableMsg
                [ Table.ariaLabel (t settings ListLabelPeriods)
                , Table.settings settings
                , Table.columns (columns settings permissions me)
                , Table.rowId Ids.int .id
                , Table.remote model.periods
                , Table.onRefresh Reload
                ]
                model.table
            ]
        ]


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        copy =
            case Maybe.map Tuple.first model.pending of
                Just DoApprove ->
                    { title = t settings DialogApproveTitle, text = t settings DialogApproveText, confirm = t settings ApproveClose, tone = Theme.Warning }

                Just DoReject ->
                    { title = t settings DialogRejectTitle, text = t settings DialogRejectText, confirm = t settings RejectClose, tone = Theme.Danger }

                _ ->
                    { title = t settings DialogRequestTitle, text = t settings DialogRequestText, confirm = t settings RequestClose, tone = Theme.Info }

        label =
            model.pending
                |> Maybe.map (\( _, p ) -> p.label)
                |> Maybe.withDefault ""

        askText =
            case Maybe.map Tuple.first model.pending of
                Just DoApprove ->
                    []

                Just DoReject ->
                    [ TextInput.view
                        [ TextInput.id "period-reason"
                        , TextInput.label (t settings ReasonLabel)
                        , TextInput.required
                        , TextInput.value model.text
                        , TextInput.onInput TextChanged
                        , TextInput.errorMaybe model.fieldError
                        , TextInput.settings settings
                        ]
                    ]

                _ ->
                    [ TextInput.view
                        [ TextInput.id "period-note"
                        , TextInput.label (t settings NoteOptional)
                        , TextInput.value model.text
                        , TextInput.onInput TextChanged
                        , TextInput.settings settings
                        ]
                    ]
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone copy.tone
        , ConfirmDialog.message (label ++ ": " ++ copy.text)
        , ConfirmDialog.body askText
        , ConfirmDialog.confirmLabel copy.confirm
        , ConfirmDialog.cancelLabel (t settings Cancel)
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel CancelDialog
        , ConfirmDialog.settings settings
        ]
        model.dialog
        (copy.title ++ " " ++ label)
    ]
