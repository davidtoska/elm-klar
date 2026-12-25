module Shell.Bell exposing (Model, Msg, init, load, overlay, update, view)

{-| The bell in the top bar: the unread count on a corner (`Indicator.count`) and the inbox in a
`Drawer` (`NotificationCenter`). The server keeps read state; opening a notification marks it
read and goes to the organisation it names. Main loads the inbox at sign-in and again when the
changes poll sees new rows.
-}

import Api
import Api.Notifications as Notifications exposing (Item)
import Context exposing (Out(..))
import Copy.Shell as Texts
import Html exposing (Html)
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


type alias Model =
    { drawer : Drawer.State
    , items : Remote (List Item)
    , unread : Int
    , unreadOnly : Bool
    , counter : Int
    }


type Msg
    = DrawerMsg Drawer.Msg
    | Open
    | Close
    | Got (Result Api.Failure Notifications.Answer)
    | Retry
    | UnreadOnly Bool
    | Read Int
    | ReadAll (List Int)
    | OpenItem Int
    | Marked (Result Api.Failure Int)


init : Model
init =
    { drawer = Drawer.init "bell-drawer"
    , items = Remote.NotAsked
    , unread = 0
    , unreadOnly = False
    , counter = 0
    }


{-| Ask for the inbox: at sign-in, and when the changes poll saw new rows. The rows on screen
stay until the answer arrives.
-}
load : Settings -> Model -> ( Model, Cmd Msg )
load settings model =
    ( { model | items = Remote.refresh model.items }
    , Notifications.list (Settings.locale settings) Got
    )


update : Settings -> String -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update settings seed msg model =
    let
        locale =
            Settings.locale settings

        mark all ids =
            ( { model | counter = model.counter + 1 }
            , Notifications.markRead locale ("console-" ++ seed ++ "-bell-" ++ String.fromInt model.counter) all ids Marked
            , []
            )

        setRead ids items =
            List.map
                (\item ->
                    if List.member item.id ids then
                        { item | unread = False }

                    else
                        item
                )
                items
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

        Got (Ok answer) ->
            ( { model | items = Remote.settle model.items (Ok answer.items), unread = answer.unread }, Cmd.none, [] )

        Got (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model | items = Remote.settle model.items (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            let
                ( next, cmd ) =
                    load settings model
            in
            ( next, cmd, [] )

        UnreadOnly value ->
            ( { model | unreadOnly = value }, Cmd.none, [] )

        Read id ->
            let
                ( next, cmd, outs ) =
                    mark False [ id ]
            in
            ( { next | items = Remote.map (setRead [ id ]) model.items }, cmd, outs )

        ReadAll ids ->
            let
                ( next, cmd, outs ) =
                    mark False ids
            in
            ( { next | items = Remote.map (setRead ids) model.items }, cmd, outs )

        OpenItem id ->
            let
                target =
                    Remote.toMaybe model.items
                        |> Maybe.andThen (List.filter (\item -> item.id == id) >> List.head)
                        |> Maybe.andThen .tenantId

                ( next, cmd, _ ) =
                    mark False [ id ]

                ( drawer, closeCmd ) =
                    Drawer.close model.drawer
            in
            ( { next | drawer = drawer, items = Remote.map (setRead [ id ]) model.items }
            , Cmd.batch [ cmd, Cmd.map DrawerMsg closeCmd ]
            , case target of
                Just tenantId ->
                    [ Go (Route.href (Route.Tenant tenantId)) ]

                Nothing ->
                    []
            )

        Marked (Ok unread) ->
            ( { model | unread = unread }, Cmd.none, [] )

        Marked (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                -- the server's count is the truth: ask again
                let
                    ( next, cmd ) =
                        load settings model
                in
                ( next, cmd, [ Notify Theme.Danger failure.message ] )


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
        , Indicator.ariaLabel (String.fromInt model.unread)
        , Indicator.settings settings
        ]
        model.unread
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
            NotificationCenter.notification
                { id = item.id
                , title = Texts.notificationTitle locale item.kind item.staff
                , body = Texts.notificationBody locale item.kind item.staff item.reason item.name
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
            , NotificationCenter.unreadCount model.unread
            , NotificationCenter.onOpen OpenItem
            , NotificationCenter.onRead Read
            , NotificationCenter.onReadAll ReadAll
            , NotificationCenter.onRetry Retry
            , NotificationCenter.settings settings
            ]
            { label = Texts.inboxLabel locale
            , ids = Ids.int
            , items = Remote.map (List.map toItem) model.items
            }
        ]
