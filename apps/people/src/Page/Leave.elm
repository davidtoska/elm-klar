module Page.Leave exposing (Model, Msg, init, update, view)

{-| My leave: the annual balance, my own requests (cancel while allowed) and a form
for a new request. The server checks overlap and the remaining days.
-}

import Api exposing (Balance, Failure, Leave, Page)
import Context exposing (Context)
import Copy
import Copy.Labels as Labels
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
import Ui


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
            Ui.t ctx
    in
    Spec.define "leave" Fields Values
        |> Spec.with (Spec.choice Ids.string (l Copy.leaveKind) |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.date (l Copy.firstDay) |> Spec.required |> Spec.serverKey "startDate")
        |> Spec.with (Spec.date (l Copy.lastDay) |> Spec.required |> Spec.serverKey "endDate")
        |> Spec.with (Spec.text (l Copy.reason) |> Spec.hint (l Copy.reasonHint) |> Spec.serverKey "reason")
        |> Spec.checkFields
            (\lang f state ->
                case ( Form.get f.startDate state, Form.get f.endDate state ) of
                    ( Just start, Just end ) ->
                        if Date.compare end start == LT then
                            [ Form.problem f.endDate (Copy.endBeforeStart lang) ]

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
    , writes : Api.Writes
    , cancels : Api.Writes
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
      , writes = Api.noWrites
      , cancels = Api.noWrites
      , notice = Nothing
      }
    , requests ctx
    )


requests : Context -> Cmd Msg
requests ctx =
    Cmd.batch
        [ Api.get (Ui.lang ctx) "/api/leave-balance" Api.balanceDecoder GotBalance
        , Api.get (Ui.lang ctx) "/api/leave-requests?scope=mine&pageSize=100&sort=startDate&dir=desc" Api.leavePageDecoder GotRequests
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
            ( { model | balance = Ui.settle model.balance result }, Cmd.none, Ui.expired result )

        GotRequests result ->
            ( { model | requests = Ui.settle model.requests result }, Cmd.none, Ui.expired result )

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
            ( { model | balance = Remote.refresh model.balance, requests = Remote.refresh model.requests }, requests ctx, False )

        Save ->
            let
                attempt =
                    Form.submit (Ui.lang ctx) f model.form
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
                            Api.keyFor ctx.keySeed "leave" payload model.writes
                    in
                    ( { model | form = attempt.state, writes = writes, notice = Nothing }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send (Ui.lang ctx) "POST" "/api/leave-requests" key payload Api.leaveDecoder (Replied request.ticket)
                        ]
                    , False
                    )

        Replied ticket result ->
            let
                outcome =
                    result |> Result.map (\_ -> Ui.t ctx Copy.leaveRequested) |> Result.mapError Api.toSubmission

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
            ( { model | form = cleared, writes = Api.settleWrite result model.writes }
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , case result of
                    Ok _ ->
                        requests ctx

                    Err _ ->
                        Cmd.none
                ]
            , Ui.expired result
            )

        Cancel leave ->
            let
                ( key, cancels ) =
                    Api.keyFor ctx.keySeed ("cancel" ++ String.fromInt leave.id) E.null model.cancels
            in
            ( { model | cancels = cancels, notice = Nothing }
            , Api.send (Ui.lang ctx) "DELETE" ("/api/leave-requests/" ++ String.fromInt leave.id) key E.null (D.succeed ()) Cancelled
            , False
            )

        Cancelled result ->
            let
                cancels =
                    Api.settleWrite result model.cancels
            in
            case result of
                Ok () ->
                    ( { model | cancels = cancels, notice = Just ( Theme.Success, Ui.t ctx Copy.leaveCancelled ) }, requests ctx, False )

                Err failure ->
                    ( { model | cancels = cancels, notice = Just ( Theme.Danger, failure.message ) }, Cmd.none, Ui.expired result )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.t ctx
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t Copy.navLeave)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (t Copy.retry) ]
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
            [ Card.view [ Card.title (t Copy.myRequests) ] [ requestsTable ctx model ]
            , Card.view [ Card.title (t Copy.newLeave) ] [ requestForm ctx model ]
            ]
        ]


balanceView : Context -> Balance -> Html Msg
balanceView ctx b =
    let
        t =
            Ui.t ctx
    in
    Card.view [ Card.title (t (Copy.leaveYear b.year)) ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Layout.grid [ Layout.minColumn 160, Layout.gap 4 ]
                [ Stat.view [ Stat.label (t Copy.entitlement), Stat.int b.entitlement, Stat.settings ctx.settings ]
                , Stat.view [ Stat.label (t Copy.daysUsed), Stat.int b.used, Stat.settings ctx.settings ]
                , Stat.view [ Stat.label (t Copy.daysPending), Stat.int b.pending, Stat.settings ctx.settings ]
                , Stat.view [ Stat.label (t Copy.daysRemaining), Stat.int b.remaining, Stat.settings ctx.settings ]
                ]
            , Progress.view
                [ Progress.outOf (b.used + b.pending) b.entitlement
                , Progress.ariaLabel (t Copy.entitlement)
                , Progress.settings ctx.settings
                ]
            ]
        ]


requestsTable : Context -> Model -> Html Msg
requestsTable ctx model =
    let
        t =
            Ui.t ctx

        lang =
            Ui.lang ctx

        day iso =
            Date.fromIso iso |> Maybe.withDefault (Date.fromEpochDay 0)
    in
    Table.view TableMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel (\l -> Labels.leaveKindLabel lang l.kind ++ " " ++ l.startDate)
        , Table.remote (Remote.map .items model.requests)
        , Table.columns
            [ Table.text (Table.columnId "kind") (t Copy.leaveKind) (.kind >> Labels.leaveKindLabel lang) []
            , Table.date (Table.columnId "start") (t Copy.firstDay) (.startDate >> day) []
            , Table.date (Table.columnId "end") (t Copy.lastDay) (.endDate >> day) []
            , Table.text (Table.columnId "days") (t Copy.days) (.days >> String.fromInt) [ Table.alignRight ]
            , Table.status (Table.columnId "status") (t Copy.status) (\l -> ( Ui.statusTone l.status, Labels.leaveStatusLabel lang l.status )) []
            , Table.text (Table.columnId "decision") (t Copy.decisionComment) .decisionComment [ Table.wrap, Table.hiddenByDefault ]
            , Table.text (Table.columnId "actions")
                ""
                (\_ -> "")
                [ Table.unsortable
                , Table.cell
                    (\l ->
                        if l.canCancel then
                            Button.view [ Button.ghost, Button.small, Button.onClick (Cancel l), Button.settings ctx.settings ] (t Copy.cancelRequest)

                        else
                            Html.text ""
                    )
                ]
            ]
        , Table.pageSizes [ 10, 25 ]
        , Table.columnChooser
        , Table.settings ctx.settings
        , Table.onRetry Refresh
        , Table.ariaLabel (t Copy.myRequests)
        , Table.emptyState [ EmptyState.title (t Copy.noLeave), EmptyState.description (t Copy.noLeaveHint) ]
        ]
        model.table


requestForm : Context -> Model -> Html Msg
requestForm ctx model =
    let
        t =
            Ui.t ctx

        f =
            form ctx

        fields =
            Form.fields f

        v =
            Form.bind (Ui.lang ctx) FormMsg f model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        kindOptions =
            Remote.Loaded (List.map (\k -> Select.option k (Labels.leaveKindLabel (Ui.lang ctx) k)) kinds)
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
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "send-leave", Button.loading saving, Button.settings ctx.settings ] (t Copy.sendRequest)
            ]
        ]
