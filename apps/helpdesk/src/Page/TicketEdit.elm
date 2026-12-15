module Page.TicketEdit exposing (Msg, Out(..), State, init, load, open, update, viewCsat, viewEdit)

{-| The edit form of a ticket (subject, status, priority, queue, assignee, tags) and the
CSAT form of a solved ticket. Both save with the ticket's `version`: a 409 keeps what the
user typed, takes the new version and asks the page to load the current ticket.
Every write carries an Idempotency-Key that a retry reuses and an edit renews.
-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Copy
import Copy.Topic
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
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Options


type Out
    = Stay
    | Expired
    | Updated Api.Detail
    | Conflict


type alias Fields =
    { subject : Form.Field String
    , status : Form.Field (Maybe String)
    , priority : Form.Field (Maybe String)
    , queue : Form.Field (Maybe Int)
    , assignee : Form.Field (Maybe Int)
    , tags : Form.Field (List Int)
    , topic : Form.Field (Maybe Int)
    }


type alias Values =
    { subject : String
    , status : String
    , priority : String
    , queue : Int
    , assignee : Maybe Int
    , tags : List Int
    , topic : Maybe Int
    }


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "ticket-edit" Fields Values
        |> Spec.with (Spec.text (Copy.subject l) |> Spec.required |> Spec.rules [ Validate.minLength 3, Validate.maxLength 160 ] |> Spec.serverKey "subject")
        |> Spec.with (Spec.choice Ids.string (Copy.statusLabel l) |> Spec.required |> Spec.serverKey "status")
        |> Spec.with (Spec.choice Ids.string (Copy.priority l) |> Spec.required |> Spec.serverKey "priority")
        |> Spec.with (Spec.choice Ids.int (Copy.queue l) |> Spec.required |> Spec.serverKey "queueId")
        |> Spec.with (Spec.choice Ids.int (Copy.assigneeLabel l) |> Spec.serverKey "assigneeId")
        |> Spec.with (Spec.choices Ids.int (Copy.tags l) |> Spec.serverKey "tags")
        |> Spec.with (Spec.choice Ids.int (Copy.Topic.reason l) |> Spec.serverKey "topic")
        |> Spec.build


fields : Locale -> Fields
fields l =
    Form.fields (form l)


type alias CsatFields =
    { score : Form.Field (Maybe Int)
    , comment : Form.Field String
    }


type alias CsatValues =
    { score : Int
    , comment : Maybe String
    }


csatForm : Locale -> Form.Form () CsatFields CsatValues
csatForm l =
    Spec.define "ticket-csat" CsatFields CsatValues
        |> Spec.with (Spec.choice Ids.int (Copy.csatScore l) |> Spec.required |> Spec.serverKey "score")
        |> Spec.with (Spec.text (Copy.csatComment l) |> Spec.rules [ Validate.maxLength 500 ] |> Spec.serverKey "comment")
        |> Spec.build


csatFields : Locale -> CsatFields
csatFields l =
    Form.fields (csatForm l)


type alias State =
    { form : Form.State ()
    , csat : Form.State ()
    , ticketId : Int
    , version : Int
    , waitingOn : String
    , key : Maybe String
    , csatKey : Maybe String
    , writes : Int
    , queues : Remote (List Api.QueueInfo)
    , users : Remote (List Api.User)
    , tags : Remote (List Api.Tag)
    , topics : Remote (List Api.Topic)
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Api.Detail)
    | CsatMsg Form.Msg
    | SaveCsat
    | CsatSaved Submission.Ticket (Result Api.Failure Api.Detail)
    | GotQueues (Result Api.Failure (List Api.QueueInfo))
    | GotUsers (Result Api.Failure (List Api.User))
    | GotTags (Result Api.Failure (List Api.Tag))
    | GotTopics (Result Api.Failure (List Api.Topic))
    | Retry


init : Locale -> State
init l =
    { form = Form.init (form l)
    , csat = Form.init (csatForm l)
    , ticketId = 0
    , version = 0
    , waitingOn = ""
    , key = Nothing
    , csatKey = Nothing
    , writes = 0
    , queues = Remote.NotAsked
    , users = Remote.NotAsked
    , tags = Remote.NotAsked
    , topics = Remote.NotAsked
    }


{-| The page of a ticket opens: the choices are requested again.
-}
open : Locale -> State -> ( State, Cmd Msg )
open l state =
    ( { state
        | queues = Remote.refresh state.queues
        , users = Remote.refresh state.users
        , tags = Remote.refresh state.tags
        , topics = Remote.refresh state.topics
        , form = Form.init (form l)
        , csat = Form.init (csatForm l)
        , ticketId = 0
      }
    , Cmd.batch
        [ Api.get l "/api/queues" Api.queue GotQueues
        , Api.get l "/api/users" Api.users GotUsers
        , Api.get l "/api/tags" Api.tags GotTags
        , Api.get l "/api/topics" Api.topics GotTopics
        ]
    )


{-| A ticket arrived (loaded, saved, or fetched after a conflict). A new ticket, or one the
user has not edited, fills the form; an edited form keeps its values and takes the version.
-}
load : Locale -> Api.Detail -> State -> State
load l detail state =
    let
        ticket =
            detail.ticket

        f =
            fields l

        filled =
            Form.init (form l)
                |> Form.setOption f.status (Select.option ticket.status (Copy.statusName l ticket.status))
                |> Form.setOption f.priority (Select.option ticket.priority (Copy.priorityName l ticket.priority))
                |> Form.setOption f.queue (Select.option ticket.queueId ticket.queue)
                |> setAssignee f ticket
                |> setTopic l f ticket
                |> Form.set f.subject ticket.subject
                |> Form.set f.tags (List.map .id ticket.tags)
                |> Form.markClean
    in
    if ticket.id /= state.ticketId || not (Form.isDirty state.form) then
        { state | form = filled, ticketId = ticket.id, version = ticket.version, waitingOn = ticket.waitingOn, key = Nothing }

    else
        { state | version = ticket.version, waitingOn = ticket.waitingOn }


setTopic : Locale -> Fields -> Api.Ticket -> Form.State () -> Form.State ()
setTopic l f ticket formState =
    case ( ticket.topicId, Copy.Topic.ofTicket l ticket ) of
        ( Just id, Just name ) ->
            Form.setOption f.topic (Select.option id name) formState

        _ ->
            formState


setAssignee : Fields -> Api.Ticket -> Form.State () -> Form.State ()
setAssignee f ticket formState =
    case ( ticket.assigneeId, ticket.assignee ) of
        ( Just id, Just name ) ->
            Form.setOption f.assignee (Select.option id name) formState

        _ ->
            formState



-- UPDATE


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    case msg of
        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form
            in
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
                            freshKey seed "edit" state.key state.writes
                    in
                    ( { state | form = attempt.state, key = Just key, writes = writes }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.write l "PUT" key ("/api/tickets/" ++ String.fromInt state.ticketId) (encode state.version state.waitingOn request.values) Api.detail (Saved request.ticket)
                        ]
                    , Stay
                    )

        Saved ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Copy.ticketSaved l) |> Result.mapError Api.toSubmission) (form l) state.form
            in
            case result of
                Ok detail ->
                    ( { state | form = Form.markClean next, key = Nothing, version = detail.ticket.version }, Cmd.map FormMsg cmd, Updated detail )

                Err error ->
                    ( { state | form = next }, Cmd.map FormMsg cmd, outOf error )

        CsatMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (csatForm l) inner state.csat
            in
            ( { state | csat = next, csatKey = Nothing }, Cmd.map CsatMsg cmd, Stay )

        SaveCsat ->
            let
                attempt =
                    Form.submit l (csatForm l) state.csat
            in
            case attempt.request of
                Nothing ->
                    ( { state | csat = attempt.state }, Cmd.map CsatMsg attempt.cmd, Stay )

                Just request ->
                    let
                        ( key, writes ) =
                            freshKey seed "csat" state.csatKey state.writes

                        body =
                            E.object
                                [ ( "score", E.int request.values.score )
                                , ( "comment", E.string (Maybe.withDefault "" request.values.comment) )
                                ]
                    in
                    ( { state | csat = attempt.state, csatKey = Just key, writes = writes }
                    , Cmd.batch
                        [ Cmd.map CsatMsg attempt.cmd
                        , Api.write l "POST" key ("/api/tickets/" ++ String.fromInt state.ticketId ++ "/csat") body Api.detail (CsatSaved request.ticket)
                        ]
                    , Stay
                    )

        CsatSaved ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Copy.csatSaved l) |> Result.mapError Api.toSubmission) (csatForm l) state.csat
            in
            case result of
                Ok detail ->
                    ( { state | csat = Form.markClean next, csatKey = Nothing, version = detail.ticket.version }, Cmd.map CsatMsg cmd, Updated detail )

                Err error ->
                    ( { state | csat = next }, Cmd.map CsatMsg cmd, outOf error )

        GotQueues result ->
            settle (\v -> { state | queues = v state.queues }) result

        GotUsers result ->
            settle (\v -> { state | users = v state.users }) result

        GotTags result ->
            settle (\v -> { state | tags = v state.tags }) result

        GotTopics result ->
            settle (\v -> { state | topics = v state.topics }) result

        Retry ->
            let
                ( next, cmd ) =
                    open l state
            in
            ( { next | form = state.form, ticketId = state.ticketId }, cmd, Stay )


freshKey : String -> String -> Maybe String -> Int -> ( String, Int )
freshKey seed kind existing writes =
    case existing of
        Just key ->
            ( key, writes )

        Nothing ->
            ( seed ++ "-" ++ kind ++ "-" ++ String.fromInt (writes + 1), writes + 1 )


settle : ((Remote a -> Remote a) -> State) -> Result Api.Failure a -> ( State, Cmd Msg, Out )
settle set result =
    case result of
        Ok value ->
            ( set (\old -> Remote.settle old (Ok value)), Cmd.none, Stay )

        Err error ->
            ( set (\old -> Remote.settle old (Err error.problem)), Cmd.none, outOf error )


outOf : Api.Failure -> Out
outOf error =
    if Remote.kind error.problem == Remote.unauthorized then
        Expired

    else if error.status == 409 && error.code == "conflict" then
        Conflict

    else
        Stay


encode : Int -> String -> Values -> E.Value
encode version waitingOn values =
    E.object
        [ ( "subject", E.string values.subject )
        , ( "status", E.string values.status )
        , ( "waitingOn"
          , -- The form cannot ask whom (the ticket page does); it keeps the current answer, else the customer.
            if values.status == "pending" then
                E.string
                    (if waitingOn == "" then
                        "customer"

                     else
                        waitingOn
                    )

            else
                E.string ""
          )
        , ( "priority", E.string values.priority )
        , ( "queueId", E.int values.queue )
        , ( "assigneeId", Maybe.map E.int values.assignee |> Maybe.withDefault E.null )
        , ( "tags", E.list E.int values.tags )
        , ( "topicId", Maybe.map E.int values.topic |> Maybe.withDefault E.null )
        , ( "version", E.int version )
        ]



-- VIEW


viewEdit : Settings -> State -> Html Msg
viewEdit settings state =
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
            Remote.isFailed state.queues || Remote.isFailed state.users || Remote.isFailed state.tags || Remote.isFailed state.topics
    in
    Card.view [ Card.title (Copy.editTicket l), Card.headingLevel 2 ]
        [ FormLayout.view [ FormLayout.id "ticket-edit-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel (Copy.editTicket l) ]
            [ if failedChoices then
                Alert.view
                    [ Alert.tone Theme.Warning
                    , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.id "ticket-edit-retry", Button.onClick Retry, Button.settings settings ] (Copy.retry l) ]
                    , Alert.settings settings
                    ]
                    (Copy.loadingFailed l)

              else
                Html.text ""
            , Form.summary bound
            , Form.textInput bound f.subject [ TextInput.settings settings ]
            , Layout.grid [ Layout.minColumn 200, Layout.gap 16 ]
                [ Form.select bound f.status (Remote.Loaded (Options.statuses l)) [ Select.settings settings ]
                , Form.select bound f.priority (Remote.Loaded (Options.priorities l)) [ Select.settings settings ]
                , Form.select bound f.queue (Options.queues state.queues) [ Select.onRetry Retry, Select.settings settings ]
                , Form.select bound f.assignee (Options.users state.users) [ Select.clearable, Select.onRetry Retry, Select.settings settings ]
                , Form.select bound f.topic (Options.topics l state.topics) [ Select.onRetry Retry, Select.settings settings ]
                ]
            , Form.multiSelect bound f.tags (Options.tags state.tags) [ MultiSelect.settings settings ]
            , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty state.form)
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                , Layout.spacer
                , Button.view
                    [ Button.primary, Button.submit, Button.id "ticket-edit-save", Button.loading busy, Button.settings settings ]
                    (if busy then
                        Copy.saving l

                     else
                        Copy.saveChanges l
                    )
                ]
            ]
        ]


viewCsat : Settings -> State -> Api.Ticket -> Html Msg
viewCsat settings state ticket =
    let
        l =
            Settings.locale settings

        f =
            csatFields l

        bound =
            Form.bind l CsatMsg (csatForm l) state.csat

        busy =
            Submission.status (Form.submission state.csat) == FormLayout.Submitting

        scores =
            List.map (\n -> Select.option n (String.fromInt n)) [ 1, 2, 3, 4, 5 ]
    in
    Card.view [ Card.title (Copy.csatTitle l), Card.headingLevel 2 ]
        (case ticket.csat of
            Just score ->
                [ Text.paragraph (Copy.csatGiven l score) ]

            Nothing ->
                if ticket.status == "solved" || ticket.status == "closed" then
                    [ FormLayout.view [ FormLayout.id "ticket-csat-form", FormLayout.onSubmit SaveCsat, FormLayout.settings settings, FormLayout.ariaLabel (Copy.csatTitle l) ]
                        [ Form.summary bound
                        , Form.segmented bound f.score scores []
                        , Form.textArea bound f.comment [ TextArea.minRows 2, TextArea.settings settings ]
                        , FormLayout.actions
                            [ Submission.view [ FormLayout.onRetry SaveCsat, FormLayout.settings settings ] (Form.submission state.csat)
                            , Layout.spacer
                            , Button.view [ Button.primary, Button.submit, Button.id "ticket-csat-save", Button.loading busy, Button.settings settings ] (Copy.csatSend l)
                            ]
                        ]
                    ]

                else
                    [ Text.muted (Copy.csatWhenSolved l) ]
        )
