module Live exposing (Model, Msg, Out(..), init, signedIn, subscriptions, update, view)

{-| The live company (H21): while the tab is visible the client asks every ten seconds what has
changed (`P/changes`), and only then is the open page read again. The header shows "Live", which
pauses it, and the bell with the person's own notifications.
-}

import Api exposing (Failure)
import Browser.Events
import Context exposing (Context)
import Copy.Live as T
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Button as Button
import Klar.Date as Date
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.NotificationCenter as Notifications
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme as Theme
import Time


type alias Note =
    { id : String, title : String, unread : Bool, at : String, kind : String, target : String }


type alias Inbox =
    { unread : Int, items : List Note }


type alias Changes =
    { latest : Int, kinds : List String, role : String }


type alias Model =
    { latest : Int
    , role : String
    , paused : Bool
    , visible : Bool
    , asking : Bool
    , failing : Bool
    , inbox : Remote Inbox
    , unreadOnly : Bool
    , popover : Popover.State
    , sequence : Int
    }


type Msg
    = Tick
    | Visibility Browser.Events.Visibility
    | Polled (Result Failure Changes)
    | GotInbox (Result Failure Inbox)
    | TogglePause
    | PopoverMsg Popover.Msg
    | UnreadOnly Bool
    | Read (List String)
    | Open String
    | Marked (Result Failure Int)
    | Retry


{-| `Refresh`: read the open page again. `Go kind id`: open a record.
-}
type Out
    = Stay
    | Refresh
    | Go String String
    | SignedOut Failure


type alias Env =
    { scope : String -> String, keySeed : String }


init : Model
init =
    { latest = 0, role = "", paused = False, visible = True, asking = False, failing = False, inbox = Remote.NotAsked, unreadOnly = False, popover = Popover.init "notifications", sequence = 0 }


{-| Another person or a new session: learn where the trail is and fetch the person's inbox.
-}
signedIn : Env -> Model -> ( Model, Cmd Msg )
signedIn env model =
    ( { init | visible = model.visible, paused = model.paused, inbox = Remote.Loading, asking = True, sequence = model.sequence }
    , Cmd.batch [ poll env 0, fetchInbox env ]
    )


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.batch [ Time.every 10000 (always Tick), Browser.Events.onVisibilityChange Visibility ]


poll : Env -> Int -> Cmd Msg
poll env latest =
    Api.get (env.scope ("changes?since=" ++ String.fromInt latest)) changesDecoder Polled


fetchInbox : Env -> Cmd Msg
fetchInbox env =
    Api.get (env.scope "my-notifications") inboxDecoder GotInbox


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    case msg of
        Tick ->
            if model.paused || model.asking || not model.visible then
                ( model, Cmd.none, Stay )

            else
                ( { model | asking = True }, poll env model.latest, Stay )

        Visibility visibility ->
            let
                next =
                    { model | visible = visibility == Browser.Events.Visible }
            in
            if next.visible && not model.visible && not model.paused && not model.asking then
                -- Back in the tab: do not wait for the next tick.
                ( { next | asking = True }, poll env model.latest, Stay )

            else
                ( next, Cmd.none, Stay )

        Polled (Ok changes) ->
            let
                next =
                    { model | asking = False, failing = False, latest = changes.latest, role = changes.role }

                changedRole =
                    model.role /= "" && model.role /= changes.role
            in
            ( next
            , if List.member "notifications" changes.kinds then
                fetchInbox env

              else
                Cmd.none
            , -- After a failed poll the page may still show its failure: read it again.
              if model.failing || changedRole || List.any ((/=) "notifications") changes.kinds then
                Refresh

              else
                Stay
            )

        Polled (Err failure) ->
            -- The page's own request says what is wrong (offline, access revoked), where it belongs.
            ( { model | asking = False, failing = True }
            , Cmd.none
            , if failure.status == 401 then
                SignedOut failure

              else
                Refresh
            )

        GotInbox (Ok inbox) ->
            ( { model | inbox = Remote.Loaded inbox }, Cmd.none, Stay )

        GotInbox (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, SignedOut failure )

            else
                ( { model | inbox = Remote.settle model.inbox (Err (Api.failureProblem failure)) }, Cmd.none, Stay )

        TogglePause ->
            if model.paused && not model.asking then
                ( { model | paused = False, asking = True }, poll env model.latest, Stay )

            else
                ( { model | paused = not model.paused }, Cmd.none, Stay )

        PopoverMsg inner ->
            Popover.update inner model.popover |> (\( popover, cmd ) -> ( { model | popover = popover }, Cmd.map PopoverMsg cmd, Stay ))

        UnreadOnly on ->
            ( { model | unreadOnly = on }, Cmd.none, Stay )

        Read ids ->
            mark env ids model |> (\( next, cmd ) -> ( next, cmd, Stay ))

        Open id ->
            case Remote.toMaybe model.inbox |> Maybe.map .items |> Maybe.withDefault [] |> List.filter (\note -> note.id == id) |> List.head of
                Just note ->
                    let
                        ( popover, closing ) =
                            Popover.close model.popover

                        ( next, marking ) =
                            if note.unread then
                                mark env [ id ] { model | popover = popover }

                            else
                                ( { model | popover = popover }, Cmd.none )
                    in
                    ( next
                    , Cmd.batch [ Cmd.map PopoverMsg closing, marking ]
                    , if note.kind == "" then
                        Stay

                      else
                        Go note.kind note.target
                    )

                Nothing ->
                    ( model, Cmd.none, Stay )

        Marked (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, SignedOut failure )

            else
                ( model, fetchInbox env, Stay )

        Marked (Ok _) ->
            ( model, fetchInbox env, Stay )

        Retry ->
            ( { model | inbox = Remote.refresh model.inbox }, fetchInbox env, Stay )


mark : Env -> List String -> Model -> ( Model, Cmd Msg )
mark env ids model =
    let
        key =
            env.keySeed ++ "-read-" ++ String.fromInt model.sequence
    in
    if List.isEmpty ids then
        ( model, Cmd.none )

    else
        ( { model | sequence = model.sequence + 1 }
        , Api.command key (env.scope "my-notifications/read") (E.object [ ( "id", E.string key ), ( "ids", E.list E.string ids ) ]) (D.field "read" D.int) Marked
        )


changesDecoder : Decoder Changes
changesDecoder =
    D.map3 Changes (D.field "latest" D.int) (D.field "kinds" (D.list D.string)) (D.field "role" D.string)


inboxDecoder : Decoder Inbox
inboxDecoder =
    D.map2 Inbox
        (D.field "unread" D.int)
        (D.field "items"
            (D.list
                (D.map6 Note
                    (D.field "id" D.string)
                    (D.field "title" D.string)
                    (D.field "unread" D.bool)
                    (D.field "at" D.string)
                    (D.field "targetKind" D.string)
                    (D.field "target" D.string)
                )
            )
        )


view : Context -> (Msg -> msg) -> Model -> List (Html msg)
view ctx toMsg model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        unread =
            Remote.toMaybe model.inbox |> Maybe.map .unread |> Maybe.withDefault 0

        notification note =
            Notifications.notification
                { id = note.id
                , title = note.title
                , body = ""
                , at = Date.posixFromIso note.at |> Maybe.withDefault (Time.millisToPosix 0)
                , unread = note.unread
                }
    in
    [ Button.view
        [ Button.ghost
        , Button.small
        , Button.id "live-toggle"
        , Button.icon
            (if model.paused then
                Icon.play

             else
                Icon.pause
            )
        , Button.ariaLabel
            (if model.paused then
                T.resume locale

             else
                T.pause locale
            )
        , Button.onClick (toMsg TogglePause)
        , Button.settings settings
        ]
        (if model.paused then
            T.paused locale

         else
            T.live locale
        )
    , Indicator.count
        [ Indicator.id "notifications-unread", Indicator.round, Indicator.tone Theme.Danger, Indicator.max 99, Indicator.ariaLabel (T.unread locale unread), Indicator.settings settings ]
        unread
        (Popover.view (PopoverMsg >> toMsg)
            [ Popover.icon Icon.bell
            , Popover.iconOnly
            , Popover.trigger [ Button.ghost ]
            , Popover.alignEnd
            , Popover.width 380
            , Popover.settings settings
            ]
            model.popover
            (T.notifications locale)
            [ Notifications.view
                [ Notifications.id "notification-list"
                , Notifications.unreadOnly model.unreadOnly (UnreadOnly >> toMsg)
                , Notifications.unreadCount unread
                , Notifications.onOpen (Open >> toMsg)
                , Notifications.onRead (List.singleton >> Read >> toMsg)
                , Notifications.onReadAll (Read >> toMsg)
                , Notifications.onRetry (toMsg Retry)
                , Notifications.settings settings
                ]
                { label = T.notifications locale
                , ids = Ids.string
                , items = Remote.map (.items >> List.map notification) model.inbox
                }
            ]
        )
    ]
