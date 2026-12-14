module Page.Approvals exposing (Model, Msg, init, overlays, update, view)

{-| Leave approvals (manager and HR): the queue of pending requests with server paging,
sorting and a kind filter, and a dialog that approves or rejects one with a comment.
The server checks who may decide and answers per-field errors (a rejection needs a comment).
-}

import Api exposing (Failure, Page)
import Copy
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Table as Table
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Shared exposing (Context, Writes)
import Time
import Url.Builder


type alias Approval =
    { id : Int
    , employeeName : String
    , departmentName : String
    , kind : String
    , startDate : String
    , endDate : String
    , days : Int
    , status : String
    , reason : String
    , createdAt : Time.Posix
    , canDecide : Bool
    }


approvalDecoder : Decoder Approval
approvalDecoder =
    D.map8
        (\id name department kind start end days status ->
            \reason created canDecide -> Approval id name department kind start end days status reason created canDecide
        )
        (D.field "id" D.int)
        (D.field "employeeName" D.string)
        (D.field "departmentName" D.string)
        (D.field "kind" D.string)
        (D.field "startDate" D.string)
        (D.field "endDate" D.string)
        (D.field "days" D.int)
        (D.field "status" D.string)
        |> D.andThen
            (\partial ->
                D.map3 partial
                    (D.field "reason" D.string)
                    (D.field "createdAt" Api.moment)
                    (D.field "canDecide" D.bool)
            )


pageDecoder : Decoder (Page Approval)
pageDecoder =
    D.map4 Page (D.field "items" (D.list approvalDecoder)) (D.field "total" D.int) (D.field "page" D.int) (D.field "pageSize" D.int)


type alias Fields =
    { comment : Form.Field String }


type alias Values =
    { comment : Maybe String }


form : Context -> Form.Form () Fields Values
form ctx =
    Spec.define "decision" Fields Values
        |> Spec.with (Spec.text (Shared.pick ctx "Kommentar" "Comment") |> Spec.hint (Shared.pick ctx "Påkrevd når du avslår." "Required when you reject.") |> Spec.serverKey "comment")
        |> Spec.build


type alias Model =
    { table : Table.State Int
    , requests : Remote (Page Approval)
    , generation : Int
    , dialog : Modal.State
    , target : Maybe Approval
    , decision : String
    , form : Form.State ()
    , writes : Writes
    , notice : Maybe ( Theme.Tone, String )
    }


type Msg
    = TableMsg Table.Msg
    | GotRequests Int (Result Failure (Page Approval))
    | Refresh
    | Open Approval
    | DialogMsg Modal.Msg
    | FormMsg Form.Msg
    | Decide String
    | Replied Submission.Ticket (Result Failure ())
    | DismissNotice


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        model =
            { table = Table.init "approvals" |> Table.setPageSize 10
            , requests = Remote.Loading
            , generation = 0
            , dialog = Modal.init "decide-dialog" |> Modal.setInitialFocus [ "decision-comment" ]
            , target = Nothing
            , decision = "approve"
            , form = Form.init (form ctx)
            , writes = Shared.noWrites
            , notice = Nothing
            }
    in
    fetch ctx model


{-| The queue is the table's query: scope by role, pending only, search, kind, sort and page.
-}
fetch : Context -> Model -> ( Model, Cmd Msg )
fetch ctx model =
    let
        query =
            Table.query model.table

        kind =
            query.filters
                |> List.filter (\( column, _ ) -> Table.columnName column == "kind")
                |> List.head
                |> Maybe.andThen
                    (\( _, filter ) ->
                        case filter of
                            Table.OneOf (first :: _) ->
                                Just first

                            _ ->
                                Nothing
                    )

        ( sortKey, direction ) =
            case query.sort of
                ( column, dir ) :: _ ->
                    ( Table.columnName column
                    , if dir == Table.Ascending then
                        "asc"

                      else
                        "desc"
                    )

                [] ->
                    ( "startDate", "asc" )

        path =
            Url.Builder.absolute [ "api", "leave-requests" ]
                ([ Url.Builder.string "scope"
                    (if ctx.me.user.role == "hr" then
                        "all"

                     else
                        "team"
                    )
                 , Url.Builder.string "status" "pending"
                 , Url.Builder.int "page" query.page
                 , Url.Builder.int "pageSize" query.pageSize
                 , Url.Builder.string "sort" sortKey
                 , Url.Builder.string "dir" direction
                 ]
                    ++ (if String.trim query.search == "" then
                            []

                        else
                            [ Url.Builder.string "q" (String.trim query.search) ]
                       )
                    ++ (kind |> Maybe.map (\k -> [ Url.Builder.string "kind" k ]) |> Maybe.withDefault [])
                )

        generation =
            model.generation + 1
    in
    ( { model | requests = Remote.refresh model.requests, generation = generation }
    , Api.get path pageDecoder (GotRequests generation)
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    let
        f =
            form ctx
    in
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            if Table.query table /= Table.query model.table then
                let
                    ( next, request ) =
                        fetch ctx { model | table = table }
                in
                ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ], False )

            else
                ( { model | table = table }, Cmd.map TableMsg cmd, False )

        GotRequests generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                ( { model | requests = Shared.settle model.requests result }, Cmd.none, Shared.expired result )

        Refresh ->
            let
                ( next, cmd ) =
                    fetch ctx model
            in
            ( next, cmd, False )

        Open approval ->
            let
                ( dialog, cmd ) =
                    Modal.open ("decide-" ++ String.fromInt approval.id) model.dialog
            in
            ( { model | dialog = dialog, target = Just approval, form = Form.init f, notice = Nothing }
            , Cmd.map DialogMsg cmd
            , False
            )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, False )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update f inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, False )

        Decide decision ->
            case model.target of
                Nothing ->
                    ( model, Cmd.none, False )

                Just approval ->
                    let
                        attempt =
                            Form.submit (Shared.lang ctx) f model.form
                    in
                    case attempt.request of
                        Nothing ->
                            ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

                        Just request ->
                            let
                                payload =
                                    E.object
                                        [ ( "decision", E.string decision )
                                        , ( "comment", E.string (Maybe.withDefault "" request.values.comment) )
                                        ]

                                ( key, writes ) =
                                    Shared.keyFor ctx ("decide" ++ String.fromInt approval.id) payload model.writes
                            in
                            ( { model | form = attempt.state, writes = writes, decision = decision }
                            , Cmd.batch
                                [ Cmd.map FormMsg attempt.cmd
                                , Api.send "POST" ("/api/leave-requests/" ++ String.fromInt approval.id ++ "/decision") key payload (D.succeed ()) (Replied request.ticket)
                                ]
                            , False
                            )

        Replied ticket result ->
            let
                outcome =
                    result
                        |> Result.map
                            (\_ ->
                                if model.decision == "approve" then
                                    Shared.pick ctx "Forespørselen er godkjent." "The request is approved."

                                else
                                    Shared.pick ctx "Forespørselen er avslått." "The request is rejected."
                            )
                        |> Result.mapError Shared.submissionError

                ( state, cmd ) =
                    Form.finish ticket outcome f model.form

                writes =
                    Shared.settleWrite result model.writes
            in
            case result of
                Ok () ->
                    let
                        ( dialog, closeCmd ) =
                            Modal.close model.dialog

                        ( next, load ) =
                            fetch ctx { model | form = state, writes = writes, dialog = dialog, target = Nothing }
                    in
                    ( { next | notice = Just ( Theme.Success, outcomeText ctx model.decision ) }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DialogMsg closeCmd, load ]
                    , False
                    )

                Err failure ->
                    -- A 409 means somebody else decided first: the queue is out of date.
                    if failure.status == 409 then
                        let
                            ( next, load ) =
                                fetch ctx { model | form = state, writes = writes }
                        in
                        ( next, Cmd.batch [ Cmd.map FormMsg cmd, load ], False )

                    else
                        ( { model | form = state, writes = writes }, Cmd.map FormMsg cmd, Shared.expired result )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )


outcomeText : Context -> String -> String
outcomeText ctx decision =
    if decision == "approve" then
        Shared.pick ctx "Forespørselen er godkjent." "The request is approved."

    else
        Shared.pick ctx "Forespørselen er avslått." "The request is rejected."


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        title =
            Shared.pick ctx "Behandle fraværsforespørsel" "Decide on leave request"
    in
    [ Modal.view DialogMsg
        [ Modal.settings ctx.settings, Modal.medium, Modal.busy (saving model) ]
        model.dialog
        title
        (case model.target of
            Just approval ->
                [ dialogBody ctx model approval ]

            Nothing ->
                []
        )
    ]


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


dialogBody : Context -> Model -> Approval -> Html Msg
dialogBody ctx model approval =
    let
        lang =
            Shared.lang ctx

        f =
            form ctx

        fields =
            Form.fields f

        v =
            Form.bind lang FormMsg f model.form

        busy =
            saving model
    in
    Layout.stack [ Layout.gap 4 ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (Shared.pick ctx "Ansatt" "Employee") approval.employeeName
            , DescriptionList.text (Shared.pick ctx "Avdeling" "Department") approval.departmentName
            , DescriptionList.text (Shared.pick ctx "Type" "Kind") (Copy.leaveKindLabel lang approval.kind)
            , DescriptionList.text (Shared.pick ctx "Virkedager" "Working days") (String.fromInt approval.days)
            , DescriptionList.text (Shared.pick ctx "Fra" "From") approval.startDate
            , DescriptionList.text (Shared.pick ctx "Til" "To") approval.endDate
            , DescriptionList.maybe (Shared.pick ctx "Begrunnelse" "Reason") (nonEmpty approval.reason) |> DescriptionList.fullWidth
            ]
        , FormLayout.view [ FormLayout.id "decision-form", FormLayout.saving busy, FormLayout.settings ctx.settings ]
            [ Form.summary v
            , Form.textArea v fields.comment [ TextArea.id "decision-comment", TextArea.minRows 3, TextArea.maxLength 500, TextArea.settings ctx.settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry (Decide model.decision), FormLayout.settings ctx.settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.danger, Button.icon Icon.close, Button.id "reject-leave", Button.disabled busy, Button.onClick (Decide "reject"), Button.settings ctx.settings ] (Shared.pick ctx "Avslå" "Reject")
                , Button.view [ Button.primary, Button.icon Icon.check, Button.id "approve-leave", Button.loading busy, Button.onClick (Decide "approve"), Button.settings ctx.settings ] (Shared.pick ctx "Godkjenn" "Approve")
                ]
            ]
        ]


nonEmpty : String -> Maybe String
nonEmpty s =
    if String.trim s == "" then
        Nothing

    else
        Just s


view : Context -> Model -> Html Msg
view ctx model =
    let
        lang =
            Shared.lang ctx

        day iso =
            Date.fromIso iso |> Maybe.withDefault (Date.fromEpochDay 0)

        kindOptions =
            List.map (\k -> { value = k, label = Copy.leaveKindLabel lang k }) [ "annual", "sick", "parental", "unpaid", "study" ]
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Shared.pick ctx "Godkjenninger" "Leave approvals")
            , PageHeader.subtitle
                (Remote.toMaybe model.requests
                    |> Maybe.map (\p -> String.fromInt p.total ++ Shared.pick ctx " venter" " pending")
                    |> Maybe.withDefault ""
                )
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (Shared.t ctx Copy.Retry) ]
            ]
        , case model.notice of
            Just ( tone, message ) ->
                Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] message

            Nothing ->
                Html.text ""
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel (\a -> a.employeeName ++ " " ++ a.startDate)
            , Table.remote (Remote.map .items model.requests)
            , Table.server { total = Remote.toMaybe model.requests |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "employee") (Shared.pick ctx "Ansatt" "Employee") .employeeName [ Table.minWidth 180 ]
                , Table.text (Table.columnId "department") (Shared.pick ctx "Avdeling" "Department") .departmentName [ Table.unsortable ]
                , Table.text (Table.columnId "kind") (Shared.pick ctx "Type" "Kind") (.kind >> Copy.leaveKindLabel lang) [ Table.filterSelect, Table.filterOptions kindOptions ]
                , Table.date (Table.columnId "startDate") (Shared.pick ctx "Fra" "From") (.startDate >> day) []
                , Table.date (Table.columnId "end") (Shared.pick ctx "Til" "To") (.endDate >> day) [ Table.unsortable ]
                , Table.text (Table.columnId "days") (Shared.pick ctx "Dager" "Days") (.days >> String.fromInt) [ Table.alignRight ]
                , Table.text (Table.columnId "reason") (Shared.pick ctx "Begrunnelse" "Reason") .reason [ Table.wrap, Table.unsortable, Table.hiddenByDefault ]
                , Table.text (Table.columnId "actions")
                    ""
                    (\_ -> "")
                    [ Table.unsortable
                    , Table.cell
                        (\a ->
                            if a.canDecide then
                                Button.view
                                    [ Button.secondary
                                    , Button.small
                                    , Button.id ("decide-" ++ String.fromInt a.id)
                                    , Button.onClick (Open a)
                                    , Button.settings ctx.settings
                                    ]
                                    (Shared.pick ctx "Behandle" "Decide")

                            else
                                Html.text ""
                        )
                    ]
                ]
            , Table.searchable
            , Table.searchPlaceholder (Shared.pick ctx "Søk etter ansatt" "Search by employee")
            , Table.pageSizes [ 10, 25, 50 ]
            , Table.columnChooser
            , Table.settings ctx.settings
            , Table.onRetry Refresh
            , Table.onRefresh Refresh
            , Table.ariaLabel (Shared.pick ctx "Ventende fraværsforespørsler" "Pending leave requests")
            , Table.emptyState
                [ EmptyState.title (Shared.pick ctx "Ingen ventende forespørsler" "No pending requests")
                , EmptyState.description (Shared.pick ctx "Alt er behandlet." "Everything has been decided.")
                ]
            ]
            model.table
        ]
