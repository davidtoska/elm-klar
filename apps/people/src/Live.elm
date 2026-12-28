module Live exposing (Model, Msg(..), init, start, subscriptions, unread, update, view)

{-| The shell's live part (COMMON 1.17): every 10 seconds, while the tab is visible and
Live is not paused, the client asks `/api/changes` what happened since the audit id it
last saw. A page that shows a named entity asks again and keeps what it shows meanwhile
(`Pages.refresh`). The same answer carries the person's unread count, so the bell needs no
poll of its own; its panel, `NotificationCenter` in a `Popover`, loads the inbox
(`Klar.Api.inbox`) when it opens, and again when a poll says something else than it shows.
-}

import Api
import Api.Notifications as Feed
import Browser.Events
import Context exposing (Out(..))
import Copy.Live as Copy
import Html exposing (Html)
import Html.Attributes
import Klar.Alert as Alert
import Klar.Api as KlarApi exposing (Inbox, Notification)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.Locale exposing (Locale)
import Klar.NotificationCenter as Center
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Route exposing (Route)
import Time
import Transport
import Ui


{-| `polled` and `newest` are what the last poll said of the bell. `inboxAsked` counts the
questions about the inbox that are on their way, and `inboxPassed` says that an answer was
passed over (see `answered`). `markFailed` is why the latest mark or dismissal did not go through.
-}
type alias Model =
    { since : Maybe Int
    , paused : Bool
    , visible : Bool
    , asking : Bool
    , polled : Int
    , newest : Int
    , popover : Popover.State
    , inbox : Remote Inbox
    , inboxAsked : Int
    , inboxPassed : Bool
    , markFailed : Maybe Remote.Problem
    , onlyUnread : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = Tick Time.Posix
    | GotFeed (Result Remote.Problem Feed.Feed)
    | Visibility Browser.Events.Visibility
    | TogglePause
    | PopoverMsg Popover.Msg
    | GotInbox (Result Remote.Problem Inbox)
    | Marked (KlarApi.Reply Inbox)
    | OnlyUnread Bool
    | Open Notification
    | MarkRead (List Int)
    | Dismiss Int
    | Reload


init : KlarApi.Keys -> Model
init keys =
    { since = Nothing
    , paused = False
    , visible = True
    , asking = False
    , polled = 0
    , newest = 0
    , popover = Popover.init "bell"
    , inbox = Remote.NotAsked
    , inboxAsked = 0
    , inboxPassed = False
    , markFailed = Nothing
    , onlyUnread = False
    , keys = keys
    }


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Browser.Events.onVisibilityChange Visibility
        , if model.paused || not model.visible then
            Sub.none

          else
            Time.every 10000 Tick
        ]


{-| The first question after a sign-in (also a switch of demo user): it only brings the newest id
and the bell's count.
-}
start : Locale -> Model -> ( Model, Cmd Msg )
start =
    poll


{-| One question to /api/changes; none while another is on its way.
-}
poll : Locale -> Model -> ( Model, Cmd Msg )
poll locale model =
    if model.asking then
        ( model, Cmd.none )

    else
        ( { model | asking = True }
        , Api.get locale
            (case model.since of
                Just id ->
                    "/api/changes?since=" ++ String.fromInt id

                Nothing ->
                    "/api/changes"
            )
            Feed.feedDecoder
            GotFeed
        )


{-| The number on the bell: the inbox's own, or the last poll's before the inbox has come.
-}
unread : Model -> Int
unread model =
    Remote.toMaybe model.inbox |> Maybe.map .unread |> Maybe.withDefault model.polled


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        Tick _ ->
            poll locale model |> quiet

        GotFeed (Err problem) ->
            ( { model | asking = False }, Cmd.none, endOf (Err problem) )

        GotFeed (Ok feed) ->
            let
                changed =
                    case model.since of
                        Just old ->
                            if feed.latest > old then
                                feed.entities

                            else
                                []

                        Nothing ->
                            []

                named =
                    if model.since /= Nothing && feed.newest /= model.newest then
                        "notification" :: changed

                    else
                        changed

                ( next, cmd ) =
                    syncInbox locale { model | asking = False, since = Just feed.latest, polled = feed.unread, newest = feed.newest }
            in
            ( next, cmd, refreshOf named )

        Visibility visibility ->
            let
                visible =
                    visibility == Browser.Events.Visible

                next =
                    { model | visible = visible }
            in
            if visible && not model.paused then
                -- back on the tab: catch up at once
                poll locale next |> quiet

            else
                quiet ( next, Cmd.none )

        TogglePause ->
            quiet ( { model | paused = not model.paused }, Cmd.none )

        PopoverMsg inner ->
            let
                ( popover, cmd ) =
                    Popover.update inner model.popover

                ( next, load ) =
                    if Popover.isOpen popover && not (Popover.isOpen model.popover) then
                        loadInbox locale { model | popover = popover }

                    else
                        ( { model | popover = popover }, Cmd.none )
            in
            quiet ( next, Cmd.batch [ Cmd.map PopoverMsg cmd, load ] )

        GotInbox result ->
            gotInbox locale result model

        Marked reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok _ ->
                    gotInbox locale result { model | keys = keys }

                Err problem ->
                    -- no failed read: the inbox stays as it was
                    answered locale result identity { model | keys = keys, markFailed = Just problem }

        Reload ->
            loadInbox locale model |> quiet

        OnlyUnread flag ->
            quiet ( { model | onlyUnread = flag }, Cmd.none )

        Open notice ->
            let
                ( popover, closeCmd ) =
                    Popover.close model.popover

                ( next, cmd ) =
                    if notice.unread then
                        mark locale (KlarApi.markRead [ notice.id ]) { model | popover = popover }

                    else
                        ( { model | popover = popover }, Cmd.none )
            in
            ( next
            , Cmd.batch [ Cmd.map PopoverMsg closeCmd, cmd ]
            , destination notice |> Maybe.map (\route -> [ Go route ]) |> Maybe.withDefault []
            )

        MarkRead [] ->
            quiet ( model, Cmd.none )

        MarkRead ids ->
            mark locale (KlarApi.markRead ids) model |> quiet

        Dismiss id ->
            mark locale (KlarApi.dismiss [ id ]) model |> quiet


quiet : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
quiet ( model, cmd ) =
    ( model, cmd, [] )


endOf : Result Remote.Problem a -> List Out
endOf result =
    if Ui.expired result then
        [ SessionEnded ]

    else
        []



-- The inbox


{-| What a poll says is compared with what the inbox shows: something marked or dismissed in another
window changes the numbers without any newer notice. Nothing is asked before the panel has been
opened, nor while an answer is on its way.
-}
syncInbox : Locale -> Model -> ( Model, Cmd Msg )
syncInbox locale model =
    case Remote.toMaybe model.inbox of
        Just shown ->
            if model.inboxAsked == 0 && ( model.polled, model.newest ) /= ( shown.unread, newestIn shown ) then
                loadInbox locale model

            else
                ( model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


newestIn : Inbox -> Int
newestIn shown =
    List.head shown.items |> Maybe.map .id |> Maybe.withDefault 0


loadInbox : Locale -> Model -> ( Model, Cmd Msg )
loadInbox locale model =
    ( { model | inbox = Remote.refresh model.inbox, inboxAsked = model.inboxAsked + 1 }
    , Transport.send locale KlarApi.inbox GotInbox
    )


{-| Marks some of the notices as read, or dismisses them. The answer is the whole inbox.
-}
mark : Locale -> (KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply Inbox) )) -> Model -> ( Model, Cmd Msg )
mark locale how model =
    let
        ( keys, request ) =
            how model.keys
    in
    ( { model | keys = keys, inboxAsked = model.inboxAsked + 1, markFailed = Nothing }
    , Transport.send locale request Marked
    )


{-| An inbox that was read shows what became of a mark whose answer was lost.
-}
gotInbox : Locale -> Result Remote.Problem Inbox -> Model -> ( Model, Cmd Msg, List Out )
gotInbox locale result =
    answered locale
        result
        (\model ->
            { model
                | inbox = Remote.settle model.inbox result
                , markFailed =
                    case ( result, Maybe.map isLost model.markFailed ) of
                        ( Ok _, Just True ) ->
                            Nothing

                        _ ->
                            model.markFailed
            }
        )


{-| The answer never came, so the mark may have gone through.
-}
isLost : Remote.Problem -> Bool
isLost problem =
    List.member (Remote.kind problem) [ Remote.network, Remote.timeout ]


{-| Nothing says which of two answers the server gave last, and an older one would bring a dismissed
notice back. So an answer that comes while another is awaited is passed over, and the inbox is asked
for once more at the end.
-}
answered : Locale -> Result Remote.Problem Inbox -> (Model -> Model) -> Model -> ( Model, Cmd Msg, List Out )
answered locale result change model =
    let
        out =
            endOf result
    in
    if model.inboxAsked > 1 then
        ( { model | inboxAsked = model.inboxAsked - 1, inboxPassed = True }, Cmd.none, out )

    else if model.inboxPassed && List.isEmpty out then
        loadInbox locale { model | inboxAsked = 0, inboxPassed = False } |> quiet

    else
        ( change { model | inboxAsked = 0, inboxPassed = False }, Cmd.none, out )


{-| The page a notification is about, when it has one.
-}
destination : Notification -> Maybe Route
destination notice =
    case notice.entity of
        "leave" ->
            Just (Route.LeaveRequest notice.entityId)

        "document" ->
            Just (Route.EmployeeDocuments notice.entityId)

        "employee" ->
            Just (Route.Employee notice.entityId)

        "payround" ->
            Just (Route.PayRound (Just notice.entityId))

        "inbox" ->
            Just Route.Inbox

        _ ->
            Nothing



-- View


{-| The Live mark (a toggle that pauses the polling) and the bell with its panel.
-}
view : (Msg -> msg) -> Settings -> Model -> List (Html msg)
view toMsg settings model =
    List.map (Html.map toMsg) (parts settings model)


parts : Settings -> Model -> List (Html Msg)
parts settings model =
    [ Button.iconOnly
        [ Button.ghost
        , Button.small
        , Button.id "live-toggle"
        , Button.settings settings
        , Button.pressed (not model.paused)
        , Button.onClick TogglePause
        ]
        (if model.paused then
            Icon.pause

         else
            Icon.circle
        )
        (Copy.liveOn (Settings.locale settings))
    , bell settings model
    ]


bell : Settings -> Model -> Html Msg
bell settings model =
    let
        lang =
            Settings.locale settings

        label =
            Copy.bell lang

        count =
            unread model
    in
    Popover.view PopoverMsg
        [ Popover.title label
        , Popover.alignEnd
        , Popover.width 400
        , Popover.closeButton
        , Popover.settings settings
        , Popover.customTrigger
            (\attrs ->
                Indicator.count
                    [ Indicator.tone Theme.Danger
                    , Indicator.max 99
                    , Indicator.id "bell-unread"
                    , Indicator.ariaLabel (Copy.bellCount lang count)
                    , Indicator.settings settings
                    ]
                    count
                    (Button.iconOnly
                        [ Button.ghost
                        , Button.small
                        , Button.settings settings
                        , Button.htmlAttrs (Html.Attributes.attribute "aria-describedby" "bell-unread" :: attrs)
                        ]
                        Icon.bell
                        label
                    )
            )
        ]
        model.popover
        label
        [ case model.markFailed of
            Just problem ->
                Alert.view
                    [ Alert.tone Theme.Danger, Alert.title (Copy.notChanged lang (isLost problem)), Alert.settings settings ]
                    (Ui.explain lang problem)

            Nothing ->
                Html.text ""
        , Center.view
            [ Center.id "bell-center"
            , Center.unreadOnly model.onlyUnread OnlyUnread
            , Center.unreadCount count
            , Center.onOpen (\id -> openById id model)
            , Center.onRead (List.singleton >> MarkRead)
            , Center.onDismiss Dismiss
            , Center.onReadAll MarkRead
            , Center.onRetry Reload
            , Center.settings settings
            ]
            { label = label
            , ids = Ids.int
            , items = Remote.map (.items >> List.map (toNotification lang)) model.inbox
            }
        ]


openById : Int -> Model -> Msg
openById id model =
    case Remote.toMaybe model.inbox |> Maybe.andThen (.items >> List.filter (\notice -> notice.id == id) >> List.head) of
        Just notice ->
            Open notice

        Nothing ->
            MarkRead [ id ]


toNotification : Locale -> Notification -> Center.Notification Int
toNotification lang notice =
    Center.notification
        { id = notice.id
        , title = Copy.title lang notice.kind notice.params
        , body = Copy.body lang notice.kind notice.params
        , at = notice.at
        , unread = notice.unread
        }


refreshOf : List String -> List Out
refreshOf named =
    if List.isEmpty named then
        []

    else
        [ RefreshPages named ]
