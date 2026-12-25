module Notices exposing (Model, Msg, bell, init, load, overlay, update)

{-| The bell of the top bar and the drawer behind it (F20): the signed-in user's own
notifications, newest first, with the number of unread ones on the bell. Opening one marks it
read and goes to its record; the feed's `notification` entity reloads the list.
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy exposing (pick)
import Copy.Notices as Words
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Button as Button
import Klar.Drawer as Drawer
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.NotificationCenter as Center
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme as Theme
import Route
import Time


type alias Item =
    { id : Int, kind : String, entity : String, entityId : Int, title : String, body : String, at : Int, read : Bool }


type alias Model =
    { drawer : Drawer.State
    , items : Remote (List Item)
    , unread : Int
    , unreadOnly : Bool
    }


type Msg
    = DrawerMsg Drawer.Msg
    | Toggle
    | Close
    | Got (Result Failure ( List Item, Int ))
    | Open Int
    | Read Int
    | ReadAll (List Int)
    | Marked (Result Failure Int)
    | UnreadOnly Bool
    | Retry


init : Model
init =
    { drawer = Drawer.init "notices-drawer", items = Remote.NotAsked, unread = 0, unreadOnly = False }


itemDecoder : D.Decoder Item
itemDecoder =
    D.map8 Item
        (D.field "id" D.int)
        (D.field "kind" D.string)
        (D.field "entity" D.string)
        (D.field "entityId" D.int)
        (D.field "title" D.string)
        (D.field "body" D.string)
        (D.field "at" D.int)
        (D.field "read" D.bool)


{-| Ask for the list and the unread count; the list on screen stays until the answer comes.
-}
load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | items = Remote.refresh model.items |> orLoading }
    , Api.get "/api/notifications?limit=50"
        (D.map2 Tuple.pair (D.field "items" (D.list itemDecoder)) (D.field "unread" D.int))
        Got
    )


orLoading : Remote a -> Remote a
orLoading remote =
    if remote == Remote.NotAsked then
        Remote.Loading

    else
        remote


{-| The step returns the address to go to when a notification was opened.
-}
update : Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update msg model =
    case msg of
        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, Nothing )

        Toggle ->
            let
                ( drawer, cmd ) =
                    Drawer.open "notices-bell" model.drawer

                ( loaded, ask ) =
                    load { model | drawer = drawer }
            in
            ( loaded, Cmd.batch [ Cmd.map DrawerMsg cmd, ask ], Nothing )

        Close ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, Nothing )

        Got (Ok ( items, unread )) ->
            ( { model | items = Remote.Loaded items, unread = unread }, Cmd.none, Nothing )

        Got (Err failure) ->
            ( { model | items = Remote.Failed (Api.failureProblem failure) }, Cmd.none, Nothing )

        Retry ->
            let
                ( next, cmd ) =
                    load model
            in
            ( next, cmd, Nothing )

        Open id ->
            let
                found =
                    Remote.toMaybe model.items |> Maybe.andThen (List.filter (\i -> i.id == id) >> List.head)

                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer }
            , Cmd.batch [ Cmd.map DrawerMsg cmd, markRead [ id ] False ]
            , Maybe.map address found
            )

        Read id ->
            ( model, markRead [ id ] False, Nothing )

        ReadAll ids ->
            ( model, markRead ids True, Nothing )

        Marked (Ok unread) ->
            let
                ( next, cmd ) =
                    load { model | unread = unread }
            in
            ( next, cmd, Nothing )

        Marked (Err _) ->
            ( model, Cmd.none, Nothing )

        UnreadOnly on ->
            ( { model | unreadOnly = on }, Cmd.none, Nothing )


markRead : List Int -> Bool -> Cmd Msg
markRead ids all =
    Api.send "POST"
        "/api/notifications/read"
        (Just
            ("notices-read-"
                ++ String.join "-" (List.map String.fromInt ids)
                ++ (if all then
                        "-all"

                    else
                        ""
                   )
            )
        )
        (Just
            (E.object
                (if all then
                    [ ( "all", E.bool True ) ]

                 else
                    [ ( "ids", E.list E.int ids ) ]
                )
            )
        )
        (D.field "unread" D.int)
        Marked


{-| The record a notification is about.
-}
address : Item -> String
address item =
    case item.entity of
        "exception" ->
            Route.toPath (Route.ExceptionShow item.entityId)

        "route" ->
            Route.toPath (Route.RouteShow item.entityId)

        "import" ->
            Route.toPath (Route.OrderImport (Just item.entityId))

        "order" ->
            Route.toPath (Route.OrderShow item.entityId)

        "workOrder" ->
            Route.toPath Route.Vehicles

        "customer" ->
            Route.toPath (Route.CustomerShow item.entityId)

        "maintenancePlan" ->
            Route.toPath Route.Vehicles

        _ ->
            Route.toPath Route.Orders


{-| The bell, with the unread count on its corner.
-}
bell : Context -> (Msg -> msg) -> Model -> Html msg
bell ctx toMsg model =
    Indicator.count
        [ Indicator.round, Indicator.tone Theme.Danger, Indicator.id "notices-unread", Indicator.settings ctx.settings ]
        model.unread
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
        [ Center.view
            [ Center.id "notices"
            , Center.unreadOnly model.unreadOnly UnreadOnly
            , Center.unreadCount model.unread
            , Center.onOpen Open
            , Center.onRead Read
            , Center.onReadAll ReadAll
            , Center.onRetry Retry
            , Center.settings ctx.settings
            ]
            { label = pick ctx.locale "Varsler" "Notifications"
            , ids = Ids.int
            , items = Remote.map (List.map (toNotification ctx)) model.items
            }
        ]


toNotification : Context -> Item -> Center.Notification Int
toNotification ctx item =
    Center.notification { id = item.id, title = Words.title ctx.locale item, body = Words.body ctx.locale item.body, at = Time.millisToPosix item.at, unread = not item.read }
