module Shell.Bell exposing (Model, Msg(..), init, load, overlay, sync, update, view)

{-| The bell in the top bar: the unread count on a corner (`Indicator.count`) and the inbox in a
`Drawer` (`NotificationCenter`). The server keeps read state; opening a notification marks it
read and goes to the organisation it names. Main loads the inbox at sign-in, and `sync` asks for it
again when the changes poll says that it stands otherwise. While a staff member views as a member there
is no bell: the inbox of the member is the member's.
-}

import Context exposing (Out(..))
import Copy.Shell as Texts
import Dict
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Drawer as Drawer
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.NotificationCenter as NotificationCenter
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Route
import Transport


{-| `asked` counts the questions about the inbox that are on their way, and `passed` says that an answer was
passed over (see `answered`). The keys are kept when another person signs in.
-}
type alias Model =
    { drawer : Drawer.State
    , inbox : Remote KlarApi.Inbox
    , asked : Int
    , passed : Bool
    , unreadOnly : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = DrawerMsg Drawer.Msg
    | Open
    | Close
    | Got (Result Remote.Problem KlarApi.Inbox)
    | Retry
    | UnreadOnly Bool
    | Read Int
    | ReadAll (List Int)
    | Dismiss Int
    | OpenItem Int
    | Marked (KlarApi.Reply KlarApi.Inbox)


init : KlarApi.Keys -> Model
init keys =
    { drawer = Drawer.init "bell-drawer"
    , inbox = Remote.NotAsked
    , asked = 0
    , passed = False
    , unreadOnly = False
    , keys = keys
    }


{-| Ask for the inbox. The rows on screen stay until the answer arrives.
-}
load : Settings -> Model -> ( Model, Cmd Msg )
load settings model =
    ( { model | inbox = Remote.refresh model.inbox, asked = model.asked + 1 }
    , Transport.send (Settings.locale settings) KlarApi.inbox Got
    )


{-| The changes poll said how many notifications are unread and which is the newest. An inbox that shows
the same is left alone, and so is one that is on its way; the next poll asks again. Main calls this
once for each answer of the poll, so an inbox that could not be read is asked for once each time.
-}
sync : Settings -> { news | unread : Int, newestNotification : Int } -> Model -> ( Model, Cmd Msg )
sync settings news model =
    case Remote.toMaybe model.inbox of
        Just shown ->
            if model.asked == 0 && ( news.unread, news.newestNotification ) /= ( shown.unread, newestIn shown ) then
                load settings model

            else
                ( model, Cmd.none )

        Nothing ->
            if model.asked == 0 then
                load settings model

            else
                ( model, Cmd.none )


newestIn : KlarApi.Inbox -> Int
newestIn shown =
    List.head shown.items |> Maybe.map .id |> Maybe.withDefault 0


{-| Marks some of the person's notifications: `KlarApi.markRead ids` or `KlarApi.dismiss ids`. The answer is
the whole inbox.
-}
mark : Settings -> (KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply KlarApi.Inbox) )) -> Model -> ( Model, Cmd Msg )
mark settings write model =
    let
        ( keys, request ) =
            write model.keys
    in
    ( { model | keys = keys, asked = model.asked + 1 }
    , Transport.send (Settings.locale settings) request Marked
    )


got : Settings -> Result Remote.Problem KlarApi.Inbox -> Model -> ( Model, Cmd Msg )
got settings result =
    answered settings (hasEnded result) (\current -> Remote.settle current result)


{-| Answers may come in another order than they were asked for, and an old one would bring a read
notification back. So an answer that comes while another is awaited is passed over, and the inbox is
asked for once more when the last one has come. `change` is what the last answer does with the inbox: a
mark that failed is no failed read, and leaves it as it was.
-}
answered : Settings -> Bool -> (Remote KlarApi.Inbox -> Remote KlarApi.Inbox) -> Model -> ( Model, Cmd Msg )
answered settings ended change model =
    if model.asked > 1 then
        ( { model | asked = model.asked - 1, passed = True }, Cmd.none )

    else if model.passed && not ended then
        load settings { model | asked = 0, passed = False }

    else
        ( { model | asked = 0, passed = False, inbox = change model.inbox }, Cmd.none )


hasEnded : Result Remote.Problem a -> Bool
hasEnded result =
    case result of
        Err problem ->
            KlarApi.sessionEnded problem

        Ok _ ->
            False


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update settings msg model =
    let
        with outs ( next, cmd ) =
            ( next, cmd, outs )
    in
    case msg of
        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        Open ->
            let
                ( drawer, cmd ) =
                    Drawer.open "bell" model.drawer

                ( next, loadCmd ) =
                    load settings { model | drawer = drawer }
            in
            ( next, Cmd.batch [ Cmd.map DrawerMsg cmd, loadCmd ], [] )

        Close ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        Got result ->
            got settings result model
                |> with
                    (if hasEnded result then
                        [ SessionEnded ]

                     else
                        []
                    )

        Retry ->
            load settings model |> with []

        UnreadOnly value ->
            ( { model | unreadOnly = value }, Cmd.none, [] )

        Read id ->
            mark settings (KlarApi.markRead [ id ]) model |> with []

        ReadAll [] ->
            ( model, Cmd.none, [] )

        ReadAll ids ->
            mark settings (KlarApi.markRead ids) model |> with []

        Dismiss id ->
            mark settings (KlarApi.dismiss [ id ]) model |> with []

        OpenItem id ->
            let
                item =
                    Remote.toMaybe model.inbox
                        |> Maybe.andThen (.items >> List.filter (\it -> it.id == id) >> List.head)

                ( next, cmd ) =
                    if Maybe.map .unread item == Just True then
                        mark settings (KlarApi.markRead [ id ]) model

                    else
                        ( model, Cmd.none )

                ( drawer, closeCmd ) =
                    Drawer.close next.drawer
            in
            ( { next | drawer = drawer }
            , Cmd.batch [ cmd, Cmd.map DrawerMsg closeCmd ]
            , case item |> Maybe.andThen (.params >> Dict.get "tenantId") |> Maybe.andThen String.toInt of
                Just tenantId ->
                    [ Go (Route.href (Route.Tenant tenantId)) ]

                Nothing ->
                    []
            )

        Marked reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok _ ->
                    got settings result { model | keys = keys } |> with []

                Err problem ->
                    answered settings (hasEnded result) identity { model | keys = keys }
                        |> with
                            (if hasEnded result then
                                [ SessionEnded ]

                             else
                                [ Notify Theme.Danger (Texts.markFailed (Settings.locale settings) problem) ]
                            )


unreadOf : Model -> Int
unreadOf model =
    Remote.toMaybe model.inbox |> Maybe.map .unread |> Maybe.withDefault 0


{-| The bell button with the unread count on its corner, for `AppShell.actions`.
-}
view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings
    in
    Indicator.count
        [ Indicator.max 99
        , Indicator.tone Theme.Danger
        , Indicator.round
        , Indicator.id "bell-unread"
        , Indicator.ariaLabel (String.fromInt (unreadOf model))
        , Indicator.settings settings
        ]
        (unreadOf model)
        (Button.iconOnly
            [ Button.ghost
            , Button.id "bell"
            , Button.onClick Open
            , Button.settings settings
            ]
            Icon.bell
            (Texts.bellLabel locale)
        )


overlay : Settings -> Model -> Overlay Msg
overlay settings model =
    let
        locale =
            Settings.locale settings

        toItem item =
            let
                param name =
                    Dict.get name item.params |> Maybe.withDefault ""
            in
            NotificationCenter.notification
                { id = item.id
                , title = Texts.notificationTitle locale item.kind (param "staff")
                , body = Texts.notificationBody locale item.kind (param "staff") (param "reason") (param "name")
                , at = item.at
                , unread = item.unread
                }
    in
    Drawer.view DrawerMsg
        [ Drawer.onRequestClose Close
        , Drawer.settings settings
        ]
        model.drawer
        (Texts.inboxTitle locale)
        [ NotificationCenter.view
            [ NotificationCenter.id "inbox"
            , NotificationCenter.unreadOnly model.unreadOnly UnreadOnly
            , NotificationCenter.unreadCount (unreadOf model)
            , NotificationCenter.onOpen OpenItem
            , NotificationCenter.onRead Read
            , NotificationCenter.onDismiss Dismiss
            , NotificationCenter.onReadAll ReadAll
            , NotificationCenter.onRetry Retry
            , NotificationCenter.settings settings
            ]
            { label = Texts.inboxLabel locale
            , ids = Ids.int
            , items = Remote.map (.items >> List.map toItem) model.inbox
            }
        ]
