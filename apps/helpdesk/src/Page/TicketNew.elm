module Page.TicketNew exposing (Fields, Msg, Out(..), State, Values, fillValues, form, init, isDirty, open, overlays, subscriptions, update, view)

{-| The new ticket form (screen 5): client rules, the server's message per field (422) mapped
onto the fields, a busy state and one Idempotency-Key per attempt. The right column shows the
requester's organisation and the SLA plan and first-response due time that
`GET /api/sla/preview` says would apply, asked again when the requester, queue, channel or
priority change. "New customer" opens the customer form in a dialog. "Create and open another"
keeps the person on an empty form.
-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Attach
import Context exposing (Context)
import Copy
import Copy.CustomerForm as Text
import Copy.NewTicket
import Dict
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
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
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as KText
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Options
import Page.CustomerForm as CustomerForm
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


{-| Put values into the form: how a test (and a copy of a ticket) fills it.
-}
fillValues : Locale -> Values -> Form.State () -> Form.State ()
fillValues l values state =
    let
        f =
            fields l
    in
    state
        |> Form.set f.subject values.subject
        |> Form.set f.customer (Just values.customer)
        |> Form.set f.channel (Just values.channel)
        |> Form.set f.priority (Just values.priority)
        |> Form.set f.queue (Just values.queue)
        |> Form.set f.assignee values.assignee
        |> Form.set f.tags values.tags
        |> Form.set f.body values.body


type alias State =
    { form : Form.State ()
    , customers : Remote (List (Select.Option Int))
    , known : List Api.Customer
    , search : String
    , queues : Remote (List Api.QueueInfo)
    , users : Remote (List Api.User)
    , tags : Remote (List Api.Tag)
    , preview : Remote Api.SlaPreview
    , previewKey : String
    , modal : Modal.State
    , newCustomer : CustomerForm.State
    , another : Bool
    , lastCreated : Maybe Int
    , key : Maybe String
    , writes : Int
    , files : Attach.State
    , filesError : Maybe String
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | SaveAnother
    | Saved Submission.Ticket (Result Api.Failure Api.Detail)
    | GotCustomers String (Result Api.Failure (Api.Page Api.Customer))
    | GotQueues (Result Api.Failure (List Api.QueueInfo))
    | GotUsers (Result Api.Failure (List Api.User))
    | GotTags (Result Api.Failure (List Api.Tag))
    | GotPreview String (Result Api.Failure Api.SlaPreview)
    | OpenCustomer
    | ModalMsg Modal.Msg
    | CustomerMsg CustomerForm.Msg
    | Retry
    | FilesMsg Attach.Msg


init : Locale -> State
init l =
    { form = Form.init (form l)
    , customers = Remote.NotAsked
    , known = []
    , search = ""
    , queues = Remote.NotAsked
    , users = Remote.NotAsked
    , tags = Remote.NotAsked
    , preview = Remote.NotAsked
    , previewKey = ""
    , modal = Modal.init "new-customer-dialog"
    , newCustomer = CustomerForm.init l
    , another = False
    , lastCreated = Nothing
    , key = Nothing
    , writes = 0
    , files = Attach.init "new" Nothing
    , filesError = Nothing
    }


isDirty : State -> Bool
isDirty state =
    Form.isDirty state.form || Attach.hasFiles state.files


{-| The bytes sent of the files on their way.
-}
subscriptions : State -> Sub Msg
subscriptions state =
    Sub.map FilesMsg (Attach.subscriptions state.files)


{-| An empty form and the requests for its choices. A dirty form is kept (the person signed
in again after the session ended): only its choices are asked for again.
-}
open : Locale -> State -> ( State, Cmd Msg )
open l state =
    let
        base =
            if isDirty state then
                state

            else
                let
                    fresh =
                        init l
                in
                { fresh | writes = state.writes }

        asked =
            { base | customers = Remote.Loading, queues = Remote.Loading, users = Remote.Loading, tags = Remote.Loading }
    in
    ( asked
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


{-| The key of the preview a form state asks for, when it has all four of its parts.
-}
previewParts : Locale -> State -> Maybe { customer : Int, queue : Int, priority : String, channel : String }
previewParts l state =
    let
        f =
            fields l
    in
    Maybe.map4 (\c q p ch -> { customer = c, queue = q, priority = p, channel = ch })
        (Form.get f.customer state.form)
        (Form.get f.queue state.form)
        (Form.get f.priority state.form)
        (Form.get f.channel state.form)


{-| Ask for the SLA preview when requester, queue, priority or channel changed.
-}
withPreview : Locale -> ( State, Cmd Msg ) -> ( State, Cmd Msg )
withPreview l ( state, cmd ) =
    case previewParts l state of
        Nothing ->
            ( { state | preview = Remote.NotAsked, previewKey = "" }, cmd )

        Just parts ->
            let
                key =
                    String.join "|" [ String.fromInt parts.customer, String.fromInt parts.queue, parts.priority, parts.channel ]
            in
            if key == state.previewKey then
                ( state, cmd )

            else
                ( { state | previewKey = key, preview = Remote.refresh state.preview |> loadingIfEmpty }
                , Cmd.batch
                    [ cmd
                    , Api.get l
                        (Builder.absolute [ "api", "sla", "preview" ]
                            [ Builder.int "customer" parts.customer, Builder.int "queue" parts.queue, Builder.string "priority" parts.priority, Builder.string "channel" parts.channel ]
                        )
                        Api.slaPreview
                        (GotPreview key)
                    ]
                )


loadingIfEmpty : Remote a -> Remote a
loadingIfEmpty remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    let
        f =
            fields l

        plain ( s, c ) =
            ( s, c, Stay )
    in
    case msg of
        FormMsg inner ->
            let
                ( edited, cmd ) =
                    Form.update (form l) inner state.form

                next =
                    -- Another queue may have other people: the assignee must work in it.
                    if Form.get f.queue edited /= Form.get f.queue state.form && not (staysAssigned f edited state) then
                        Form.set f.assignee Nothing edited

                    else
                        edited

                query =
                    Form.query f.customer next
            in
            if query /= Form.query f.customer state.form then
                withPreview l ( { state | form = next, key = Nothing, search = query, customers = Remote.refresh state.customers }, Cmd.batch [ Cmd.map FormMsg cmd, searchCustomers l query ] )
                    |> plain

            else
                withPreview l ( { state | form = next, key = Nothing }, Cmd.map FormMsg cmd ) |> plain

        SaveAnother ->
            update l seed Save { state | another = True }

        Save ->
            if Attach.blocker l state.files /= Nothing then
                ( { state | filesError = Attach.blocker l state.files, another = False }, Cmd.none, Stay )

            else
                let
                    attempt =
                        Form.submit l (form l) state.form
                in
                case attempt.request of
                    Nothing ->
                        ( { state | form = attempt.state, another = False }, Cmd.map FormMsg attempt.cmd, Stay )

                    Just request ->
                        let
                            ( key, writes ) =
                                case state.key of
                                    Just existing ->
                                        ( existing, state.writes )

                                    Nothing ->
                                        ( seed ++ "-new-" ++ String.fromInt (state.writes + 1), state.writes + 1 )
                        in
                        ( { state | form = attempt.state, key = Just key, writes = writes, filesError = Nothing }
                        , Cmd.batch
                            [ Cmd.map FormMsg attempt.cmd
                            , Api.write l "POST" key "/api/tickets" (encode (Attach.ids state.files) request.values) Api.detail (Saved request.ticket)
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
                    if state.another then
                        ( { state
                            | form = Form.init (form l)
                            , key = Nothing
                            , another = False
                            , lastCreated = Just detail.ticket.id
                            , files = Attach.clear state.files
                            , preview = Remote.NotAsked
                            , previewKey = ""
                          }
                        , Cmd.map FormMsg (Cmd.batch [ cmd, Form.focus f.subject ])
                        , Stay
                        )

                    else
                        ( { state | form = Form.markClean next, key = Nothing, files = Attach.clear state.files }, Cmd.map FormMsg cmd, Created detail.ticket.id )

                Err error ->
                    ( { state | form = next, another = False, filesError = Dict.get "attachmentIds" error.fields }, Cmd.map FormMsg cmd, expired error )

        FilesMsg inner ->
            let
                ( files, cmd, ended ) =
                    Attach.update l seed inner state.files
            in
            ( { state | files = files, key = Nothing, filesError = Nothing }
            , Cmd.map FilesMsg cmd
            , if ended then
                Expired

              else
                Stay
            )

        GotCustomers query result ->
            if query /= state.search then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Ok page ->
                        ( { state
                            | customers = Remote.settle state.customers (Ok (List.map customerOption page.items))
                            , known = merge page.items state.known
                          }
                        , Cmd.none
                        , Stay
                        )

                    Err error ->
                        ( { state | customers = Remote.settle state.customers (Err error.problem) }, Cmd.none, expired error )

        GotQueues result ->
            settle (\v -> { state | queues = v state.queues }) result

        GotUsers result ->
            settle (\v -> { state | users = v state.users }) result

        GotTags result ->
            settle (\v -> { state | tags = v state.tags }) result

        GotPreview key result ->
            if key /= state.previewKey then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Ok preview ->
                        ( { state | preview = Remote.settle state.preview (Ok preview) }, Cmd.none, Stay )

                    Err error ->
                        ( { state | preview = Remote.settle state.preview (Err error.problem) }, Cmd.none, expired error )

        OpenCustomer ->
            let
                ( fresh, openCmd ) =
                    CustomerForm.open l CustomerForm.New state.newCustomer

                ( modal, modalCmd ) =
                    Modal.open "new-ticket-customer-add" state.modal
            in
            ( { state | newCustomer = fresh, modal = modal }, Cmd.batch [ Cmd.map CustomerMsg openCmd, Cmd.map ModalMsg modalCmd ], Stay )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, Stay )

        CustomerMsg inner ->
            let
                ( customerState, cmd, out ) =
                    CustomerForm.update l (seed ++ "-nt") inner state.newCustomer

                mapped =
                    Cmd.map CustomerMsg cmd

                ( closed, closeCmd ) =
                    Modal.close state.modal

                -- The writes go on: the next customer must not reuse the key of this one.
                emptied =
                    CustomerForm.init l |> (\fresh -> { fresh | writes = customerState.writes })
            in
            case out of
                CustomerForm.Done customer ->
                    withPreview l
                        ( { state
                            | newCustomer = emptied
                            , modal = closed
                            , known = merge [ customer ] state.known
                            , form =
                                state.form
                                    |> Form.setOption f.customer (customerOption customer)
                          }
                        , Cmd.batch [ mapped, Cmd.map ModalMsg closeCmd ]
                        )
                        |> plain

                CustomerForm.Cancelled ->
                    ( { state | newCustomer = emptied, modal = closed }, Cmd.batch [ mapped, Cmd.map ModalMsg closeCmd ], Stay )

                CustomerForm.Expired ->
                    ( { state | newCustomer = customerState }, mapped, Expired )

                CustomerForm.Stay ->
                    ( { state | newCustomer = customerState }, mapped, Stay )

        Retry ->
            let
                ( next, cmd ) =
                    open l state
            in
            ( { next | form = state.form, files = state.files }, cmd, Stay )


staysAssigned : Fields -> Form.State () -> State -> Bool
staysAssigned f edited state =
    case ( Form.get f.assignee edited, Remote.toMaybe state.users ) of
        ( Just id, Just people ) ->
            List.any (\u -> u.id == id && Options.mayTake (Form.get f.queue edited) u) people

        _ ->
            True


customerOption : Api.Customer -> Select.Option Int
customerOption c =
    Select.option c.id c.name |> Select.withDescription (c.email ++ " · " ++ c.org)


merge : List Api.Customer -> List Api.Customer -> List Api.Customer
merge fresh old =
    fresh ++ List.filter (\c -> not (List.any (\n -> n.id == c.id) fresh)) old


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


encode : List Int -> Values -> E.Value
encode files values =
    E.object
        [ ( "subject", E.string values.subject )
        , ( "customerId", E.int values.customer )
        , ( "channel", E.string values.channel )
        , ( "priority", E.string values.priority )
        , ( "queueId", E.int values.queue )
        , ( "assigneeId", Maybe.map E.int values.assignee |> Maybe.withDefault E.null )
        , ( "tags", E.list E.int values.tags )
        , ( "body", E.string values.body )
        , ( "attachmentIds", E.list E.int files )
        ]



-- VIEW


view : Context -> State -> Html Msg
view context state =
    let
        settings =
            context.settings

        me =
            { me = context.user.id, others = context.can "ticket.assignAny" }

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

        selected =
            Form.get f.customer state.form |> Maybe.andThen (\id -> List.filter (\c -> c.id == id) state.known |> List.head)
    in
    Layout.stack [ Layout.gap 4 ]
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
        , case state.lastCreated of
            Just id ->
                Alert.view [ Alert.tone Theme.Success, Alert.settings settings ]
                    (Text.createdNotice l id)

            Nothing ->
                Html.text ""
        , Layout.grid [ Layout.minColumn 340, Layout.gap 4 ]
            [ Card.view []
                [ FormLayout.view [ FormLayout.id "new-ticket-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel (Copy.NewTicket.newTicketTitle l) ]
                    [ Form.summary bound
                    , Form.textInput bound f.subject [ TextInput.autofocus, TextInput.settings settings ]
                    , Layout.row [ Layout.gap 2, Layout.alignEnd ]
                        [ Html.div [ Attr.style "flex" "1" ]
                            [ Form.select bound f.customer state.customers [ Select.serverSearch, Select.searchPlaceholder (Copy.NewTicket.customerSearchPlaceholder l), Select.onRetry Retry, Select.settings settings ] ]
                        , Button.view [ Button.secondary, Button.id "new-ticket-customer-add", Button.onClick OpenCustomer, Button.settings settings ] (Text.newCustomerButton l)
                        ]
                    , Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
                        [ Form.select bound f.channel (Remote.Loaded (Options.channels l)) [ Select.settings settings ]
                        , Form.select bound f.priority (Remote.Loaded (Options.priorities l)) [ Select.settings settings ]
                        , Form.select bound f.queue (Options.queues state.queues) [ Select.onRetry Retry, Select.settings settings ]
                        , Form.select bound f.assignee (Options.assignees me (Form.get f.queue state.form) state.users) [ Select.clearable, Select.onRetry Retry, Select.settings settings ]
                        ]
                    , Form.multiSelect bound f.tags (Options.tags state.tags) [ MultiSelect.settings settings ]
                    , Form.textArea bound f.body [ TextArea.minRows 6, TextArea.hint (Copy.NewTicket.bodyHint l), TextArea.settings settings ]
                    , Layout.stack [ Layout.gap 1 ]
                        [ Attach.view settings busy state.files |> Html.map FilesMsg
                        , case state.filesError of
                            Just text ->
                                Alert.view [ Alert.tone Theme.Danger, Alert.id "new-ticket-files-error", Alert.settings settings ] text

                            Nothing ->
                                Html.text ""
                        ]
                    , FormLayout.actions
                        [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                        , Layout.spacer
                        , Button.view [ Button.secondary, Button.id "new-ticket-another", Button.onClick SaveAnother, Button.disabled busy, Button.settings settings ] (Text.createAndAnother l)
                        , Button.view
                            [ Button.primary, Button.submit, Button.id "new-ticket-submit", Button.loading busy, Button.settings settings ]
                            (Copy.NewTicket.createTicket l)
                        ]
                    ]
                ]
            , previewCard settings selected state.preview
            ]
        ]


previewCard : Settings -> Maybe Api.Customer -> Remote Api.SlaPreview -> Html Msg
previewCard settings selected preview =
    let
        l =
            Settings.locale settings

        lines =
            case selected of
                Nothing ->
                    [ KText.muted (Text.slaNothingYet l) ]

                Just customer ->
                    [ KText.paragraph (Text.organisationLabel l ++ ": " ++ customer.org)
                    , if customer.blocked then
                        Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] (Text.customerBlockedNote l)

                      else
                        Html.text ""
                    , case preview of
                        Remote.Loaded p ->
                            Html.div [ Attr.id "sla-preview-body" ]
                                [ KText.paragraph (Text.slaPlan l ++ ": " ++ p.planName)
                                , KText.paragraph (Text.slaCalendar l ++ ": " ++ p.calendar)
                                , KText.paragraph
                                    (if p.firstResponseMet then
                                        Text.firstResponseMet l

                                     else
                                        p.firstResponseDueAt
                                            |> Maybe.map (\at -> Text.firstResponseDue l (Fmt.dateTime settings at))
                                            |> Maybe.withDefault ""
                                    )
                                , KText.paragraph (Text.resolutionDue l (Fmt.dateTime settings p.resolutionDueAt))
                                ]

                        Remote.Loading ->
                            KText.muted "..."

                        _ ->
                            Html.text ""
                    ]
    in
    Html.div [ Attr.id "sla-preview" ]
        [ Card.view [ Card.title (Text.slaTitle l), Card.headingLevel 2 ] [ Layout.stack [ Layout.gap 2 ] lines ] ]


{-| The "New customer" dialog.
-}
overlays : Settings -> { canBlock : Bool } -> State -> List (Overlay Msg)
overlays settings options state =
    let
        l =
            Settings.locale settings
    in
    [ Modal.view ModalMsg
        [ Modal.medium, Modal.settings settings ]
        state.modal
        (Text.newCustomerTitle l)
        [ CustomerForm.view settings { canBlock = options.canBlock, dialog = True } state.newCustomer |> Html.map CustomerMsg ]
    ]
