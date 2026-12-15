module Page.NewTicket exposing (Msg, Out(..), State, init, open, update, view)

{-| The new ticket form: client rules, the server's message per field (422) mapped onto
the fields, a busy state and one Idempotency-Key per attempt (kept for a retry, renewed
when the user edits).
-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Copy
import Copy.NewTicket
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Options
import Route
import Url.Builder as Builder


type Out
    = Stay
    | Expired
    | Created Int


type alias Fields =
    { subject : Form.Field String
    , customer : Form.Field (Maybe Int)
    , channel : Form.Field (Maybe String)
    , priority : Form.Field (Maybe String)
    , queue : Form.Field (Maybe Int)
    , assignee : Form.Field (Maybe Int)
    , tags : Form.Field (List Int)
    , body : Form.Field String
    }


type alias Values =
    { subject : String
    , customer : Int
    , channel : String
    , priority : String
    , queue : Int
    , assignee : Maybe Int
    , tags : List Int
    , body : String
    }


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "new-ticket" Fields Values
        |> Spec.with (Spec.text (Copy.subject l) |> Spec.required |> Spec.rules [ Validate.minLength 3, Validate.maxLength 160 ] |> Spec.serverKey "subject")
        |> Spec.with (Spec.choice Ids.int (Copy.customer l) |> Spec.required |> Spec.serverKey "customerId")
        |> Spec.with (Spec.choice Ids.string (Copy.channel l) |> Spec.required |> Spec.serverKey "channel")
        |> Spec.with (Spec.choice Ids.string (Copy.priority l) |> Spec.required |> Spec.serverKey "priority")
        |> Spec.with (Spec.choice Ids.int (Copy.queue l) |> Spec.required |> Spec.serverKey "queueId")
        |> Spec.with (Spec.choice Ids.int (Copy.assigneeLabel l) |> Spec.serverKey "assigneeId")
        |> Spec.with (Spec.choices Ids.int (Copy.tags l) |> Spec.serverKey "tags")
        |> Spec.with (Spec.text (Copy.NewTicket.bodyLabel l) |> Spec.required |> Spec.rules [ Validate.maxLength 20000 ] |> Spec.serverKey "body")
        |> Spec.build


fields : Locale -> Fields
fields l =
    Form.fields (form l)


type alias State =
    { form : Form.State ()
    , customers : Remote (List (Select.Option Int))
    , search : String
    , queues : Remote (List Api.QueueInfo)
    , users : Remote (List Api.User)
    , tags : Remote (List Api.Tag)
    , key : Maybe String
    , writes : Int
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Api.Detail)
    | GotCustomers String (Result Api.Failure (Api.Page Api.Customer))
    | GotQueues (Result Api.Failure (List Api.QueueInfo))
    | GotUsers (Result Api.Failure (List Api.User))
    | GotTags (Result Api.Failure (List Api.Tag))
    | Retry


init : Locale -> State
init l =
    { form = Form.init (form l)
    , customers = Remote.NotAsked
    , search = ""
    , queues = Remote.NotAsked
    , users = Remote.NotAsked
    , tags = Remote.NotAsked
    , key = Nothing
    , writes = 0
    }


{-| An empty form, and the requests for its choices.
-}
open : Locale -> State -> ( State, Cmd Msg )
open l state =
    let
        fresh =
            init l
    in
    ( { fresh
        | customers = Remote.Loading
        , queues = Remote.Loading
        , users = Remote.Loading
        , tags = Remote.Loading
        , writes = state.writes
      }
    , Cmd.batch
        [ searchCustomers l ""
        , Api.get l "/api/queues" Api.queue GotQueues
        , Api.get l "/api/users" Api.users GotUsers
        , Api.get l "/api/tags" Api.tags GotTags
        ]
    )


searchCustomers : Locale -> String -> Cmd Msg
searchCustomers l query =
    Api.get l
        (Builder.absolute [ "api", "customers" ] [ Builder.string "q" query, Builder.int "pageSize" 20, Builder.string "sort" "name" ])
        (Api.page Api.customer)
        (GotCustomers query)


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    let
        f =
            fields l
    in
    case msg of
        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form

                changed =
                    Form.query f.customer next /= Form.query f.customer state.form

                query =
                    Form.query f.customer next
            in
            if changed then
                ( { state | form = next, key = Nothing, search = query, customers = Remote.refresh state.customers }
                , Cmd.batch [ Cmd.map FormMsg cmd, searchCustomers l query ]
                , Stay
                )

            else
                ( { state | form = next, key = Nothing }, Cmd.map FormMsg cmd, Stay )

        Save ->
            let
                attempt =
                    Form.submit l (form l) state.form
            in
            case attempt.request of
                Nothing ->
                    ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

                Just request ->
                    let
                        ( key, writes ) =
                            case state.key of
                                Just existing ->
                                    ( existing, state.writes )

                                Nothing ->
                                    ( seed ++ "-new-" ++ String.fromInt (state.writes + 1), state.writes + 1 )
                    in
                    ( { state | form = attempt.state, key = Just key, writes = writes }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.write l "POST" key "/api/tickets" (encode request.values) Api.detail (Saved request.ticket)
                        ]
                    , Stay
                    )

        Saved ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Copy.NewTicket.ticketCreated l) |> Result.mapError Api.toSubmission) (form l) state.form
            in
            case result of
                Ok detail ->
                    ( { state | form = Form.markClean next, key = Nothing }, Cmd.map FormMsg cmd, Created detail.ticket.id )

                Err error ->
                    ( { state | form = next }, Cmd.map FormMsg cmd, expired error )

        GotCustomers query result ->
            if query /= state.search then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Ok page ->
                        ( { state | customers = Remote.settle state.customers (Ok (List.map (\c -> Select.option c.id c.name |> Select.withDescription (c.email ++ " · " ++ c.org)) page.items)) }, Cmd.none, Stay )

                    Err error ->
                        ( { state | customers = Remote.settle state.customers (Err error.problem) }, Cmd.none, expired error )

        GotQueues result ->
            settle (\v -> { state | queues = v state.queues }) result

        GotUsers result ->
            settle (\v -> { state | users = v state.users }) result

        GotTags result ->
            settle (\v -> { state | tags = v state.tags }) result

        Retry ->
            let
                ( next, cmd ) =
                    open l state
            in
            ( { next | form = state.form }, cmd, Stay )


settle : ((Remote a -> Remote a) -> State) -> Result Api.Failure a -> ( State, Cmd Msg, Out )
settle set result =
    case result of
        Ok value ->
            ( set (\old -> Remote.settle old (Ok value)), Cmd.none, Stay )

        Err error ->
            ( set (\old -> Remote.settle old (Err error.problem)), Cmd.none, expired error )


expired : Api.Failure -> Out
expired error =
    if Remote.kind error.problem == Remote.unauthorized then
        Expired

    else
        Stay


encode : Values -> E.Value
encode values =
    E.object
        [ ( "subject", E.string values.subject )
        , ( "customerId", E.int values.customer )
        , ( "channel", E.string values.channel )
        , ( "priority", E.string values.priority )
        , ( "queueId", E.int values.queue )
        , ( "assigneeId", Maybe.map E.int values.assignee |> Maybe.withDefault E.null )
        , ( "tags", E.list E.int values.tags )
        , ( "body", E.string values.body )
        ]



-- VIEW


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings

        f =
            fields l

        bound =
            Form.bind l FormMsg (form l) state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting

        failedChoices =
            Remote.isFailed state.queues || Remote.isFailed state.users || Remote.isFailed state.tags
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view [ PageHeader.title (Copy.NewTicket.newTicketTitle l), PageHeader.backLink { href = Route.href (Route.Tickets ""), label = Copy.back l } ]
        , if failedChoices then
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.id "new-ticket-retry", Button.onClick Retry, Button.settings settings ] (Copy.retry l) ]
                , Alert.settings settings
                ]
                (Copy.loadingFailed l)

          else
            Html.text ""
        , Card.view []
            [ FormLayout.view [ FormLayout.id "new-ticket-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel (Copy.NewTicket.newTicketTitle l) ]
                [ Form.summary bound
                , Form.textInput bound f.subject [ TextInput.autofocus, TextInput.settings settings ]
                , Form.select bound f.customer state.customers [ Select.serverSearch, Select.searchPlaceholder (Copy.NewTicket.customerSearchPlaceholder l), Select.onRetry Retry, Select.settings settings ]
                , Layout.grid [ Layout.minColumn 220, Layout.gap 16 ]
                    [ Form.select bound f.channel (Remote.Loaded (Options.channels l)) [ Select.settings settings ]
                    , Form.select bound f.priority (Remote.Loaded (Options.priorities l)) [ Select.settings settings ]
                    , Form.select bound f.queue (Options.queues state.queues) [ Select.onRetry Retry, Select.settings settings ]
                    , Form.select bound f.assignee (Options.users state.users) [ Select.clearable, Select.onRetry Retry, Select.settings settings ]
                    ]
                , Form.multiSelect bound f.tags (Options.tags state.tags) [ MultiSelect.settings settings ]
                , Form.textArea bound f.body [ TextArea.minRows 6, TextArea.hint (Copy.NewTicket.bodyHint l), TextArea.settings settings ]
                , FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                    , Layout.spacer
                    , Button.view
                        [ Button.primary, Button.submit, Button.id "new-ticket-submit", Button.loading busy, Button.settings settings ]
                        (Copy.NewTicket.createTicket l)
                    ]
                ]
            ]
        ]
