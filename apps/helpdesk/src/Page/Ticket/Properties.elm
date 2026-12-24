module Page.Ticket.Properties exposing (Msg, Out(..), State, focusTags, init, load, open, overlays, sidebar, update)

{-| The right column of the ticket page (S15): the properties, each saved the moment it
changes (with an Undo toast), the inline conflict alert, the customer, organisation and
rating cards, and the content of the History and Related tabs.

A save is one `PUT /tickets/{id}` with the ticket's `version`. A 409 keeps what the
person chose, asks the page to load the current ticket and offers both choices.

-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Copy
import Copy.Properties as Props
import Copy.Session as Copy
import Copy.Topic
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Cascader as Cascader
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Picking as Picking
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.ShowMore as ShowMore
import Klar.StateMachine as Machine
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Options
import Page.Ticket.Facts as Facts


type Out
    = Stay
    | Expired
    | Updated Api.Detail
    | Refetch


{-| What a save asks for: the fields a person can change on the page.
-}
type alias Wanted =
    { status : String
    , waitingOn : String
    , priority : String
    , queue : Int
    , assignee : Maybe Int
    , tags : List Int
    , topic : Maybe Int
    }


type alias Fields =
    { priority : Form.Field (Maybe String)
    , queue : Form.Field (Maybe Int)
    , assignee : Form.Field (Maybe Int)
    , tags : Form.Field (List Int)
    , followers : Form.Field (List Int)
    }


type alias Values =
    { priority : String
    , queue : Int
    , assignee : Maybe Int
    , tags : List Int
    , followers : List Int
    }


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "ticket-props" Fields Values
        |> Spec.with (Spec.choice Ids.string (Copy.priority l) |> Spec.required |> Spec.serverKey "priority")
        |> Spec.with (Spec.choice Ids.int (Copy.queue l) |> Spec.required |> Spec.serverKey "queueId")
        |> Spec.with (Spec.choice Ids.int (Copy.assigneeLabel l) |> Spec.serverKey "assigneeId")
        |> Spec.with (Spec.choices Ids.int (Copy.tags l) |> Spec.serverKey "tags")
        |> Spec.with (Spec.choices Ids.int (Props.followers l) |> Spec.serverKey "userIds")
        |> Spec.build


fields : Locale -> Fields
fields l =
    Form.fields (form l)


type alias State =
    { form : Form.State ()
    , ticket : Maybe Api.Ticket
    , followers : List Int
    , busy : Bool
    , conflict : Maybe Wanted
    , error : Maybe String
    , cascade : Cascader.State Int
    , toasts : Toast.State Msg
    , rating : ShowMore.State
    , writes : Int
    , queues : Remote (List Api.QueueInfo)
    , users : Remote (List Api.User)
    , tags : Remote (List Api.Tag)
    , topics : Remote (List Api.Topic)
    }


type Msg
    = FormMsg Form.Msg
    | CascadeMsg (Cascader.Msg Int)
    | StatusEvent String
    | Saved (Maybe Wanted) Wanted (Result Api.Failure Api.Detail)
    | FollowersSaved (List Int) (Result Api.Failure Api.Detail)
    | Undo Wanted
    | UndoFollowers (List Int)
    | KeepMine
    | TakeTheirs
    | DismissError
    | ToastMsg Toast.Msg
    | RatingMsg ShowMore.Msg
    | GotQueues (Result Api.Failure (List Api.QueueInfo))
    | GotUsers (Result Api.Failure (List Api.User))
    | GotTags (Result Api.Failure (List Api.Tag))
    | GotTopics (Result Api.Failure (List Api.Topic))
    | Retry
    | FocusTags


init : Locale -> State
init l =
    { form = Form.init (form l)
    , ticket = Nothing
    , followers = []
    , busy = False
    , conflict = Nothing
    , error = Nothing
    , cascade = Cascader.init "ticket-topic"
    , toasts = Toast.init "ticket-prop-toasts"
    , rating = ShowMore.init "ticket-rating-comment"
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
        , ticket = Nothing
        , conflict = Nothing
        , error = Nothing
        , busy = False
      }
    , Cmd.batch
        [ Api.get l "/api/queues" Api.queue GotQueues
        , Api.get l "/api/users" Api.users GotUsers
        , Api.get l "/api/tags" Api.tags GotTags
        , Api.get l "/api/topics" Api.topics GotTopics
        ]
    )


wantedOf : Api.Ticket -> Wanted
wantedOf ticket =
    { status = ticket.status
    , waitingOn = ticket.waitingOn
    , priority = ticket.priority
    , queue = ticket.queueId
    , assignee = ticket.assigneeId
    , tags = List.map .id ticket.tags |> List.sort
    , topic = ticket.topicId
    }


{-| A ticket arrived (loaded, saved or fetched after a conflict). The form takes its
values, except while a conflict waits for the person's choice.
-}
load : Locale -> Api.Detail -> State -> ( State, Cmd Msg )
load l detail state =
    let
        base =
            { state
                | ticket = Just detail.ticket
                , followers = List.map .id detail.followers |> List.sort
                , busy = False
                , rating = state.rating
            }

        next =
            case state.conflict of
                Just _ ->
                    base

                Nothing ->
                    refill l base
    in
    ( next, Cmd.map RatingMsg (ShowMore.measure state.rating) )


{-| Put the ticket's own values in the form and the topic in the cascader.
-}
refill : Locale -> State -> State
refill l state =
    case state.ticket of
        Nothing ->
            state

        Just ticket ->
            let
                f =
                    fields l

                filled =
                    Form.init (form l)
                        |> Form.setOption f.priority (Select.option ticket.priority (Copy.priorityName l ticket.priority))
                        |> Form.setOption f.queue (Select.option ticket.queueId ticket.queue)
                        |> setAssignee f ticket
                        |> Form.set f.tags (List.map .id ticket.tags)
                        |> Form.set f.followers state.followers
                        |> Form.markClean
            in
            syncTopic { state | form = filled, conflict = Nothing }


setAssignee : Fields -> Api.Ticket -> Form.State () -> Form.State ()
setAssignee f ticket formState =
    case ( ticket.assigneeId, ticket.assignee ) of
        ( Just id, Just name ) ->
            Form.setOption f.assignee (Select.option id name) formState

        _ ->
            formState


syncTopic : State -> State
syncTopic state =
    case ( Maybe.andThen .topicId state.ticket, Remote.toMaybe state.topics ) of
        ( Just id, Just all ) ->
            let
                parent =
                    all |> List.filter (\t -> t.id == id) |> List.head |> Maybe.andThen .parentId
            in
            { state | cascade = Cascader.setValue Ids.int (List.filterMap identity [ parent, Just id ]) state.cascade }

        _ ->
            { state | cascade = Cascader.clear state.cascade }



-- UPDATE


{-| `seed` starts the Idempotency-Key of every write; each write adds its own number.
-}
update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    case msg of
        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form

                changed =
                    { state | form = next }

                mapped =
                    Cmd.map FormMsg cmd

                f =
                    fields l
            in
            case ( state.ticket, quiet state ) of
                ( Just ticket, Nothing ) ->
                    let
                        base =
                            wantedOf ticket

                        wanted =
                            { base
                                | priority = Form.get f.priority next |> Maybe.withDefault base.priority
                                , queue = Form.get f.queue next |> Maybe.withDefault base.queue
                                , assignee = Form.get f.assignee next
                                , tags = Form.get f.tags next |> List.sort
                            }

                        followers =
                            Form.get f.followers next |> List.sort
                    in
                    if wanted /= base then
                        save l seed (Just base) wanted ticket changed |> withCmd mapped

                    else if followers /= state.followers then
                        saveFollowers l seed followers ticket.id changed |> withCmd mapped

                    else
                        ( changed, mapped, Stay )

                _ ->
                    ( changed, mapped, Stay )

        CascadeMsg inner ->
            let
                ( cascade, cmd ) =
                    Cascader.update inner state.cascade

                changed =
                    { state | cascade = cascade }

                mapped =
                    Cmd.map CascadeMsg cmd

                chosen =
                    Cascader.value cascade |> Maybe.andThen (List.reverse >> List.head)
            in
            case ( state.ticket, quiet state ) of
                ( Just ticket, Nothing ) ->
                    if chosen /= Nothing && chosen /= ticket.topicId then
                        let
                            base =
                                wantedOf ticket
                        in
                        save l seed (Just base) { base | topic = chosen } ticket changed |> withCmd mapped

                    else
                        ( changed, mapped, Stay )

                _ ->
                    ( changed, mapped, Stay )

        FocusTags ->
            ( state, Form.focus (fields l).tags |> Cmd.map FormMsg, Stay )

        StatusEvent target ->
            case state.ticket of
                Just ticket ->
                    let
                        base =
                            wantedOf ticket
                    in
                    save l seed (Just base) { base | status = target, waitingOn = "" } ticket state

                Nothing ->
                    ( state, Cmd.none, Stay )

        Saved old wanted (Ok detail) ->
            let
                ( toasts, toastCmd ) =
                    case old of
                        Just before ->
                            Toast.push
                                [ Toast.tone Theme.Success
                                , Toast.message (Props.saved l)
                                , Toast.action (Props.undo l) (Undo (unlessStatusMoved wanted before))
                                , Toast.duration 15000
                                , Toast.key "ticket-prop-undo"
                                ]
                                state.toasts

                        Nothing ->
                            ( state.toasts, Cmd.none )
            in
            ( { state | busy = False, error = Nothing, conflict = Nothing, toasts = toasts }, Cmd.map ToastMsg toastCmd, Updated detail )

        Saved old wanted (Err error) ->
            failed (Maybe.map (keepOwnStatus wanted) old |> Maybe.withDefault wanted) error state

        FollowersSaved old (Ok detail) ->
            let
                ( toasts, toastCmd ) =
                    Toast.push
                        [ Toast.tone Theme.Success
                        , Toast.message (Props.followersSaved l)
                        , Toast.action (Props.undo l) (UndoFollowers old)
                        , Toast.duration 15000
                        , Toast.key "ticket-follower-undo"
                        ]
                        state.toasts
            in
            ( { state | busy = False, error = Nothing, toasts = toasts }, Cmd.map ToastMsg toastCmd, Updated detail )

        FollowersSaved _ (Err error) ->
            if Remote.kind error.problem == Remote.unauthorized then
                ( state, Cmd.none, Expired )

            else
                ( { state | busy = False, error = Just error.message }, Cmd.none, Refetch )

        Undo wanted ->
            case state.ticket of
                Just ticket ->
                    save l seed Nothing wanted ticket state

                Nothing ->
                    ( state, Cmd.none, Stay )

        UndoFollowers old ->
            case state.ticket of
                Just ticket ->
                    saveFollowers l seed old ticket.id state

                Nothing ->
                    ( state, Cmd.none, Stay )

        KeepMine ->
            case ( state.ticket, state.conflict ) of
                ( Just ticket, Just wanted ) ->
                    save l seed Nothing wanted ticket { state | conflict = Nothing }

                _ ->
                    ( state, Cmd.none, Stay )

        TakeTheirs ->
            ( refill l state, Cmd.none, Stay )

        DismissError ->
            ( { state | error = Nothing }, Cmd.none, Stay )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner state.toasts
            in
            ( { state | toasts = toasts }, Cmd.map ToastMsg cmd, Stay )

        RatingMsg inner ->
            let
                ( rating, cmd ) =
                    ShowMore.update inner state.rating
            in
            ( { state | rating = rating }, Cmd.map RatingMsg cmd, Stay )

        GotQueues result ->
            settle (\v -> { state | queues = v state.queues }) result

        GotUsers result ->
            settle (\v -> { state | users = v state.users }) result

        GotTags result ->
            settle (\v -> { state | tags = v state.tags }) result

        GotTopics result ->
            case result of
                Ok _ ->
                    settle (\v -> syncTopic { state | topics = v state.topics }) result

                Err _ ->
                    settle (\v -> { state | topics = v state.topics }) result

        Retry ->
            let
                ( next, cmd ) =
                    open l state
            in
            ( { next | form = state.form, ticket = state.ticket }, cmd, Stay )


{-| A change that did not move the status must not carry the old status back later: the
server may have opened a new ticket meanwhile. An empty status means "the ticket's own".
-}
unlessStatusMoved : Wanted -> Wanted -> Wanted
unlessStatusMoved wanted before =
    if wanted.status == before.status then
        { before | status = "", waitingOn = "" }

    else
        before


{-| The change as asked, without a status the person did not move.
-}
keepOwnStatus : Wanted -> Wanted -> Wanted
keepOwnStatus wanted before =
    if wanted.status == before.status then
        { wanted | status = "", waitingOn = "" }

    else
        wanted


{-| What stops a change from saving: a conflict waiting for a choice, or a save on its way
(the select sends more than one message for one choice).
-}
quiet : State -> Maybe ()
quiet state =
    if state.busy then
        Just ()

    else
        Maybe.map (\_ -> ()) state.conflict


withCmd : Cmd Msg -> ( State, Cmd Msg, Out ) -> ( State, Cmd Msg, Out )
withCmd extra ( state, cmd, out ) =
    ( state, Cmd.batch [ extra, cmd ], out )


failed : Wanted -> Api.Failure -> State -> ( State, Cmd Msg, Out )
failed wanted error state =
    if Remote.kind error.problem == Remote.unauthorized then
        ( state, Cmd.none, Expired )

    else if error.status == 409 && error.code == "conflict" then
        ( { state | busy = False, conflict = Just wanted }, Cmd.none, Refetch )

    else
        -- A refused move says why on the field it concerns: show that sentence.
        ( { state | busy = False, error = Just (List.head (List.filter (not << String.isEmpty) (List.map Tuple.second (dictPairs error))) |> Maybe.withDefault error.message) }
        , Cmd.none
        , Refetch
        )


dictPairs : Api.Failure -> List ( String, String )
dictPairs error =
    Dict.toList error.fields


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

    else
        Stay


save : Locale -> String -> Maybe Wanted -> Wanted -> Api.Ticket -> State -> ( State, Cmd Msg, Out )
save l seed old asked ticket state =
    let
        wanted =
            if asked.status == "" then
                { asked | status = ticket.status, waitingOn = ticket.waitingOn }

            else
                asked

        key =
            seed ++ "-p" ++ String.fromInt (state.writes + 1)
    in
    ( { state | busy = True, error = Nothing, writes = state.writes + 1 }
    , Api.write l "PUT" key ("/api/tickets/" ++ String.fromInt ticket.id) (encode ticket wanted) Api.detail (Saved old wanted)
    , Stay
    )


saveFollowers : Locale -> String -> List Int -> Int -> State -> ( State, Cmd Msg, Out )
saveFollowers l seed ids ticketId state =
    let
        key =
            seed ++ "-p" ++ String.fromInt (state.writes + 1)
    in
    ( { state | busy = True, error = Nothing, writes = state.writes + 1 }
    , Api.write l "POST" key ("/api/tickets/" ++ String.fromInt ticketId ++ "/followers") (E.object [ ( "userIds", E.list E.int ids ) ]) Api.detail (FollowersSaved state.followers)
    , Stay
    )


encode : Api.Ticket -> Wanted -> E.Value
encode ticket wanted =
    E.object
        [ ( "subject", E.string ticket.subject )
        , ( "status", E.string wanted.status )
        , ( "waitingOn"
          , if wanted.status == "pending" then
                E.string
                    (if wanted.waitingOn == "" then
                        "customer"

                     else
                        wanted.waitingOn
                    )

            else
                E.string ""
          )
        , ( "priority", E.string wanted.priority )
        , ( "queueId", E.int wanted.queue )
        , ( "assigneeId", Maybe.map E.int wanted.assignee |> Maybe.withDefault E.null )
        , ( "tags", E.list E.int wanted.tags )
        , ( "topicId", Maybe.map E.int wanted.topic |> Maybe.withDefault E.null )
        , ( "version", E.int ticket.version )
        ]



-- VIEW


{-| The Undo toast of a change.
-}
overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    [ Toast.view ToastMsg [ Toast.settings settings ] state.toasts ]


type Event
    = Move String


statusMachine : Locale -> String -> Machine.Machine String Event
statusMachine l current =
    let
        state id =
            { id = id, label = Copy.statusName l id, terminal = id == "closed" }

        move from to =
            { from = from, to = to, event = Move to, label = Props.moveTo l from to }
    in
    { states = List.map state [ "new", "open", "pending", "solved", "closed" ]
    , transitions =
        [ move "new" "open"
        , move "open" "pending"
        , move "open" "solved"
        , move "pending" "open"
        , move "pending" "solved"
        , move "solved" "open"
        , move "solved" "closed"
        ]
    , current = current
    }


{-| The side column: properties, customer, organisation, rating and the plain facts.
`blocked` is the reason the person may not change the ticket, when they may not.
-}
sidebar : Settings -> Maybe String -> State -> Api.Detail -> Html Msg
sidebar settings blocked state detail =
    let
        l =
            Settings.locale settings

        ticket =
            detail.ticket

        customer =
            detail.customer

        locked =
            blocked /= Nothing || state.busy

        f =
            fields l

        bound =
            Form.bind l FormMsg (form l) state.form

        failedChoices =
            Remote.isFailed state.queues || Remote.isFailed state.users || Remote.isFailed state.tags || Remote.isFailed state.topics
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view [ Card.title (Props.properties l), Card.headingLevel 2 ]
            [ Layout.stack [ Layout.gap 3, Layout.id "ticket-properties" ]
                [ case blocked of
                    Just reason ->
                        Alert.view [ Alert.tone Theme.Info, Alert.id "ticket-blocked", Alert.settings settings ] reason

                    Nothing ->
                        Html.text ""
                , case state.conflict of
                    Just _ ->
                        Alert.view
                            [ Alert.tone Theme.Warning
                            , Alert.id "ticket-conflict"
                            , Alert.actions
                                [ Button.view [ Button.primary, Button.small, Button.id "conflict-keep", Button.onClick KeepMine, Button.settings settings ] (Props.keepMine l)
                                , Button.view [ Button.secondary, Button.small, Button.id "conflict-theirs", Button.onClick TakeTheirs, Button.settings settings ] (Props.takeTheirs l)
                                ]
                            , Alert.settings settings
                            ]
                            (Props.conflictTitle l)

                    Nothing ->
                        Html.text ""
                , case state.error of
                    Just text ->
                        Alert.view [ Alert.tone Theme.Danger, Alert.id "ticket-prop-error", Alert.onDismiss DismissError, Alert.settings settings ] text

                    Nothing ->
                        Html.text ""
                , if failedChoices then
                    Alert.view
                        [ Alert.tone Theme.Warning
                        , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.id "ticket-props-retry", Button.onClick Retry, Button.settings settings ] (Copy.retry l) ]
                        , Alert.settings settings
                        ]
                        (Copy.loadingFailed l)

                  else
                    Html.text ""
                , Machine.view
                    ([ Machine.id "ticket-status", Machine.settings settings ]
                        ++ (if locked then
                                []

                            else
                                [ Machine.onTransition (\(Move to) -> StatusEvent to) ]
                           )
                    )
                    (statusMachine l ticket.status)
                , Form.select bound f.priority (Remote.Loaded (Options.priorities l)) [ Select.disabled locked, Select.settings settings ]
                , Form.select bound f.queue (Options.queues state.queues) [ Select.disabled locked, Select.onRetry Retry, Select.settings settings ]
                , Form.select bound f.assignee (Options.users state.users) [ Select.disabled locked, Select.clearable, Select.onRetry Retry, Select.settings settings ]
                , Cascader.view CascadeMsg
                    [ Cascader.label (Copy.Topic.reason l)
                    , Cascader.remote (Remote.map (topicNodes l) state.topics)
                    , Cascader.disabled locked
                    , Cascader.settings settings
                    ]
                    state.cascade
                , Form.multiSelect bound f.tags (Options.tags state.tags) [ MultiSelect.disabled locked, MultiSelect.settings settings ]
                , Form.multiSelect bound f.followers (Options.users state.users) [ MultiSelect.disabled locked, MultiSelect.settings settings ]
                ]
            ]
        , Facts.details settings ticket
        , Facts.customer settings customer
        , Facts.organisation settings customer
        , Card.view [ Card.title (Props.rating l), Card.headingLevel 2, Card.id "ticket-rating" ]
            (case ticket.csat of
                Just score ->
                    Text.paragraph (Props.ratingGiven l score)
                        :: (if String.isEmpty ticket.csatComment then
                                []

                            else
                                [ ShowMore.view RatingMsg [ ShowMore.lines 3, ShowMore.settings settings ] state.rating [ Text.paragraph ticket.csatComment ] ]
                           )

                Nothing ->
                    [ Text.muted (Props.noRating l) ]
            )
        ]


topicNodes : Locale -> List Api.Topic -> List (Picking.Node Int)
topicNodes l all =
    all
        |> List.filter (\t -> t.parentId == Nothing)
        |> List.map
            (\area ->
                Picking.branch Ids.int
                    area.id
                    (Copy.Topic.name l area)
                    (all
                        |> List.filter (\t -> t.parentId == Just area.id)
                        |> List.map (\t -> Picking.leaf Ids.int t.id (Copy.Topic.name l t))
                    )
            )


{-| `l`: the focus goes to the tags field.
-}
focusTags : Msg
focusTags =
    FocusTags
