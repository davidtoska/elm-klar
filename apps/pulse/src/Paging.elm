module Paging exposing (Model, Msg(..), banner, bell, init, load, start, subscriptions, titlePrefix, update)

{-| The shell's paging signals (plan S19, section 7): the banner with Acknowledge while pages wait for the
signed-in person, the `(1) Paged` prefix of the document title, and the bell (`Indicator.count`) that opens
the notification inbox in a `Popover`. `/overview/me` is polled every ten seconds; it says how many notices are
unread and which is the newest, and the inbox itself is asked for when it shows something else.
-}

import Api
import Context exposing (Out(..))
import Copy.Notices as Notices
import Copy.Paging as Copy
import Html exposing (Html)
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.Locale exposing (Locale)
import Klar.NotificationCenter as Notifications
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Tone(..))
import Route exposing (Route)
import Time
import Transport


type alias Paged =
    { number : Int, title : String, revision : Int }


{-| What the poll says.
-}
type alias Me =
    { pages : List Paged, unread : Int, newest : Int }


{-| `unread` is what the last poll said. `inboxAsked` counts the questions about the inbox that are on their way, and
`inboxPassed` says that an answer was passed over (see `answered`).
-}
type alias Model =
    { pages : List Paged
    , inbox : Remote KlarApi.Inbox
    , inboxAsked : Int
    , inboxPassed : Bool
    , unread : Int
    , acking : Maybe Int
    , popover : Popover.State
    , keys : KlarApi.Keys
    }


type Msg
    = Poll
    | GotMe (Result Remote.Problem Me)
    | GotInbox (Result Remote.Problem KlarApi.Inbox)
    | InboxMarked (KlarApi.Reply KlarApi.Inbox)
    | ReloadInbox
    | Ack Paged
    | Acked Int (KlarApi.Reply ())
    | PopoverMsg Popover.Msg
    | Open Int
    | Read (List Int)
    | Dismiss Int


{-| The keys come from outside, so that the next person in the same window goes on where the last one stopped and never
uses a key again.
-}
init : KlarApi.Keys -> Model
init keys =
    { pages = [], inbox = Remote.NotAsked, inboxAsked = 0, inboxPassed = False, unread = 0, acking = Nothing, popover = Popover.init "bell", keys = keys }


{-| Somebody has signed in: the pages and the inbox.
-}
start : Locale -> Model -> ( Model, Cmd Msg )
start l model =
    loadInbox l model |> Tuple.mapSecond (\cmd -> Cmd.batch [ load l, cmd ])


{-| The poll.
-}
load : Locale -> Cmd Msg
load l =
    Api.get l "/overview/me" meDecoder GotMe


meDecoder : D.Decoder Me
meDecoder =
    D.map3 Me
        (D.field "pages" (D.list (D.map3 Paged (D.field "number" D.int) (D.field "title" D.string) (D.field "revision" D.int))))
        (D.field "unreadNotifications" D.int)
        (D.field "newestNotification" D.int)


subscriptions : Sub Msg
subscriptions =
    Time.every 10000 (\_ -> Poll)


endedBy : Remote.Problem -> List Out
endedBy failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        []


update : Locale -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update l msg model =
    case msg of
        Poll ->
            ( model, load l, [] )

        GotMe (Ok me) ->
            silent (syncInbox l me { model | pages = me.pages, unread = me.unread })

        GotMe (Err failure) ->
            ( model, Cmd.none, endedBy failure )

        GotInbox result ->
            gotInbox l result model

        InboxMarked reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok _ ->
                    gotInbox l result { model | keys = keys }

                Err failure ->
                    -- no failed read: the inbox stays as it was
                    answered l
                        (if KlarApi.sessionEnded failure then
                            [ SessionEnded ]

                         else
                            [ Notify Danger (Copy.markFailed l failure) ]
                        )
                        identity
                        { model | keys = keys }

        ReloadInbox ->
            silent (loadInbox l model)

        Ack page ->
            let
                ( keys, cmd ) =
                    Api.send l
                        "POST"
                        ("/incidents/" ++ String.fromInt page.number ++ "/ack")
                        (Just (E.object [ ( "force", E.bool False ), Api.seen (String.fromInt page.revision) ]))
                        (D.succeed ())
                        (Acked page.number)
                        model.keys
            in
            ( { model | acking = Just page.number, keys = keys }, cmd, [] )

        Acked number reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            ( { model | acking = Nothing, pages = List.filter (\p -> p.number /= number) model.pages, keys = keys }
            , load l
            , case result of
                Ok _ ->
                    [ Notify Success (Copy.acknowledged l number) ]

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        [ SessionEnded ]

                    else
                        [ Notify Danger (Api.explain l failure) ]
            )

        PopoverMsg inner ->
            let
                ( popover, cmd ) =
                    Popover.update inner model.popover

                ( next, loading ) =
                    if Popover.isOpen popover && not (Popover.isOpen model.popover) then
                        loadInbox l { model | popover = popover }

                    else
                        ( { model | popover = popover }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map PopoverMsg cmd, loading ], [] )

        Open id ->
            case notes model |> List.filter (\note -> note.id == id) |> List.head of
                Just note ->
                    let
                        ( popover, cmd ) =
                            Popover.close model.popover

                        ( next, readCmd ) =
                            if note.unread then
                                mark l (KlarApi.markRead [ id ]) { model | popover = popover }

                            else
                                ( { model | popover = popover }, Cmd.none )
                    in
                    ( next, Cmd.batch [ Cmd.map PopoverMsg cmd, readCmd ], routeOf note |> Maybe.map (Go >> List.singleton) |> Maybe.withDefault [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Read [] ->
            ( model, Cmd.none, [] )

        Read ids ->
            silent (mark l (KlarApi.markRead ids) model)

        Dismiss id ->
            silent (mark l (KlarApi.dismiss [ id ]) model)


silent : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
silent ( model, cmd ) =
    ( model, cmd, [] )


loadInbox : Locale -> Model -> ( Model, Cmd Msg )
loadInbox l model =
    ( { model | inbox = Remote.refresh model.inbox, inboxAsked = model.inboxAsked + 1 }
    , Transport.send l KlarApi.inbox GotInbox
    )


{-| An inbox that shows anything else than the poll says is asked for again, once per answer of the poll. So one that could
not be read, or that came from an older answer, is right again at the next.
-}
syncInbox : Locale -> Me -> Model -> ( Model, Cmd Msg )
syncInbox l me model =
    let
        shown =
            Remote.toMaybe model.inbox
                |> Maybe.map (\inbox -> ( inbox.unread, List.head inbox.items |> Maybe.map .id |> Maybe.withDefault 0 ))
    in
    if model.inboxAsked == 0 && shown /= Just ( me.unread, me.newest ) then
        loadInbox l model

    else
        ( model, Cmd.none )


{-| Marks some of the person's notices as read, or dismisses them. The answer is the whole inbox.
-}
mark : Locale -> (KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply KlarApi.Inbox) )) -> Model -> ( Model, Cmd Msg )
mark l change model =
    let
        ( keys, request ) =
            change model.keys
    in
    ( { model | keys = keys, inboxAsked = model.inboxAsked + 1 }
    , Transport.send l request InboxMarked
    )


gotInbox : Locale -> Result Remote.Problem KlarApi.Inbox -> Model -> ( Model, Cmd Msg, List Out )
gotInbox l result =
    answered l
        (case result of
            Ok _ ->
                []

            Err failure ->
                endedBy failure
        )
        (\current -> Remote.settle current result)


{-| Nothing says which of two answers the server gave last, and an older one would bring a dismissed notice back. So an
answer that comes while another is awaited is passed over, and the inbox is asked for once more at the end.
-}
answered : Locale -> List Out -> (Remote KlarApi.Inbox -> Remote KlarApi.Inbox) -> Model -> ( Model, Cmd Msg, List Out )
answered l outs change model =
    let
        with ( next, cmd ) =
            ( next, cmd, outs )
    in
    if model.inboxAsked > 1 then
        with ( { model | inboxAsked = model.inboxAsked - 1, inboxPassed = True }, Cmd.none )

    else if model.inboxPassed && not (List.member SessionEnded outs) then
        with (loadInbox l { model | inboxAsked = 0, inboxPassed = False })

    else
        with ( { model | inboxAsked = 0, inboxPassed = False, inbox = change model.inbox }, Cmd.none )


{-| The number on the bell: the inbox's own, or the last poll's before the inbox has come.
-}
unreadCount : Model -> Int
unreadCount model =
    Remote.toMaybe model.inbox |> Maybe.map .unread |> Maybe.withDefault model.unread


notes : Model -> List KlarApi.Notification
notes model =
    Remote.toMaybe model.inbox |> Maybe.map .items |> Maybe.withDefault []


{-| The page a notice is about.
-}
routeOf : KlarApi.Notification -> Maybe Route
routeOf note =
    case note.entity of
        "incident" ->
            Just (Route.Incident note.entityId)

        "error" ->
            Just (Route.Error note.entityId)

        "schedule" ->
            Just (Route.Schedule note.entityId)

        "postmortem" ->
            Just (Route.Postmortem note.entityId)

        _ ->
            Nothing


titlePrefix : Locale -> Model -> String
titlePrefix l model =
    case List.length model.pages of
        0 ->
            ""

        n ->
            Copy.pagedPrefix l n


banner : Settings -> Model -> Maybe (Html Msg)
banner settings model =
    let
        l =
            Settings.locale settings
    in
    List.head model.pages
        |> Maybe.map
            (\p ->
                Alert.view
                    [ Alert.banner
                    , Alert.tone Danger
                    , Alert.icon Icon.alertOctagon
                    , Alert.id "paged-banner"
                    , Alert.actions
                        [ Button.view
                            [ Button.primary
                            , Button.small
                            , Button.id "banner-ack"
                            , Button.loading (model.acking == Just p.number)
                            , Button.onClick (Ack p)
                            , Button.settings settings
                            ]
                            (Copy.acknowledge l)
                        ]
                    , Alert.settings settings
                    ]
                    (Copy.bannerLine l { number = p.number, title = p.title, more = List.length model.pages - 1 })
            )


bell : Settings -> Model -> Html Msg
bell settings model =
    let
        l =
            Settings.locale settings

        notice n =
            Notices.words settings n
                |> (\{ title, body } -> Notifications.notification { id = n.id, title = title, body = body, at = n.at, unread = n.unread })
    in
    Popover.view PopoverMsg
        [ Popover.customTrigger
            (\attrs ->
                Indicator.count [ Indicator.tone Danger, Indicator.id "bell-unread", Indicator.settings settings ]
                    (unreadCount model)
                    (Button.iconOnly
                        [ Button.ghost
                        , Button.htmlAttrs (Html.Attributes.attribute "aria-describedby" "bell-unread" :: attrs)
                        , Button.settings settings
                        ]
                        Icon.bell
                        (Copy.notifications l)
                    )
            )
        , Popover.width 380
        , Popover.alignEnd
        , Popover.noPadding
        , Popover.settings settings
        ]
        model.popover
        (Copy.notifications l)
        [ Notifications.view
            [ Notifications.id "notifications"
            , Notifications.unreadCount (unreadCount model)
            , Notifications.onOpen Open
            , Notifications.onRead (\id -> Read [ id ])
            , Notifications.onReadAll Read
            , Notifications.onDismiss Dismiss
            , Notifications.onRetry ReloadInbox
            , Notifications.settings settings
            ]
            { label = Copy.notifications l
            , ids = Ids.int
            , items =
                Remote.map
                    (.items >> List.map notice)
                    model.inbox
            }
        ]
