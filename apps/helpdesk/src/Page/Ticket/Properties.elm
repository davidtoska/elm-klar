module Page.Ticket.Properties exposing (Msg, Out(..), State, focusTags, init, load, open, overlays, sidebar, update)

{-| The right column of the ticket page (S15): the properties, each saved the moment it
changes (with an Undo toast), the inline conflict alert, the customer, organisation and
rating cards, and the content of the History and Related tabs.

A save is one `PUT /tickets/{id}` with the ticket's `version`. The fields stay open while it is
on its way, so the focus stays where it is and a list of tags can take several: what is chosen
meanwhile goes in the next save, when the answer is here (`settled`). A 409 keeps what the
person chose, asks the page to load the current ticket and offers both choices.

-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Context exposing (Context)
import Copy
import Copy.Properties as Props
import Copy.Session as Copy
import Copy.Topic
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Cascader as Cascader
import Klar.Form as Form
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Options
import Page.Ticket.Facts as Facts
import Page.Ticket.Header as Header
import Page.Ticket.Rating as Rating
import Page.Ticket.Refused as Refused
import Page.Ticket.StatusFlow as StatusFlow
import Page.Ticket.Wanted as Wanted exposing (Fields, Values, Wanted, encode, fields, form, unlessStatusMoved, wantedOf)


type Out
    = Stay
    | Expired
    | Updated Api.Detail
    | Refetch


{-| What the save on its way carries: the fields of the form are compared with it when the
answer comes. `moved` is True when a button of the status flow was pressed; `before` is the ticket
the change was made from.
-}
type alias Sent =
    { wanted : Wanted, followers : List Int, moved : Bool, before : Api.Ticket }


{-| `next` is the status chosen while a save was on its way.
-}
type alias State =
    { form : Form.State ()
    , ticket : Maybe Api.Ticket
    , followers : List Int
    , sent : Maybe Sent
    , next : Maybe String
    , conflict : Maybe Refused.Conflict
    , error : Maybe String
    , cascade : Cascader.State Int
    , toasts : Toast.State Msg
    , rating : Rating.State
    , keys : KlarApi.Keys
    , queues : Remote (List Api.QueueInfo)
    , users : Remote (List Api.User)
    , tags : Remote (List Api.Tag)
    , topics : Remote (List Api.Topic)
    }


type Msg
    = FormMsg Form.Msg
    | CascadeMsg (Cascader.Msg Int)
    | StatusEvent String
    | Saved (Maybe Wanted) Wanted (KlarApi.Reply Api.Detail)
    | FollowersSaved { from : List Int, to : List Int } (KlarApi.Reply Api.Detail)
    | Undo { before : Wanted, mine : Wanted }
    | UndoFollowers { from : List Int, to : List Int }
    | KeepMine
    | TakeTheirs
    | DismissError
    | ToastMsg Toast.Msg
    | RatingMsg Rating.Msg
    | GotQueues (Result Remote.Problem (List Api.QueueInfo))
    | GotUsers (Result Remote.Problem (List Api.User))
    | GotTags (Result Remote.Problem (List Api.Tag))
    | GotTopics (Result Remote.Problem (List Api.Topic))
    | Retry
    | FocusTags
    | Focused


init : KlarApi.Keys -> Locale -> State
init before l =
    let
        ( keys, part ) =
            Api.parts before
    in
    { form = Form.init (form l)
    , ticket = Nothing
    , followers = []
    , sent = Nothing
    , next = Nothing
    , conflict = Nothing
    , error = Nothing
    , cascade = Cascader.init "ticket-topic"
    , toasts = Toast.init "ticket-prop-toasts"
    , rating = Rating.init (part "rate")
    , keys = keys
    , queues = Remote.NotAsked
    , users = Remote.NotAsked
    , tags = Remote.NotAsked
    , topics = Remote.NotAsked
    }


{-| The page of a ticket opens: the choices are requested again. An Undo is of the ticket that was
changed, so it does not follow to another one.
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
        , sent = Nothing
        , next = Nothing
        , toasts = state.toasts |> Toast.dismiss "ticket-prop-undo" |> Toast.dismiss "ticket-follower-undo"
      }
    , Cmd.batch
        [ Api.get l "/api/queues" Api.queue GotQueues
        , Api.get l "/api/users" Api.users GotUsers
        , Api.get l "/api/tags" Api.tags GotTags
        , Api.get l "/api/topics" Api.topics GotTopics
        ]
    )


{-| A ticket arrived (loaded, saved or fetched after a conflict). The form takes its
values, except while a conflict waits for the person's choice or a save is on its way.
-}
load : Locale -> Api.Detail -> State -> ( State, Cmd Msg )
load l detail state =
    let
        ( rating, ratingCmd ) =
            Rating.load detail.ticket state.rating

        base =
            { state
                | ticket = Just detail.ticket
                , followers = List.map .id detail.followers |> List.sort
                , rating = rating
            }

        next =
            if quiet state then
                base

            else
                refill l base
    in
    ( next, Cmd.batch [ Cmd.map RatingMsg ratingCmd, Refused.whenReady Focused state.conflict { before = state.ticket, now = next.ticket } ] )


{-| Put the ticket's own values in the form and the topic in the cascader.
-}
refill : Locale -> State -> State
refill l state =
    case state.ticket of
        Nothing ->
            state

        Just ticket ->
            fill l (wantedOf ticket) state.followers ticket { state | conflict = Nothing }


{-| Put these values in the fields. A field that has its value already is left alone, so an open
list stays open and the focus stays in it. The names of the ticket's own values come with it.
-}
fill : Locale -> Wanted -> List Int -> Api.Ticket -> State -> State
fill l wanted followers ticket state =
    let
        f =
            fields l

        put field same choose value formState =
            if same (Form.get field formState) value then
                formState

            else
                choose field value formState

        option own name field value =
            if value == own then
                name |> Maybe.map2 Select.option value |> Maybe.map (Form.setOption field) |> Maybe.withDefault (Form.set field value)

            else
                Form.set field value

        sameSet a b =
            List.sort a == List.sort b
    in
    syncTopic wanted.topic
        { state
            | form =
                state.form
                    |> put f.priority (==) (option (Just ticket.priority) (Just (Copy.priorityName l ticket.priority))) (Just wanted.priority)
                    |> put f.queue (==) (option (Just ticket.queueId) (Just ticket.queue)) (Just wanted.queue)
                    |> put f.assignee (==) (option ticket.assigneeId ticket.assignee) wanted.assignee
                    |> put f.tags sameSet Form.set wanted.tags
                    |> put f.followers sameSet Form.set followers
                    |> Form.markClean
        }


syncTopic : Maybe Int -> State -> State
syncTopic topic state =
    case ( topic, Remote.toMaybe state.topics ) of
        ( Just id, Just all ) ->
            let
                parent =
                    all |> List.filter (\t -> t.id == id) |> List.head |> Maybe.andThen .parentId
            in
            if chosenTopic state == topic then
                state

            else
                { state | cascade = Cascader.setValue Ids.int (List.filterMap identity [ parent, Just id ]) state.cascade }

        _ ->
            { state | cascade = Cascader.clear state.cascade }


chosenTopic : State -> Maybe Int
chosenTopic state =
    Cascader.value state.cascade |> Maybe.andThen (List.reverse >> List.head)


{-| What the fields say now, on top of a base for the rest.
-}
chosen : Locale -> State -> Wanted -> Wanted
chosen l state base =
    let
        f =
            fields l
    in
    { base
        | priority = Form.get f.priority state.form |> Maybe.withDefault base.priority
        , queue = Form.get f.queue state.form |> Maybe.withDefault base.queue
        , assignee = Form.get f.assignee state.form
        , tags = Form.get f.tags state.form |> List.sort
        , topic =
            case chosenTopic state of
                Nothing ->
                    base.topic

                found ->
                    found
    }


chosenFollowers : Locale -> State -> List Int
chosenFollowers l state =
    Form.get (fields l).followers state.form |> List.sort


{-| The fields the person changed after the save went out keep the person's value, the others
take `base`.
-}
keepLater : Locale -> State -> Sent -> Wanted -> Wanted
keepLater l state sent base =
    Wanted.keepLater { sent = sent.wanted, now = chosen l state sent.wanted } base


{-| A save was answered: the ticket is the server's, and what was chosen meanwhile is saved
now.
-}
settled : Locale -> Api.Detail -> State -> ( State, Cmd Msg )
settled l detail state =
    let
        ticket =
            detail.ticket

        server =
            wantedOf ticket

        ids =
            List.map .id detail.followers |> List.sort

        sent =
            state.sent |> Maybe.withDefault { wanted = server, followers = ids, moved = False, before = ticket }

        kept =
            keepLater l state sent server

        merged =
            case state.next of
                Just status ->
                    { kept | status = status, waitingOn = "" }

                Nothing ->
                    kept

        followers =
            if chosenFollowers l state == sent.followers then
                ids

            else
                chosenFollowers l state

        base =
            fill l merged followers ticket { state | ticket = Just ticket, followers = ids, sent = Nothing, next = Nothing, error = Nothing, conflict = Nothing }

        focus =
            -- The pressed button of the status flow is gone: the flow itself takes the focus.
            if sent.moved then
                toFlow

            else
                Cmd.none

        ( next, cmd, _ ) =
            if merged /= server then
                save l (Just server) merged ticket base

            else if followers /= ids then
                saveFollowers l { from = sent.followers, to = followers } ticket base

            else
                ( base, Cmd.none, Stay )
    in
    ( next, Cmd.batch [ focus, cmd ] )



-- UPDATE


update : Locale -> Msg -> State -> ( State, Cmd Msg, Out )
update l msg state =
    case msg of
        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form

                changed =
                    { state | form = next }

                followers =
                    chosenFollowers l changed
            in
            saveChanges l changed
                |> Maybe.withDefault
                    (case ( state.ticket, quiet state || followers == state.followers ) of
                        ( Just ticket, False ) ->
                            saveFollowers l { from = state.followers, to = followers } ticket changed

                        _ ->
                            ( changed, Cmd.none, Stay )
                    )
                |> withCmd (Cmd.map FormMsg cmd)

        CascadeMsg inner ->
            let
                ( cascade, cmd ) =
                    Cascader.update inner state.cascade

                changed =
                    { state | cascade = cascade }
            in
            saveChanges l changed
                |> Maybe.withDefault ( changed, Cmd.none, Stay )
                |> withCmd (Cmd.map CascadeMsg cmd)

        FocusTags ->
            ( state, Form.focus (fields l).tags |> Cmd.map FormMsg, Stay )

        Focused ->
            ( state, Cmd.none, Stay )

        StatusEvent target ->
            case ( state.ticket, state.sent ) of
                ( Just ticket, Nothing ) ->
                    let
                        base =
                            wantedOf ticket
                    in
                    save l (Just base) { base | status = target, waitingOn = "" } ticket state |> moved

                ( Just _, Just _ ) ->
                    ( { state | next = Just target }, Cmd.none, Stay )

                _ ->
                    ( state, Cmd.none, Stay )

        Saved old wanted reply ->
            case Api.settle reply state of
                ( answered, Ok detail ) ->
                    let
                        ( toasts, toastCmd ) =
                            case old of
                                Just before ->
                                    Toast.push
                                        [ Toast.tone Theme.Success
                                        , Toast.message (Props.saved l)
                                        , Toast.action (Props.undo l) (Undo { before = wantedOf detail.ticket, mine = unlessStatusMoved wanted before })
                                        , Toast.duration 15000
                                        , Toast.key "ticket-prop-undo"
                                        ]
                                        answered.toasts

                                Nothing ->
                                    ( answered.toasts, Cmd.none )

                        ( next, cmd ) =
                            settled l detail { answered | toasts = toasts }
                    in
                    ( next, Cmd.batch [ Cmd.map ToastMsg toastCmd, cmd ], Updated detail )

                ( answered, Err error ) ->
                    failed l error answered

        FollowersSaved { from, to } reply ->
            case Api.settle reply state of
                ( answered, Ok detail ) ->
                    let
                        ( toasts, toastCmd ) =
                            Toast.push
                                [ Toast.tone Theme.Success
                                , Toast.message (Props.followersSaved l)
                                , Toast.action (Props.undo l) (UndoFollowers { from = to, to = from })
                                , Toast.duration 15000
                                , Toast.key "ticket-follower-undo"
                                ]
                                answered.toasts

                        ( next, cmd ) =
                            settled l detail { answered | toasts = toasts }
                    in
                    ( next, Cmd.batch [ Cmd.map ToastMsg toastCmd, cmd ], Updated detail )

                ( answered, Err error ) ->
                    if KlarApi.sessionEnded error then
                        ( answered, Cmd.none, Expired )

                    else
                        ( { answered | sent = Nothing, next = Nothing, error = Just (Api.message l error) }, Refused.showError Focused, Refetch )

        Undo back ->
            case state.ticket of
                Just ticket ->
                    save l Nothing (Wanted.onTop back (wantedOf ticket)) ticket state

                Nothing ->
                    ( state, Cmd.none, Stay )

        UndoFollowers back ->
            case state.ticket of
                Just ticket ->
                    saveFollowers l back ticket state

                Nothing ->
                    ( state, Cmd.none, Stay )

        KeepMine ->
            case ( state.ticket, state.conflict ) of
                ( Just ticket, Just refused ) ->
                    save l Nothing (Refused.onTop ticket refused) ticket { state | conflict = Nothing } |> withCmd toFlow

                _ ->
                    ( state, Cmd.none, Stay )

        TakeTheirs ->
            ( refill l state, toFlow, Stay )

        DismissError ->
            ( { state | error = Nothing }, toFlow, Stay )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner state.toasts
            in
            ( { state | toasts = toasts }, Cmd.map ToastMsg cmd, Stay )

        RatingMsg inner ->
            let
                ( rating, cmd, expired ) =
                    Rating.update l inner state.rating
            in
            ( { state | rating = rating }
            , Cmd.map RatingMsg cmd
            , if expired then
                Expired

              else
                Stay
            )

        GotQueues result ->
            settle (\v -> { state | queues = v state.queues }) result

        GotUsers result ->
            settle (\v -> { state | users = v state.users }) result

        GotTags result ->
            settle (\v -> { state | tags = v state.tags }) result

        GotTopics result ->
            case result of
                Ok _ ->
                    settle (\v -> syncTopic (Maybe.andThen .topicId state.ticket) { state | topics = v state.topics }) result

                Err _ ->
                    settle (\v -> { state | topics = v state.topics }) result

        Retry ->
            let
                ( next, cmd ) =
                    open l state
            in
            ( { next | form = state.form, ticket = state.ticket }, cmd, Stay )


{-| The button that had the focus is gone: the status flow, under the message, takes it.
-}
toFlow : Cmd Msg
toFlow =
    Klar.focus StatusFlow.id Focused


{-| What stops a change from saving now: a conflict waiting for a choice, or a save on its way.
-}
quiet : State -> Bool
quiet state =
    state.sent /= Nothing || state.conflict /= Nothing


{-| Save what the fields say, when it is not what the ticket has and nothing stops it.
-}
saveChanges : Locale -> State -> Maybe ( State, Cmd Msg, Out )
saveChanges l state =
    case ( state.ticket, quiet state ) of
        ( Just ticket, False ) ->
            let
                base =
                    wantedOf ticket

                wanted =
                    chosen l state base
            in
            if wanted == base then
                Nothing

            else
                Just (save l (Just base) wanted ticket state)

        _ ->
            Nothing


moved : ( State, Cmd Msg, Out ) -> ( State, Cmd Msg, Out )
moved ( state, cmd, out ) =
    ( { state | sent = Maybe.map (\sent -> { sent | moved = True }) state.sent }, cmd, out )


withCmd : Cmd Msg -> ( State, Cmd Msg, Out ) -> ( State, Cmd Msg, Out )
withCmd extra ( state, cmd, out ) =
    ( state, Cmd.batch [ extra, cmd ], out )


failed : Locale -> Remote.Problem -> State -> ( State, Cmd Msg, Out )
failed l error state =
    if KlarApi.sessionEnded error then
        ( state, Cmd.none, Expired )

    else if KlarApi.code error == "conflict" then
        let
            refused =
                Maybe.map (\sent -> { wanted = keepLater l state sent sent.wanted |> pressed, before = sent.before }) state.sent

            pressed wanted =
                -- a button of the status flow that was pressed while the save was on its way
                state.next |> Maybe.map (\status -> { wanted | status = status, waitingOn = "" }) |> Maybe.withDefault wanted
        in
        ( { state | sent = Nothing, next = Nothing, conflict = refused }
        , Refused.whenReady Focused refused { before = Nothing, now = state.ticket }
        , Refetch
        )

    else
        -- A refused move says why on the field it concerns: show that sentence.
        ( { state | sent = Nothing, next = Nothing, error = Just (List.head (List.filter (not << String.isEmpty) (Dict.values (KlarApi.fields error))) |> Maybe.withDefault (Api.message l error)) }
        , Refused.showError Focused
        , Refetch
        )


settle : ((Remote a -> Remote a) -> State) -> Result Remote.Problem a -> ( State, Cmd Msg, Out )
settle set result =
    ( set (\old -> Remote.settle old result)
    , Cmd.none
    , case result of
        Err error ->
            if KlarApi.sessionEnded error then
                Expired

            else
                Stay

        Ok _ ->
            Stay
    )


save : Locale -> Maybe Wanted -> Wanted -> Api.Ticket -> State -> ( State, Cmd Msg, Out )
save l old asked ticket state =
    let
        wanted =
            if asked.status == "" then
                { asked | status = ticket.status, waitingOn = ticket.waitingOn }

            else
                asked

        -- An undo asks for something else than the fields say: they follow, or the answer would
        -- take what they said for a later choice (`keepLater`).
        ( shown, cmd ) =
            fill l wanted (chosenFollowers l state) ticket state
                |> Api.write l
                    { method = "PUT", url = "/api/tickets/" ++ String.fromInt ticket.id, body = Just (encode ticket wanted) }
                    Api.detail
                    (Saved old wanted)
    in
    ( { shown | sent = Just { wanted = wanted, followers = chosenFollowers l state, moved = False, before = ticket }, error = Nothing }, cmd, Stay )


{-| `from` is the list the change was made from: a colleague's follower that is not in it stays.
-}
saveFollowers : Locale -> { from : List Int, to : List Int } -> Api.Ticket -> State -> ( State, Cmd Msg, Out )
saveFollowers l list ticket state =
    let
        ( shown, cmd ) =
            fill l (chosen l state (wantedOf ticket)) list.to ticket state
                |> Api.writeAnew l
                    { method = "POST"
                    , url = "/api/tickets/" ++ String.fromInt ticket.id ++ "/followers"
                    , body = Just (E.object [ ( "userIds", E.list E.int list.to ), ( "from", E.list E.int list.from ) ])
                    }
                    Api.detail
                    (FollowersSaved list)
    in
    ( { shown | sent = Just { wanted = chosen l state (wantedOf ticket), followers = list.to, moved = False, before = ticket }, error = Nothing }, cmd, Stay )



-- VIEW


{-| The Undo toast of a change.
-}
overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    [ Toast.view ToastMsg [ Toast.settings settings ] state.toasts ]


{-| The side column: properties, customer, organisation, rating and the plain facts.
`blocked` is the reason the person may not change the ticket, when they may not.
-}
sidebar : Context -> State -> Api.Detail -> Html Msg
sidebar context state detail =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        blocked =
            Header.blockedReason detail

        fixed =
            Header.refusal "assign" detail

        ticket =
            detail.ticket

        customer =
            detail.customer

        locked =
            blocked /= Nothing

        me =
            { me = context.user.id, others = context.can "ticket.assignAny" }

        assignable =
            Options.assignees me (Form.get f.queue state.form) state.users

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
                , case ( state.conflict, Refused.isReady state.conflict state.ticket ) of
                    ( Just refused, True ) ->
                        Refused.conflict settings { keep = KeepMine, theirs = TakeTheirs } refused ticket

                    _ ->
                        Html.text ""
                , case state.error of
                    Just text ->
                        Refused.error settings DismissError text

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
                , StatusFlow.view settings StatusEvent locked ticket.status
                , Form.select bound f.priority (Remote.Loaded (Options.priorities l)) [ Select.disabled locked, Select.settings settings ]
                , Form.select bound f.queue (Options.queues state.queues) [ Select.disabled locked, Select.onRetry Retry, Select.settings settings ]
                , Form.select bound
                    f.assignee
                    assignable
                    ([ Select.disabled (locked || fixed /= Nothing), Select.clearable, Select.onRetry Retry, Select.settings settings ]
                        ++ (case ( blocked, fixed ) of
                                ( Nothing, Just reason ) ->
                                    [ Select.hint reason ]

                                _ ->
                                    []
                           )
                    )
                , Cascader.view CascadeMsg
                    [ Cascader.label (Copy.Topic.reason l)
                    , Cascader.remote (Remote.map (Options.topicNodes l ticket.topicId) state.topics)
                    , Cascader.disabled locked
                    , Cascader.settings settings
                    ]
                    state.cascade
                , Form.multiSelect bound f.tags (Options.tags state.tags) [ MultiSelect.disabled locked, MultiSelect.settings settings ]
                , Form.multiSelect bound f.followers (Options.followers state.followers state.users) [ MultiSelect.disabled locked, MultiSelect.settings settings ]
                ]
            ]
        , Facts.details settings ticket
        , Facts.customer settings customer
        , Facts.organisation settings customer
        , Rating.view settings (blocked == Nothing) state.rating ticket |> Html.map RatingMsg
        ]


{-| The key `l`: the focus goes to the tags field.
-}
focusTags : Msg
focusTags =
    FocusTags
