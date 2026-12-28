module Page.Periods exposing (Model, Msg, enter, overlays, update, view)

{-| The periods and their close workflow: an accountant requests the close, a different
controller approves or rejects it (the server enforces both rules and writes the audit row;
the screen only hides what the signed-in user may not do, and shows the server's answer).
-}

import Api
import Api.Json
import Api.Reports
import Copy
import Copy.Period as P
import Copy.Reports as Reports
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.StatementKit as Kit
import Route
import Ui exposing (Effect(..))


type Action
    = DoRequest
    | DoApprove
    | DoReject


type alias Model =
    { periods : Remote (List Api.Reports.Period)
    , table : Table.State Int
    , status : String
    , dialog : ConfirmDialog.State
    , pending : Maybe ( Action, Api.Reports.Period )
    , text : String
    , fieldError : Maybe String
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = GotPeriods String (Result Remote.Problem ( List Api.Reports.Period, Int ))
    | Reload
    | StatusChosen String
    | TableMsg Table.Msg
    | Ask Action Api.Reports.Period
    | TextChanged String
    | Confirm
    | CancelDialog
    | DialogMsg ConfirmDialog.Msg
    | Done (KlarApi.Reply Api.Reports.Period)
    | NoOp


{-| The page is opened, or its address names another status (`/periods?status=closed`): then the
periods on the screen stay until the others have come.
-}
enter : String -> String -> Maybe Model -> ( Model, Cmd Msg )
enter seed query before =
    let
        status =
            ListKit.choice "status" "" [ "open", "closing", "closed" ] query
    in
    case before of
        Just model ->
            ( { model | status = status, periods = Remote.refresh model.periods }, load status )

        Nothing ->
            init seed status


init : String -> String -> ( Model, Cmd Msg )
init seed status =
    ( { periods = Remote.NotAsked |> Remote.refresh
      , table = Table.init "periods"
      , status = status
      , dialog = ConfirmDialog.init "period-dialog"
      , pending = Nothing
      , text = ""
      , fieldError = Nothing
      , keys = KlarApi.keys seed
      , openings = KlarApi.keys seed
      }
    , load status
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
        (Api.Json.itemsDecoder Api.Reports.periodDecoder)
        (GotPeriods status)


actionPath : Action -> String
actionPath action =
    case action of
        DoRequest ->
            "request-close"

        DoApprove ->
            "approve-close"

        DoReject ->
            "reject-close"


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        GotPeriods status result ->
            if status /= model.status then
                -- the periods of a filter that is left behind
                ( model, Cmd.none, NoEffect )

            else
                Ui.settle model.periods (Result.map Tuple.first result) |> (\( periods, effect ) -> ( { model | periods = periods }, Cmd.none, effect ))

        Reload ->
            ( { model | periods = Remote.refresh model.periods }
            , Cmd.batch [ load model.status, Klar.focus "periods-body" NoOp ]
            , NoEffect
            )

        StatusChosen status ->
            ( model, Cmd.none, GoTo (Route.href Route.Periods ++ Kit.query [ ( "status", status ) ]) )

        Ask action period ->
            let
                ( openings, keys ) =
                    KlarApi.newKeys model.openings

                ( dialog, cmd ) =
                    ConfirmDialog.open ("period-" ++ actionPath action ++ "-" ++ String.fromInt period.id) (ConfirmDialog.clearFailure model.dialog)
            in
            ( { model | dialog = dialog, pending = Just ( action, period ), text = "", fieldError = Nothing, keys = keys, openings = openings }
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
                        body =
                            case action of
                                DoRequest ->
                                    Encode.object [ ( "note", Encode.string model.text ) ]

                                DoApprove ->
                                    Encode.object []

                                DoReject ->
                                    Encode.object [ ( "reason", Encode.string model.text ) ]

                        ( keys, send ) =
                            Ui.write (Settings.locale settings)
                                { method = "POST", url = "/api/periods/" ++ String.fromInt period.id ++ "/" ++ actionPath action, body = Just body }
                                Api.Reports.periodDecoder
                                Done
                                model.keys
                    in
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys, fieldError = Nothing }, send, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Done reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok period ) ->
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
                            closeDialog { model | periods = replaced, keys = keys }
                    in
                    ( closed, Cmd.batch [ cmd, load model.status ], effect )

                ( keys, Err failure ) ->
                    ( { model
                        | dialog = ConfirmDialog.setFailed failure model.dialog
                        , fieldError = Api.fieldMessage "reason" failure
                        , keys = keys
                      }
                    , Cmd.none
                    , Ui.unauthorized failure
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
    [ SegmentedControl.option "" (Reports.filterAll (Settings.locale settings))
    , SegmentedControl.option "open" (Reports.periodOpen (Settings.locale settings))
    , SegmentedControl.option "closing" (Reports.periodClosing (Settings.locale settings))
    , SegmentedControl.option "closed" (Reports.periodClosed (Settings.locale settings))
    ]


statusName : Settings -> String -> ( Theme.Tone, String )
statusName settings status =
    case status of
        "open" ->
            ( Theme.Success, Reports.periodOpen (Settings.locale settings) )

        "closing" ->
            ( Theme.Warning, Reports.periodClosing (Settings.locale settings) )

        _ ->
            ( Theme.Neutral, Reports.periodClosed (Settings.locale settings) )


columns : Settings -> List String -> String -> List (Table.Column Api.Reports.Period Msg)
columns settings permissions me =
    [ Table.text (Table.columnId "label") (Reports.colPeriod (Settings.locale settings)) .label [ Table.width 110, Table.cell (\p -> Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.PeriodDetail p.id))) p.label) ]
    , Table.badge (Table.columnId "status") (Reports.colStatus (Settings.locale settings)) (\p -> statusName settings p.status) [ Table.width 160 ]
    , Table.int (Table.columnId "entries") (Reports.colEntries (Settings.locale settings)) .entries [ Table.alignRight, Table.width 90 ]
    , Table.int (Table.columnId "drafts") (Reports.colDrafts (Settings.locale settings)) .drafts [ Table.alignRight, Table.width 90 ]
    , Table.text (Table.columnId "requestedBy") (Reports.colRequestedBy (Settings.locale settings)) .requestedBy [ Table.unsortable ]
    , Table.text (Table.columnId "closedBy") (Reports.colClosedBy (Settings.locale settings)) .closedBy [ Table.unsortable ]
    , Table.text (Table.columnId "note") (Reports.colNote (Settings.locale settings)) (.note >> P.note (Settings.locale settings)) [ Table.unsortable, Table.minWidth 160 ]
    ]
        ++ (if Ui.roleOf permissions "period.requestClose" || Ui.roleOf permissions "period.approve" then
                -- pinned: the seven columns before it are wider than the page at 1280 px
                [ Table.actions (Table.columnId "actions") (Reports.colActions (Settings.locale settings)) (actions settings permissions me) [ Table.width 230, Table.wrap, Table.pinnedEnd ] ]

            else
                []
           )


actions : Settings -> List String -> String -> Api.Reports.Period -> List (Html Msg)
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
            if p.next && Ui.roleOf permissions "period.requestClose" then
                [ button DoRequest (Reports.requestClose (Settings.locale settings)) Button.secondary ]

            else
                []

        "closing" ->
            if Ui.roleOf permissions "period.approve" then
                [ Layout.row [ Layout.gap 2, Layout.wrap ]
                    [ if p.requestedBy == me then
                        Text.caption (Reports.ownRequestHint (Settings.locale settings))

                      else
                        button DoApprove (Reports.approveClose (Settings.locale settings)) Button.primary
                    , button DoReject (Reports.rejectClose (Settings.locale settings)) Button.secondary
                    ]
                ]

            else
                []

        _ ->
            []


view : Settings -> List String -> String -> Model -> Html Msg
view settings permissions me model =
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = Copy.periods (Settings.locale settings), subtitle = Reports.periodsIntro (Settings.locale settings), back = Nothing, actions = [], badges = [] }
        , SegmentedControl.view
            [ SegmentedControl.settings settings
            , SegmentedControl.label (Reports.filterStatus (Settings.locale settings))
            , SegmentedControl.id "periods-status"
            , SegmentedControl.options (statusOptions settings)
            , SegmentedControl.selected model.status
            , SegmentedControl.onChange StatusChosen
            ]
        , Card.view [ Card.title (Reports.listLabelPeriods (Settings.locale settings)), Card.headingLevel 2, Card.id "periods-body" ]
            [ Table.view TableMsg
                [ Table.ariaLabel (Reports.listLabelPeriods (Settings.locale settings))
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
                    { title = Reports.dialogApproveTitle (Settings.locale settings), text = Reports.dialogApproveText (Settings.locale settings), confirm = Reports.approveClose (Settings.locale settings), tone = Theme.Warning }

                Just DoReject ->
                    { title = Reports.dialogRejectTitle (Settings.locale settings), text = Reports.dialogRejectText (Settings.locale settings), confirm = Reports.rejectClose (Settings.locale settings), tone = Theme.Danger }

                _ ->
                    { title = Reports.dialogRequestTitle (Settings.locale settings), text = Reports.dialogRequestText (Settings.locale settings), confirm = Reports.requestClose (Settings.locale settings), tone = Theme.Info }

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
                        , TextInput.label (Reports.reasonLabel (Settings.locale settings))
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
                        , TextInput.label (Reports.noteOptional (Settings.locale settings))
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
        , ConfirmDialog.cancelLabel (Copy.cancel (Settings.locale settings))
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel CancelDialog
        , ConfirmDialog.settings settings
        ]
        model.dialog
        (copy.title ++ " " ++ label)
    ]
