module Notices exposing (Model, Msg(..), bell, failure, init, load, overlay, syncLive, update)

{-| The bell of the top bar and the drawer behind it (F20): the signed-in person's own notifications,
newest first, with the number of unread ones on the bell. Opening one marks it read and goes to its
record. The inbox and what changes it are `Klar.Api`'s; the live updates say when it has to be read again.
-}

import Api
import Context exposing (Context)
import Copy exposing (pick)
import Copy.Notices as Words
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Drawer as Drawer
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.Locale exposing (Locale)
import Klar.NotificationCenter as Center
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme as Theme
import Live
import Route
import Transport
import Ui


{-| `asked` counts the questions about the inbox that are on their way, and `passed` says that an answer
was passed over (see `answered`). `markFailed` is the latest mark or dismissal when it failed. `news` is what the last poll said.
-}
type alias Model =
    { drawer : Drawer.State
    , inbox : Remote KlarApi.Inbox
    , asked : Int
    , passed : Bool
    , markFailed : Maybe Remote.Problem
    , news : Live.News
    , unreadOnly : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = DrawerMsg Drawer.Msg
    | Toggle
    | Close
    | Got (Result Remote.Problem KlarApi.Inbox)
    | Open Int
    | Read Int
    | Dismiss Int
    | ReadAll (List Int)
    | Marked (KlarApi.Reply KlarApi.Inbox)
    | UnreadOnly Bool
    | Retry


{-| The keys come from outside, so that another person in the same visit goes on where the last one stopped
and never uses a key again.
-}
init : KlarApi.Keys -> Model
init keys =
    { drawer = Drawer.init "notices-drawer"
    , inbox = Remote.NotAsked
    , asked = 0
    , passed = False
    , markFailed = Nothing
    , news = { unread = 0, newest = 0, answer = 0 }
    , unreadOnly = False
    , keys = keys
    }


{-| Ask for the inbox; the one on screen stays until the answer comes.
-}
load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | inbox = Remote.refresh model.inbox, asked = model.asked + 1 }
    , Transport.sendPlain KlarApi.inbox Got
    )


{-| The live updates said how many notifications are unread and which is the newest. An inbox that shows
anything else is asked for again, once per answer of theirs, so one that could not be read or came from an
older answer is right again at the next.
-}
syncLive : Live.News -> Model -> ( Model, Cmd Msg )
syncLive news model =
    let
        next =
            { model | news = news }

        differs =
            case Remote.toMaybe model.inbox of
                Just shown ->
                    ( news.unread, news.newest ) /= ( shown.unread, List.head shown.items |> Maybe.map .id |> Maybe.withDefault 0 )

                Nothing ->
                    False
    in
    if news.answer /= model.news.answer && model.asked == 0 && differs then
        load next

    else
        ( next, Cmd.none )


{-| The failure of a reply, so that Main can end the session on a 401.
-}
failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        Got result ->
            Ui.errorOf result

        Marked reply ->
            Ui.errorOf (KlarApi.result reply)

        _ ->
            Nothing


{-| The step returns the address to go to when a notification was opened.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update ctx msg model =
    let
        staying ( next, cmd ) =
            ( next, cmd, Nothing )

        drawn ( drawer, cmd ) =
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd )
    in
    case msg of
        DrawerMsg inner ->
            staying (drawn (Drawer.update inner model.drawer))

        Toggle ->
            let
                ( opened, cmd ) =
                    drawn (Drawer.open "notices-bell" model.drawer)

                ( next, ask ) =
                    load opened
            in
            ( next, Cmd.batch [ cmd, ask ], Nothing )

        Close ->
            staying (drawn (Drawer.close model.drawer))

        Got result ->
            staying (gotInbox result model)

        Marked reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            staying (gotMark result { model | keys = keys })

        Retry ->
            staying (load model)

        Open id ->
            case Remote.toMaybe model.inbox |> Maybe.andThen (.items >> List.filter (\i -> i.id == id) >> List.head) of
                Just item ->
                    let
                        ( closed, cmd ) =
                            drawn (Drawer.close model.drawer)

                        ( next, ask ) =
                            if item.unread then
                                mark ctx.locale (KlarApi.markRead [ id ]) closed

                            else
                                ( closed, Cmd.none )
                    in
                    ( next, Cmd.batch [ cmd, ask ], Just (address item) )

                Nothing ->
                    staying ( model, Cmd.none )

        Read id ->
            staying (mark ctx.locale (KlarApi.markRead [ id ]) model)

        Dismiss id ->
            staying (mark ctx.locale (KlarApi.dismiss [ id ]) model)

        ReadAll [] ->
            staying ( model, Cmd.none )

        ReadAll ids ->
            staying (mark ctx.locale (KlarApi.markRead ids) model)

        UnreadOnly on ->
            staying ( { model | unreadOnly = on }, Cmd.none )


{-| Marks some of the person's notifications as read, or dismisses them. The answer is the whole inbox.
-}
mark : Locale -> (KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply KlarApi.Inbox) )) -> Model -> ( Model, Cmd Msg )
mark locale change model =
    let
        ( keys, request ) =
            change model.keys
    in
    ( { model | keys = keys, asked = model.asked + 1, markFailed = Nothing }
    , Transport.send locale request Marked
    )


gotInbox : Result Remote.Problem KlarApi.Inbox -> Model -> ( Model, Cmd Msg )
gotInbox result =
    answered (hasEnded result)
        (\model ->
            { model
                | inbox = Remote.settle model.inbox result
                , markFailed =
                    case ( result, Maybe.map isLost model.markFailed ) of
                        ( Ok _, Just True ) ->
                            -- the inbox shows now what became of the mark
                            Nothing

                        _ ->
                            model.markFailed
            }
        )


{-| The answer to a mark never came, so it may have gone through.
-}
isLost : Remote.Problem -> Bool
isLost problem =
    List.member (Remote.kind problem) [ Remote.network, Remote.timeout ]


{-| A mark that failed is no failed read: the inbox stays as it was, and the drawer says that nothing was
changed, or that it is not certain. A session that has ended is told by the sign-in page.
-}
gotMark : Result Remote.Problem KlarApi.Inbox -> Model -> ( Model, Cmd Msg )
gotMark result model =
    case result of
        Ok _ ->
            gotInbox result model

        Err problem ->
            if hasEnded result then
                answered True identity model

            else
                answered False identity { model | markFailed = Just problem }


hasEnded : Result Remote.Problem a -> Bool
hasEnded result =
    Ui.errorOf result |> Maybe.map KlarApi.sessionEnded |> Maybe.withDefault False


{-| Nothing says which of two answers the server gave last, and an older one would bring a dismissed
notification back. So an answer that comes while another is awaited is passed over, and the inbox is asked
for once more at the end.
-}
answered : Bool -> (Model -> Model) -> Model -> ( Model, Cmd Msg )
answered ended change model =
    if model.asked > 1 then
        ( { model | asked = model.asked - 1, passed = True }, Cmd.none )

    else if model.passed && not ended then
        load { model | asked = 0, passed = False }

    else
        ( change { model | asked = 0, passed = False }, Cmd.none )


{-| The record a notification is about.
-}
address : KlarApi.Notification -> String
address item =
    Route.toPath
        (case item.entity of
            "exception" ->
                Route.ExceptionShow item.entityId

            "route" ->
                Route.RouteShow item.entityId

            "import" ->
                Route.OrderImport (Just item.entityId)

            "order" ->
                Route.OrderShow item.entityId

            "workOrder" ->
                Route.Vehicles

            "customer" ->
                Route.CustomerShow item.entityId

            "maintenancePlan" ->
                Route.Vehicles

            _ ->
                Route.Orders
        )


{-| The number on the bell: the inbox's own, or the last poll's before the inbox has come.
-}
unread : Model -> Int
unread model =
    Remote.toMaybe model.inbox |> Maybe.map .unread |> Maybe.withDefault model.news.unread


{-| The bell, with the unread count on its corner.
-}
bell : Context -> (Msg -> msg) -> Model -> Html msg
bell ctx toMsg model =
    Indicator.count
        [ Indicator.round, Indicator.tone Theme.Danger, Indicator.id "notices-unread", Indicator.settings ctx.settings ]
        (unread model)
        (Button.iconOnly
            [ Button.ghost
            , Button.small
            , Button.id "notices-bell"
            , Button.onClick (toMsg Toggle)
            , Button.settings ctx.settings
            ]
            Icon.bell
            (pick ctx.locale "Varsler" "Notifications")
        )


overlay : Context -> Model -> Overlay.Overlay Msg
overlay ctx model =
    Drawer.view DrawerMsg
        [ Drawer.footer [ Button.view [ Button.secondary, Button.id "notices-close", Button.onClick Close, Button.settings ctx.settings ] (pick ctx.locale "Lukk" "Close") ]
        , Drawer.settings ctx.settings
        ]
        model.drawer
        (pick ctx.locale "Varsler" "Notifications")
        [ viewMarkFailed ctx model
        , Center.view
            [ Center.id "notices"
            , Center.unreadOnly model.unreadOnly UnreadOnly
            , Center.unreadCount (unread model)
            , Center.onOpen Open
            , Center.onRead Read
            , Center.onDismiss Dismiss
            , Center.onReadAll ReadAll
            , Center.onRetry Retry
            , Center.settings ctx.settings
            ]
            { label = pick ctx.locale "Varsler" "Notifications"
            , ids = Ids.int
            , items = Remote.map (.items >> List.map (toNotification ctx)) model.inbox
            }
        ]


{-| Above the notifications, until the next one is marked. When the answer was lost, only until the inbox has
been read again.
-}
viewMarkFailed : Context -> Model -> Html Msg
viewMarkFailed ctx model =
    case model.markFailed of
        Just problem ->
            Alert.view
                [ Alert.tone Theme.Danger
                , Alert.title
                    (if isLost problem then
                        pick ctx.locale "Det er ikke sikkert at varslene ble endret" "It is not certain that the notifications were changed"

                     else
                        pick ctx.locale "Varslene ble ikke endret" "The notifications were not changed"
                    )
                , Alert.settings ctx.settings
                ]
                (Remote.detail ctx.locale problem |> Maybe.withDefault (Remote.title ctx.locale problem))

        Nothing ->
            Html.text ""


toNotification : Context -> KlarApi.Notification -> Center.Notification Int
toNotification ctx item =
    Center.notification { id = item.id, title = Words.title ctx.locale item, body = Words.body ctx.locale item, at = item.at, unread = item.unread }
