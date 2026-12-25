module Live exposing
    ( Msg
    , Out(..)
    , State
    , bell
    , center
    , demoCsat
    , demoNewTicket
    , init
    , mark
    , notify
    , offlineBanner
    , overlays
    , refreshFeed
    , start
    , subscriptions
    , update
    )

{-| Live updates (S19, COMMON 1.17): `GET /api/changes?since=` every 10 seconds while the
tab is visible and the person has not paused, the "Live" mark, the bell with the list of
`GET /api/notifications`, the offline banner after two failed polls, and the demo entries
that make a ticket or a rating.

Main owns the state and does what `Out` asks: refresh the page whose entity changed.

-}

import Api
import Browser.Events
import Copy.Live as Copy
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.NotificationCenter as Center
import Klar.Overlay as Overlay
import Klar.Popover as Popover
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Route exposing (Route(..))
import Time


type alias Item =
    { id : Int
    , kind : String
    , route : Maybe Route
    , title : String
    , body : String
    , at : Time.Posix
    , read : Bool
    }


type alias State =
    { since : Maybe Int
    , paused : Bool
    , visible : Bool
    , failures : Int
    , unread : Int
    , items : List Item
    , unreadOnly : Bool
    , popover : Popover.State
    , toasts : Toast.State Msg
    , writes : Int
    }


type Msg
    = Poll
    | GotChanges (Result Api.Failure Changes)
    | GotNotifications (Result Api.Failure Feed)
    | Visibility Browser.Events.Visibility
    | TogglePause
    | PopoverMsg Popover.Msg
    | ToastMsg Toast.Msg
    | DemoNewTicket
    | DemoCsat Int
    | Demoed (Result Api.Failure String)
    | ReadMany (List Int)
    | DismissOne Int
    | OpenItem Int
    | UnreadOnly Bool
    | Marked (Result Api.Failure ())


{-| What Main does next: refresh the pages of these entities, or the session ended.
-}
type Out
    = Quiet
    | Refresh (List String)
    | Open Route
    | Expired


type alias Changes =
    { latest : Int, entities : List String }


type alias Feed =
    { items : List Item, unread : Int }


init : State
init =
    { since = Nothing
    , paused = False
    , visible = True
    , failures = 0
    , unread = 0
    , items = []
    , unreadOnly = False
    , popover = Popover.init "bell"
    , toasts = Toast.init "live-toasts"
    , writes = 0
    }


{-| Someone is signed in: learn where the feed stands and fetch the bell's list.
-}
start : Locale -> Cmd Msg
start l =
    Cmd.batch [ fetchChanges l Nothing, fetchNotifications l ]


{-| Entering the notifications page: the full list again.
-}
refreshFeed : Locale -> Cmd Msg
refreshFeed =
    fetchNotifications


subscriptions : State -> Sub Msg
subscriptions state =
    Sub.batch
        [ Browser.Events.onVisibilityChange Visibility
        , if state.paused || not state.visible then
            Sub.none

          else
            Time.every 10000 (\_ -> Poll)
        ]



-- REQUESTS


fetchChanges : Locale -> Maybe Int -> Cmd Msg
fetchChanges l since =
    Api.get l
        ("/api/changes" ++ (Maybe.map (\n -> "?since=" ++ String.fromInt n) since |> Maybe.withDefault ""))
        changesDecoder
        GotChanges


fetchNotifications : Locale -> Cmd Msg
fetchNotifications l =
    Api.get l "/api/notifications?limit=100" feedDecoder GotNotifications


changesDecoder : D.Decoder Changes
changesDecoder =
    D.map2 Changes (D.field "latest" D.int) (D.field "entities" (D.list D.string))


feedDecoder : D.Decoder Feed
feedDecoder =
    D.map2 Feed (D.field "items" (D.list itemDecoder)) (D.field "unread" D.int)


itemDecoder : D.Decoder Item
itemDecoder =
    D.map7 Item
        (D.field "id" D.int)
        (D.field "kind" D.string)
        (D.map2
            (\ticket article ->
                case ( ticket, article ) of
                    ( Just id, _ ) ->
                        Just (Ticket id)

                    ( _, Just id ) ->
                        Just (KbArticle id)

                    _ ->
                        Nothing
            )
            (D.field "ticketId" (D.nullable D.int))
            (D.field "articleId" (D.nullable D.int))
        )
        (D.field "title" D.string)
        (D.field "body" D.string)
        (D.field "at" Api.moment)
        (D.field "read" D.bool)


{-| The key of a demo write: this page load, and the number of the write.
-}
keyFor : String -> State -> String
keyFor seed state =
    "hd-live-" ++ seed ++ "-" ++ String.fromInt (state.writes + 1)


{-| The scores the demo entry cycles through: good ones, and now and then a bad one.
-}
scoreAt : Int -> Int
scoreAt n =
    List.drop (modBy 5 n) [ 5, 4, 2, 3, 1 ] |> List.head |> Maybe.withDefault 5



-- UPDATE


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    case msg of
        Poll ->
            ( state, fetchChanges l state.since, Quiet )

        GotChanges (Ok changes) ->
            let
                wasOffline =
                    state.failures >= 2

                next =
                    { state | since = Just changes.latest, failures = 0 }

                feed =
                    if List.member "notification" changes.entities || wasOffline then
                        fetchNotifications l

                    else
                        Cmd.none
            in
            if List.isEmpty changes.entities && not wasOffline then
                ( next, feed, Quiet )

            else
                ( next, feed, Refresh changes.entities )

        GotChanges (Err error) ->
            if Api.expired error then
                ( state, Cmd.none, Expired )

            else
                ( { state | failures = state.failures + 1 }, Cmd.none, Quiet )

        GotNotifications (Ok feed) ->
            ( { state | items = feed.items, unread = feed.unread }, Cmd.none, Quiet )

        GotNotifications (Err error) ->
            ( state, Cmd.none, expiredOr error )

        Visibility Browser.Events.Visible ->
            ( { state | visible = True }, fetchChanges l state.since, Quiet )

        Visibility Browser.Events.Hidden ->
            ( { state | visible = False }, Cmd.none, Quiet )

        TogglePause ->
            if state.paused then
                ( { state | paused = False }, fetchChanges l state.since, Quiet )

            else
                ( { state | paused = True }, Cmd.none, Quiet )

        PopoverMsg inner ->
            let
                ( popover, cmd ) =
                    Popover.update inner state.popover
            in
            ( { state | popover = popover }, Cmd.map PopoverMsg cmd, Quiet )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner state.toasts
            in
            ( { state | toasts = toasts }, Cmd.map ToastMsg cmd, Quiet )

        DemoNewTicket ->
            ( { state | writes = state.writes + 1 }
            , Api.write l "POST" (keyFor seed state) "/api/demo/new-ticket" (E.object []) (D.succeed (Copy.demoTicketMade l)) Demoed
            , Quiet
            )

        DemoCsat ticketId ->
            let
                score =
                    scoreAt state.writes
            in
            ( { state | writes = state.writes + 1 }
            , Api.write l "POST" (keyFor seed state) "/api/demo/csat" (E.object [ ( "ticketId", E.int ticketId ), ( "score", E.int score ), ( "comment", E.string "" ) ]) (D.succeed (Copy.demoRated l score)) Demoed
            , Quiet
            )

        ReadMany ids ->
            ( markRead ids state, markWrite l seed "read" ids state, Quiet )

        DismissOne id ->
            let
                gone =
                    List.filter (\i -> i.id == id) state.items

                lost =
                    List.length (List.filter (\i -> not i.read) gone)
            in
            ( { state | items = List.filter (\i -> i.id /= id) state.items, unread = max 0 (state.unread - lost), writes = state.writes + 1 }
            , markWrite l seed "dismiss" [ id ] state
            , Quiet
            )

        OpenItem id ->
            let
                ( popover, closing ) =
                    Popover.close state.popover

                target =
                    List.filter (\i -> i.id == id) state.items |> List.head |> Maybe.andThen .route
            in
            ( { state | popover = popover }
                |> markRead [ id ]
            , Cmd.batch [ Cmd.map PopoverMsg closing, markWrite l seed "read" [ id ] state ]
            , Maybe.map Open target |> Maybe.withDefault Quiet
            )

        UnreadOnly on ->
            ( { state | unreadOnly = on }, Cmd.none, Quiet )

        Marked (Ok ()) ->
            ( state, Cmd.none, Quiet )

        Marked (Err error) ->
            if Api.expired error then
                ( state, Cmd.none, Expired )

            else
                toast Theme.Danger error.message state (fetchNotifications l)

        Demoed (Ok text) ->
            toast Theme.Success text state (fetchChanges l state.since)

        Demoed (Err error) ->
            if Api.expired error then
                ( state, Cmd.none, Expired )

            else
                toast Theme.Danger error.message state Cmd.none


{-| Mark these read at once (what the list shows); the server hears of it in `markWrite`.
-}
markRead : List Int -> State -> State
markRead ids state =
    let
        flipped =
            List.filter (\i -> List.member i.id ids && not i.read) state.items
    in
    { state
        | items =
            List.map
                (\i ->
                    if List.member i.id ids then
                        { i | read = True }

                    else
                        i
                )
                state.items
        , unread = max 0 (state.unread - List.length flipped)
        , writes = state.writes + 1
    }


markWrite : Locale -> String -> String -> List Int -> State -> Cmd Msg
markWrite l seed action ids state =
    Api.write l "POST" (keyFor seed state ++ "-" ++ action) ("/api/notifications/" ++ action) (E.object [ ( "ids", E.list E.int ids ) ]) (D.succeed ()) Marked


expiredOr : Api.Failure -> Out
expiredOr error =
    if Api.expired error then
        Expired

    else
        Quiet


{-| What a page wants said, whatever page is open.
-}
notify : Theme.Tone -> String -> State -> ( State, Cmd Msg )
notify tone text state =
    let
        ( next, cmd, _ ) =
            toast tone text state Cmd.none
    in
    ( next, cmd )


toast : Theme.Tone -> String -> State -> Cmd Msg -> ( State, Cmd Msg, Out )
toast tone text state more =
    let
        ( toasts, cmd ) =
            Toast.push
                [ Toast.tone tone
                , Toast.message text
                , -- A failure stays until it is read.
                  if tone == Theme.Danger then
                    Toast.sticky

                  else
                    Toast.duration 6000
                ]
                state.toasts
    in
    ( { state | toasts = toasts }, Cmd.batch [ Cmd.map ToastMsg cmd, more ], Quiet )



-- VIEW


overlays : Settings -> State -> List (Overlay.Overlay Msg)
overlays settings state =
    [ Toast.view ToastMsg [ Toast.settings settings ] state.toasts ]


{-| The Live mark: a button that says whether the page follows the server and pauses it.
-}
mark : Settings -> State -> Html Msg
mark settings state =
    let
        l =
            Settings.locale settings
    in
    Button.view
        [ Button.ghost
        , Button.small
        , Button.id "live-mark"
        , Button.icon
            (if state.paused then
                Icon.play

             else
                Icon.activity
            )
        , Button.pressed (not state.paused)
        , Button.title
            (if state.paused then
                Copy.resumeLive l

             else
                Copy.pauseLive l
            )
        , Button.onClick TogglePause
        , Button.settings settings
        ]
        (if state.paused then
            Copy.livePaused l

         else
            Copy.liveOn l
        )


{-| The banner after two failed polls: the server cannot be reached.
-}
offlineBanner : Settings -> State -> Maybe (Html Msg)
offlineBanner settings state =
    if state.failures >= 2 then
        let
            l =
                Settings.locale settings
        in
        Just
            (Alert.view
                [ Alert.banner
                , Alert.tone Theme.Warning
                , Alert.icon Icon.wifiOff
                , Alert.id "offline-banner"
                , Alert.polite
                , Alert.actions [ Button.view [ Button.small, Button.onClick Poll, Button.settings settings ] (Copy.offlineRetry l) ]
                , Alert.settings settings
                ]
                (Copy.offline l)
            )

    else
        Nothing


{-| The bell: an icon button inside its count, always drawn so that the button keeps the
keyboard focus when the count changes, and the newest ten in a popover.
-}
bell : Settings -> State -> Html Msg
bell settings state =
    let
        l =
            Settings.locale settings

        trigger attrs =
            Indicator.count
                [ Indicator.tone Theme.Danger
                , Indicator.round
                , Indicator.max 99
                , Indicator.id "bell-unread"
                , Indicator.ariaLabel (Copy.unread l state.unread)
                , Indicator.settings settings
                ]
                state.unread
                (Button.iconOnly
                    [ Button.ghost
                    , Button.htmlAttrs (Attr.attribute "aria-describedby" "bell-unread" :: attrs)
                    , Button.settings settings
                    ]
                    Icon.bell
                    (Copy.bell l)
                )
    in
    Popover.view PopoverMsg
        [ Popover.customTrigger trigger
        , Popover.title (Copy.notifications l)
        , Popover.closeButton
        , Popover.alignEnd
        , Popover.width 360
        , Popover.settings settings
        ]
        state.popover
        (Copy.bell l)
        [ Layout.stack [ Layout.gap 2 ]
            [ centre settings state "bell-center" (List.take 10 state.items)
            , Link.view [ Link.settings settings ] (Link.internal (Route.href Notifications)) (Copy.seeAll l)
            ]
        ]


{-| The full centre of the notifications page (screen 34).
-}
center : Settings -> State -> Html Msg
center settings state =
    centre settings state "notification-page" state.items


centre : Settings -> State -> String -> List Item -> Html Msg
centre settings state id items =
    let
        l =
            Settings.locale settings

        one item =
            Center.notification
                { id = item.id
                , title = Copy.notificationLine l item.kind item.body
                , body = item.title
                , at = item.at
                , unread = not item.read
                }
    in
    Center.view
        [ Center.id id
        , Center.unreadOnly state.unreadOnly UnreadOnly
        , Center.unreadCount state.unread
        , Center.onOpen OpenItem
        , Center.onRead (\n -> ReadMany [ n ])
        , Center.onDismiss DismissOne
        , Center.onReadAll ReadMany
        , Center.settings settings
        ]
        { label = Copy.notifications l
        , ids = Ids.int
        , items = Remote.Loaded (List.map one items)
        }


{-| The demo menu's entries: a new ticket from a customer, and a rating on a solved ticket.
-}
demoNewTicket : Msg
demoNewTicket =
    DemoNewTicket


demoCsat : Int -> Msg
demoCsat =
    DemoCsat
