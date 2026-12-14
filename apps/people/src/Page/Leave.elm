module Page.Leave exposing (Model, Msg, init, update, view)

{-| My leave: the annual balance, my own requests (cancel while allowed) and a form
for a new request. The server checks overlap and the remaining days.
-}

import Api exposing (Balance, Failure, Leave, Page)
import Copy exposing (Key(..))
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Shared exposing (Context, Writes)


type alias Fields =
    { kind : Form.Field (Maybe String)
    , startDate : Form.Field (Maybe Date)
    , endDate : Form.Field (Maybe Date)
    , reason : Form.Field String
    }


type alias Values =
    { kind : String
    , startDate : Date
    , endDate : Date
    , reason : Maybe String
    }


kinds : List String
kinds =
    [ "annual", "sick", "parental", "unpaid", "study" ]


form : Context -> Form.Form () Fields Values
form ctx =
    let
        l =
            Shared.t ctx
    in
    Spec.define "leave" Fields Values
        |> Spec.with (Spec.choice Ids.string (l LeaveKind) |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.date (l FirstDay) |> Spec.required |> Spec.serverKey "startDate")
        |> Spec.with (Spec.date (l LastDay) |> Spec.required |> Spec.serverKey "endDate")
        |> Spec.with (Spec.text (l Reason) |> Spec.hint (l ReasonHint) |> Spec.serverKey "reason")
        |> Spec.checkFields
            (\lang f state ->
                case ( Form.get f.startDate state, Form.get f.endDate state ) of
                    ( Just start, Just end ) ->
                        if Date.compare end start == LT then
                            [ Form.problem f.endDate (Copy.text lang EndBeforeStart) ]

                        else
                            []

                    _ ->
                        []
            )
        |> Spec.build


type alias Model =
    { balance : Remote Balance
    , requests : Remote (Page Leave)
    , table : Table.State Int
    , form : Form.State ()
    , writes : Writes
    , cancels : Writes
    , notice : Maybe ( Theme.Tone, String )
    }


type Msg
    = GotBalance (Result Failure Balance)
    | GotRequests (Result Failure (Page Leave))
    | TableMsg Table.Msg
    | FormMsg Form.Msg
    | Refresh
    | Save
    | Replied Submission.Ticket (Result Failure Leave)
    | Cancel Leave
    | Cancelled (Result Failure ())
    | DismissNotice


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        f =
            form ctx
    in
    ( { balance = Remote.Loading
      , requests = Remote.Loading
      , table = Table.init "my-leave" |> Table.setPageSize 10
      , form = Form.init f |> Form.set (Form.fields f).kind (Just "annual") |> Form.markClean
      , writes = Shared.noWrites
      , cancels = Shared.noWrites
      , notice = Nothing
      }
    , requests
    )


requests : Cmd Msg
requests =
    Cmd.batch
        [ Api.get "/api/leave-balance" Api.balanceDecoder GotBalance
        , Api.get "/api/leave-requests?scope=mine&pageSize=100&sort=startDate&dir=desc" Api.leavePageDecoder GotRequests
        ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    let
        f =
            form ctx

        fields =
            Form.fields f
    in
    case msg of
        GotBalance result ->
            ( { model | balance = Shared.settle model.balance result }, Cmd.none, Shared.expired result )

        GotRequests result ->
            ( { model | requests = Shared.settle model.requests result }, Cmd.none, Shared.expired result )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, False )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update f inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, False )

        Refresh ->
            ( { model | balance = Remote.refresh model.balance, requests = Remote.refresh model.requests }, requests, False )

        Save ->
            let
                attempt =
                    Form.submit (Shared.lang ctx) f model.form
            in
            case attempt.request of
                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

                Just request ->
                    let
                        v =
                            request.values

                        payload =
                            E.object
                                [ ( "kind", E.string v.kind )
                                , ( "startDate", E.string (Date.toIso v.startDate) )
                                , ( "endDate", E.string (Date.toIso v.endDate) )
                                , ( "reason", E.string (Maybe.withDefault "" v.reason) )
                                ]

                        ( key, writes ) =
                            Shared.keyFor ctx "leave" payload model.writes
                    in
                    ( { model | form = attempt.state, writes = writes, notice = Nothing }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send "POST" "/api/leave-requests" key payload Api.leaveDecoder (Replied request.ticket)
                        ]
                    , False
                    )

        Replied ticket result ->
            let
                outcome =
                    result |> Result.map (\_ -> Shared.t ctx LeaveRequested) |> Result.mapError Shared.submissionError

                ( state, cmd ) =
                    Form.finish ticket outcome f model.form

                cleared =
                    case result of
                        Ok _ ->
                            state
                                |> Form.set fields.startDate Nothing
                                |> Form.set fields.endDate Nothing
                                |> Form.set fields.reason ""
                                |> Form.markClean

                        Err _ ->
                            state
            in
            ( { model | form = cleared, writes = Shared.settleWrite result model.writes }
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , case result of
                    Ok _ ->
                        requests

                    Err _ ->
                        Cmd.none
                ]
            , Shared.expired result
            )

        Cancel leave ->
            let
                ( key, cancels ) =
                    Shared.keyFor ctx ("cancel" ++ String.fromInt leave.id) E.null model.cancels
            in
            ( { model | cancels = cancels, notice = Nothing }
            , Api.send "DELETE" ("/api/leave-requests/" ++ String.fromInt leave.id) key E.null (D.succeed ()) Cancelled
            , False
            )

        Cancelled result ->
            let
                cancels =
                    Shared.settleWrite result model.cancels
            in
            case result of
                Ok () ->
                    ( { model | cancels = cancels, notice = Just ( Theme.Success, Shared.t ctx LeaveCancelled ) }, requests, False )

                Err failure ->
                    ( { model | cancels = cancels, notice = Just ( Theme.Danger, failure.message ) }, Cmd.none, Shared.expired result )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Shared.t ctx
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t NavLeave)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (t Retry) ]
            ]
        , case model.notice of
            Just ( tone, message ) ->
                Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] message

            Nothing ->
                Html.text ""
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "leave-balance", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
                model.balance
                (\b -> [ balanceView ctx b ])
            )
        , Layout.grid [ Layout.minColumn 420, Layout.gap 6 ]
            [ Card.view [ Card.title (t MyRequests) ] [ requestsTable ctx model ]
            , Card.view [ Card.title (t NewLeave) ] [ requestForm ctx model ]
            ]
        ]


balanceView : Context -> Balance -> Html Msg
balanceView ctx b =
    let
        t =
            Shared.t ctx
    in
    Card.view [ Card.title (t (LeaveYear b.year)) ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Layout.grid [ Layout.minColumn 160, Layout.gap 4 ]
                [ Stat.view [ Stat.label (t Entitlement), Stat.int b.entitlement, Stat.settings ctx.settings ]
                , Stat.view [ Stat.label (t DaysUsed), Stat.int b.used, Stat.settings ctx.settings ]
                , Stat.view [ Stat.label (t DaysPending), Stat.int b.pending, Stat.settings ctx.settings ]
                , Stat.view [ Stat.label (t DaysRemaining), Stat.int b.remaining, Stat.settings ctx.settings ]
                ]
            , Progress.view
                [ Progress.outOf (b.used + b.pending) b.entitlement
                , Progress.ariaLabel (t Entitlement)
                , Progress.settings ctx.settings
                ]
            ]
        ]


requestsTable : Context -> Model -> Html Msg
requestsTable ctx model =
    let
        t =
            Shared.t ctx

        lang =
            Shared.lang ctx

        day iso =
            Date.fromIso iso |> Maybe.withDefault (Date.fromEpochDay 0)
    in
    Table.view TableMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel (\l -> Copy.leaveKindLabel lang l.kind ++ " " ++ l.startDate)
        , Table.remote (Remote.map .items model.requests)
        , Table.columns
            [ Table.text (Table.columnId "kind") (t LeaveKind) (.kind >> Copy.leaveKindLabel lang) []
            , Table.date (Table.columnId "start") (t FirstDay) (.startDate >> day) []
            , Table.date (Table.columnId "end") (t LastDay) (.endDate >> day) []
            , Table.text (Table.columnId "days") (t Days) (.days >> String.fromInt) [ Table.alignRight ]
            , Table.status (Table.columnId "status") (t Status) (\l -> ( Shared.statusTone l.status, Copy.leaveStatusLabel lang l.status )) []
            , Table.text (Table.columnId "decision") (t DecisionComment) .decisionComment [ Table.wrap, Table.hiddenByDefault ]
            , Table.text (Table.columnId "actions")
                ""
                (\_ -> "")
                [ Table.unsortable
                , Table.cell
                    (\l ->
                        if l.canCancel then
                            Button.view [ Button.ghost, Button.small, Button.onClick (Cancel l), Button.settings ctx.settings ] (t CancelRequest)

                        else
                            Html.text ""
                    )
                ]
            ]
        , Table.pageSizes [ 10, 25 ]
        , Table.columnChooser
        , Table.settings ctx.settings
        , Table.onRetry Refresh
        , Table.ariaLabel (t MyRequests)
        , Table.emptyState [ EmptyState.title (t NoLeave), EmptyState.description (t NoLeaveHint) ]
        ]
        model.table


requestForm : Context -> Model -> Html Msg
requestForm ctx model =
    let
        t =
            Shared.t ctx

        f =
            form ctx

        fields =
            Form.fields f

        v =
            Form.bind (Shared.lang ctx) FormMsg f model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        kindOptions =
            Remote.Loaded (List.map (\k -> Select.option k (Copy.leaveKindLabel (Shared.lang ctx) k)) kinds)
    in
    FormLayout.view [ FormLayout.id "leave-form", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
        [ Form.summary v
        , FormLayout.grid 2
            [ FormLayout.fullRow (Form.select v fields.kind kindOptions [ Select.settings ctx.settings ])
            , Form.datePicker v fields.startDate [ DatePicker.settings ctx.settings ]
            , Form.datePicker v fields.endDate [ DatePicker.settings ctx.settings ]
            , FormLayout.fullRow (Form.textArea v fields.reason [ TextArea.minRows 2, TextArea.maxLength 500, TextArea.settings ctx.settings ])
            ]
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "send-leave", Button.loading saving, Button.settings ctx.settings ] (t SendRequest)
            ]
        ]
