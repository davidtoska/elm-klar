module Live exposing
    ( Msg(..)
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
import Klar.Api as KlarApi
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


{-| An item is read or gone on the screen at once. `said` is the list as the server last gave it, for a mark
it did not hear of.
-}
type alias State =
    { since : Maybe Int
    , paused : Bool
    , visible : Bool
    , failures : Int
    , unread : Int
    , items : List Item
    , said : List Item
    , unreadOnly : Bool
    , popover : Popover.State
    , toasts : Toast.State Msg
    , ratings : Int -- how many demo ratings were asked for: the next score follows from it
    , keys : KlarApi.Keys
    }


type Msg
    = Poll
    | GotChanges (Result Remote.Problem Changes)
    | GotNotifications (Result Remote.Problem Feed)
    | Visibility Browser.Events.Visibility
    | TogglePause
    | PopoverMsg Popover.Msg
    | ToastMsg Toast.Msg
    | DemoNewTicket
    | DemoCsat Int
    | Demoed (KlarApi.Reply String)
    | ReadMany (List Int)
    | DismissOne Int
    | OpenItem Int
    | UnreadOnly Bool
    | Marked (List Int) (KlarApi.Reply ())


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


init : KlarApi.Keys -> State
init keys =
    { since = Nothing
    , paused = False
    , visible = True
    , failures = 0
    , unread = 0
    , items = []
    , said = []
    , unreadOnly = False
    , popover = Popover.init "bell"
    , toasts = Toast.init "live-toasts"
    , ratings = 0
    , keys = keys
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


{-| The scores the demo entry cycles through: good ones, and now and then a bad one.
-}
scoreAt : Int -> Int
scoreAt n =
    List.drop (modBy 5 n) [ 5, 4, 2, 3, 1 ] |> List.head |> Maybe.withDefault 5



-- UPDATE


update : Locale -> Msg -> State -> ( State, Cmd Msg, Out )
update l msg state =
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
            if KlarApi.sessionEnded error then
                ( state, Cmd.none, Expired )

            else
                ( { state | failures = state.failures + 1 }, Cmd.none, Quiet )

        GotNotifications (Ok feed) ->
            ( { state | items = feed.items, said = feed.items, unread = feed.unread }, Cmd.none, Quiet )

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
            let
                ( next, cmd ) =
                    Api.write l { method = "POST", url = "/api/demo/new-ticket", body = Nothing } (D.succeed (Copy.demoTicketMade l)) Demoed state
            in
            ( next, cmd, Quiet )

        DemoCsat ticketId ->
            let
                score =
                    scoreAt state.ratings

                body =
                    E.object [ ( "ticketId", E.int ticketId ), ( "score", E.int score ), ( "comment", E.string "" ) ]

                ( next, cmd ) =
                    Api.write l { method = "POST", url = "/api/demo/csat", body = Just body } (D.succeed (Copy.demoRated l score)) Demoed state
            in
            ( { next | ratings = state.ratings + 1 }, cmd, Quiet )

        ReadMany ids ->
            let
                ( next, cmd ) =
                    markWrite l "read" ids (markRead ids state)
            in
            ( next, cmd, Quiet )

        DismissOne id ->
            let
                gone =
                    List.filter (\i -> i.id == id) state.items

                lost =
                    List.length (List.filter (\i -> not i.read) gone)

                ( next, cmd ) =
                    markWrite l "dismiss" [ id ] { state | items = List.filter (\i -> i.id /= id) state.items, unread = max 0 (state.unread - lost) }
            in
            ( next, cmd, Quiet )

        OpenItem id ->
            let
                ( popover, closing ) =
                    Popover.close state.popover

                target =
                    List.filter (\i -> i.id == id) state.items |> List.head |> Maybe.andThen .route

                ( next, cmd ) =
                    markWrite l "read" [ id ] (markRead [ id ] { state | popover = popover })
            in
            ( next
            , Cmd.batch [ Cmd.map PopoverMsg closing, cmd ]
            , Maybe.map Open target |> Maybe.withDefault Quiet
            )

        UnreadOnly on ->
            ( { state | unreadOnly = on }, Cmd.none, Quiet )

        Marked ids reply ->
            case Api.settle reply state of
                ( next, Ok () ) ->
                    ( next, Cmd.none, Quiet )

                ( next, Err error ) ->
                    if KlarApi.sessionEnded error then
                        ( next, Cmd.none, Expired )

                    else
                        toast Theme.Danger [ Toast.title (Copy.notChanged l (List.member (Remote.kind error) [ Remote.network, Remote.timeout ])) ] (Api.message l error) (unmarked ids next) (fetchNotifications l)

        Demoed reply ->
            case Api.settle reply state of
                ( next, Ok text ) ->
                    toast Theme.Success [] text next (fetchChanges l next.since)

                ( next, Err error ) ->
                    if KlarApi.sessionEnded error then
                        ( next, Cmd.none, Expired )

                    else
                        toast Theme.Danger [] (Api.message l error) next Cmd.none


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
    }


{-| These as the server last said they were: it did not take the mark. What was marked beside them stays marked.
-}
unmarked : List Int -> State -> State
unmarked ids state =
    let
        shown item =
            if List.member item.id ids then
                Just item

            else
                List.filter (\i -> i.id == item.id) state.items |> List.head

        items =
            List.filterMap shown state.said

        unreadIn =
            List.filter (.read >> not) >> List.length
    in
    { state | items = items, unread = max 0 (state.unread + unreadIn items - unreadIn state.items) }


{-| Read or dismissed: a state that may be said twice.
-}
markWrite : Locale -> String -> List Int -> State -> ( State, Cmd Msg )
markWrite l action ids =
    Api.writeAnew l { method = "POST", url = "/api/notifications/" ++ action, body = Just (E.object [ ( "ids", E.list E.int ids ) ]) } Api.empty (Marked ids)


expiredOr : Remote.Problem -> Out
expiredOr error =
    if KlarApi.sessionEnded error then
        Expired

    else
        Quiet


{-| What a page wants said, whatever page is open.
-}
notify : Theme.Tone -> String -> State -> ( State, Cmd Msg )
notify tone text state =
    let
        ( next, cmd, _ ) =
            toast tone [] text state Cmd.none
    in
    ( next, cmd )


toast : Theme.Tone -> List (Toast.Attribute Msg) -> String -> State -> Cmd Msg -> ( State, Cmd Msg, Out )
toast tone options text state more =
    let
        ( toasts, cmd ) =
            Toast.push
                (options
                    ++ [ Toast.tone tone
                       , Toast.message text
                       , -- A failure stays until it is read.
                         if tone == Theme.Danger then
                            Toast.sticky

                         else
                            Toast.duration 6000
                       ]
                )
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
