module Notices exposing (Model, Msg, Step, init, remind, start, subscriptions, update, viewBell, viewLive)

{-| What moves while the page is open (N15b, N15c). Every ten seconds, while the tab is shown and the
person has not paused it, `GET api/changes` says which kinds of records changed; `Main` refreshes the
pages that show them. The bell holds the person's notifications.

The reminders of meetings are toasts that stay until they are closed or the meeting is opened. The
server writes a reminder once and marks it read when the meeting is over, so its clock decides what
is still to be shown. A reminder that is closed here is marked read, so it does not come back.

-}

import Api
import Api.Changes as Changes exposing (Changes)
import Api.Notifications as Notifications exposing (Notification)
import Browser.Events
import Context exposing (Context, Out(..))
import Copy.Notice as Copy
import Html exposing (Html)
import Html.Attributes
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.Locale exposing (Locale)
import Klar.NotificationCenter as Center
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Theme as Theme
import Klar.Toast as Toast
import Route
import Set exposing (Set)
import Time


type alias Model =
    { reminded : Set String
    , keys : KlarApi.Keys
    , since : Maybe Int
    , visible : Bool
    , paused : Bool
    , asking : Bool
    , unread : Int
    , items : Remote (List Notification)
    , total : Int
    , shown : Int
    , unreadOnly : Bool
    , bell : Popover.State
    }


type Msg
    = GotReminders (Result Problem Notifications.Answer)
    | OpenReminder Notification
    | Tick
    | Visible Bool
    | TogglePaused
    | GotChanges (Result Problem Changes)
    | GotItems (Result Problem Notifications.Answer)
    | BellMsg Popover.Msg
    | UnreadOnly Bool
    | Open String
    | Read (List String)
    | MarkedRead (KlarApi.Reply Int)
    | LoadMore
    | Retry


{-| What an update asks of the shell besides its own state: `changed` names the kinds of records that
others changed.
-}
type alias Step msg =
    { model : Model, toasts : Toast.State msg, cmd : Cmd Msg, toastCmd : Cmd Toast.Msg, outs : List Out, changed : List String }


{-| The seed of the keys of its writes: no two people who sign in here have the same.
-}
init : String -> Model
init seed =
    { reminded = Set.empty
    , keys = KlarApi.keys (seed ++ "-notices")
    , since = Nothing
    , visible = True
    , paused = False
    , asking = False
    , unread = 0
    , items = Remote.Loading
    , total = 0
    , shown = pageSize
    , unreadOnly = False
    , bell = Popover.init "bell"
    }


pageSize : Int
pageSize =
    20


{-| Somebody signed in: the point the changes are counted from, and the bell. The reminders are asked for
(`remind`) when the person's language and zone are known: a toast keeps the words it was made with.
-}
start : Cmd Msg
start =
    Cmd.batch [ Changes.since Nothing GotChanges, Notifications.latest pageSize GotItems ]


remind : Cmd Msg
remind =
    Notifications.reminders GotReminders


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Browser.Events.onVisibilityChange (\v -> Visible (v == Browser.Events.Visible))
        , if model.paused || not model.visible then
            Sub.none

          else
            Time.every 10000 (\_ -> Tick)
        ]


keyOf : String -> String
keyOf id =
    "reminder-" ++ id


ask : Model -> ( Model, Cmd Msg )
ask model =
    if model.asking || model.paused || not model.visible then
        ( model, Cmd.none )

    else
        ( { model | asking = True }, Changes.since model.since GotChanges )


update : Context -> (Msg -> msg) -> Msg -> Model -> Toast.State msg -> Step msg
update ctx toMsg msg model toasts =
    let
        with ( next, cmd ) =
            { model = next, toasts = toasts, cmd = cmd, toastCmd = Cmd.none, outs = [], changed = [] }

        same =
            with ( model, Cmd.none )
    in
    case msg of
        GotReminders (Ok answer) ->
            let
                due =
                    Set.fromList (List.map .id answer.items)

                left =
                    Set.diff model.reminded due |> Set.foldl (keyOf >> Toast.dismiss) toasts

                ( shown, cmds ) =
                    answer.items
                        |> List.filter (\n -> not (Set.member n.id model.reminded))
                        |> List.foldr
                            (\n ( state, cmd ) -> Toast.push (reminder ctx toMsg n) state |> Tuple.mapSecond (\c -> Cmd.batch [ cmd, c ]))
                            ( left, Cmd.none )
            in
            { same | model = { model | reminded = due }, toasts = shown, toastCmd = cmds }

        GotReminders (Err _) ->
            -- The next poll tries again.
            same

        OpenReminder n ->
            openOne ctx n (with ( model, Cmd.none ))

        Tick ->
            with (ask model)

        Visible visible ->
            -- Back on the tab: ask at once instead of at the next tick.
            with (ask { model | visible = visible })

        TogglePaused ->
            with (ask { model | paused = not model.paused })

        GotChanges (Ok changes) ->
            let
                moved =
                    { model | asking = False, since = Just changes.latest, unread = changes.unread }
            in
            { same
                | model = moved
                , cmd =
                    if model.since /= Nothing && (changes.unread /= model.unread || List.member "event" changes.entities) then
                        Notifications.latest model.shown GotItems

                    else
                        Cmd.none
                , changed =
                    if model.since == Nothing then
                        []

                    else
                        changes.entities
            }

        GotChanges (Err failure) ->
            { same
                | model = { model | asking = False }
                , outs =
                    if KlarApi.sessionEnded failure then
                        [ SessionLost ]

                    else
                        []
            }

        GotItems (Ok answer) ->
            with ( { model | items = Remote.settle model.items (Ok answer.items), unread = answer.unread, total = answer.total }, Cmd.none )

        GotItems (Err failure) ->
            with ( { model | items = Remote.settle model.items (Err failure) }, Cmd.none )

        BellMsg inner ->
            Popover.update inner model.bell
                |> Tuple.mapBoth (\s -> { model | bell = s }) (Cmd.map BellMsg)
                |> with

        UnreadOnly flag ->
            with ( { model | unreadOnly = flag }, Cmd.none )

        Open id ->
            case List.filter (\n -> n.id == id) (Remote.withDefault [] model.items) of
                n :: _ ->
                    let
                        ( bell, cmd ) =
                            Popover.close model.bell
                    in
                    openOne ctx n (with ( { model | bell = bell }, Cmd.map BellMsg cmd ))

                [] ->
                    same

        Read ids ->
            with (markRead ids model)

        MarkedRead reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                step =
                    with
                        ( { model | keys = keys, unread = Result.withDefault model.unread result }
                        , Notifications.latest model.shown GotItems
                        )
            in
            case result of
                Ok _ ->
                    step

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        { step | outs = [ SessionLost ] }

                    else
                        let
                            ( shown, toastCmd ) =
                                Toast.push (notMarked (Context.locale ctx) failure) toasts
                        in
                        { step | toasts = shown, toastCmd = toastCmd }

        LoadMore ->
            with ( { model | shown = model.shown + pageSize }, Notifications.latest (model.shown + pageSize) GotItems )

        Retry ->
            with ( { model | items = Remote.refresh model.items }, Notifications.latest model.shown GotItems )


{-| Marks the notification read and goes to its event; one about the sharing of a calendar has none and
leads to its invitation.
-}
openOne : Context -> Notification -> Step msg -> Step msg
openOne ctx n step =
    let
        ( model, cmd ) =
            if n.unread then
                markRead [ n.id ] step.model

            else
                ( step.model, Cmd.none )

        address =
            if n.eventId == "" || n.calendarId == "" then
                Route.Invitations

            else
                Route.EventDetail
                    { calendarId = n.calendarId
                    , eventId = n.eventId
                    , at =
                        if n.startMs > 0 then
                            Just n.startMs

                        else
                            Nothing
                    }
    in
    { step
        | model = model
        , cmd = Cmd.batch [ step.cmd, cmd ]
        , outs =
            step.outs
                ++ Go (Route.href address)
                :: (if address == Route.Invitations && n.shareId /= "" then
                        [ ShowShare n.shareId ]

                    else
                        []
                   )
    }


markRead : List String -> Model -> ( Model, Cmd Msg )
markRead ids model =
    if List.isEmpty ids then
        ( model, Cmd.none )

    else
        Api.writeAnew (Notifications.markRead (List.take 200 ids)) MarkedRead model.keys
            |> Tuple.mapFirst
                (\keys ->
                    { model
                        | keys = keys
                        , items = Remote.map (List.map (\n -> { n | unread = n.unread && not (List.member n.id ids) })) model.items
                    }
                )


{-| What is not sure and what was refused, with the reason. The inbox is read again, so it shows what the server has.
-}
notMarked : Locale -> Problem -> List (Toast.Attribute msg)
notMarked l failure =
    [ Toast.key "notices-not-changed"
    , Toast.tone Theme.Danger
    , Toast.title (Copy.notChanged l (List.member (Remote.kind failure) [ Remote.network, Remote.timeout ]))
    , Toast.message (Api.message l failure)
    ]


reminder : Context -> (Msg -> msg) -> Notification -> List (Toast.Attribute msg)
reminder ctx toMsg n =
    let
        l =
            Context.locale ctx
    in
    [ Toast.key (keyOf n.id)
    , Toast.sticky
    , Toast.tone Theme.Info
    , Toast.title (Copy.reminderTitle l n.title)
    , Toast.message (Copy.reminderWhen l { time = Format.time ctx.zone (Time.millisToPosix n.startMs), place = n.location })
    , Toast.action (Copy.open l) (toMsg (OpenReminder n))
    , Toast.onDismiss (toMsg (Read [ n.id ]))
    ]


{-| The mark in the top bar: pressed while the pages follow, and the way to stop it.
-}
viewLive : Context -> Model -> Html Msg
viewLive ctx model =
    let
        l =
            Context.locale ctx
    in
    Button.view
        [ Button.id "live-toggle"
        , Button.ghost
        , Button.small
        , Button.settings ctx.settings
        , Button.pressed (not model.paused)
        , Button.htmlAttrs [ Html.Attributes.title (Copy.liveHelp l) ]
        , Button.onClick TogglePaused
        ]
        (if model.paused then
            Copy.paused l

         else
            Copy.live l
        )


viewBell : Context -> Model -> Html Msg
viewBell ctx model =
    let
        l =
            Context.locale ctx

        trigger attrs =
            Indicator.count [ Indicator.id "bell-unread", Indicator.settings ctx.settings ]
                model.unread
                (Button.iconOnly
                    [ Button.ghost
                    , Button.settings ctx.settings
                    , Button.htmlAttrs (attrs ++ [ Html.Attributes.attribute "aria-describedby" "bell-unread" ])
                    ]
                    Icon.bell
                    (Copy.center l)
                )
    in
    Popover.view BellMsg
        [ Popover.customTrigger trigger
        , Popover.title (Copy.center l)
        , Popover.closeButton
        , Popover.width 400
        , Popover.alignEnd
        , Popover.settings ctx.settings
        ]
        model.bell
        (Copy.center l)
        [ Center.view
            (List.filterMap identity
                [ Just (Center.id "bell-center")
                , Just (Center.unreadOnly model.unreadOnly UnreadOnly)
                , Just (Center.unreadCount model.unread)
                , Just (Center.onOpen Open)
                , Just (Center.onRead (\id -> Read [ id ]))
                , Just (Center.onReadAll Read)
                , Just (Center.onRetry Retry)
                , Just (Center.settings ctx.settings)
                , if model.total > model.shown && model.shown < 200 then
                    Just (Center.onLoadMore LoadMore)

                  else
                    Nothing
                ]
            )
            { label = Copy.center l, ids = Ids.string, items = Remote.map (List.map (viewItem ctx)) model.items }
        ]


viewItem : Context -> Notification -> Center.Notification String
viewItem ctx n =
    let
        l =
            Context.locale ctx

        said =
            Copy.sentence l { code = n.code, by = n.by, response = n.response, note = n.note, room = n.room, title = n.title, message = n.message }
    in
    Center.notification
        { id = n.id
        , title =
            if n.title == "" then
                Copy.sentence l { code = n.code, by = n.by, response = n.response, note = "", room = n.room, title = n.title, message = n.message }

            else
                n.title
        , body =
            (if n.title == "" then
                ""

             else
                said
            )
                ++ (if n.startMs > 0 then
                        " " ++ Format.dateTime l ctx.zone (Time.millisToPosix n.startMs)

                    else
                        ""
                   )
        , at = Time.millisToPosix n.atMs
        , unread = n.unread
        }
