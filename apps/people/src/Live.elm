module Live exposing (Model, Msg, init, start, subscriptions, update, view)

{-| The shell's live part (COMMON 1.17): every 10 seconds, while the tab is visible and
Live is not paused, the client asks `/api/changes` what happened since the audit id it
last saw. A page that shows a named entity asks again and keeps what it shows meanwhile
(`Pages.refresh`). The same answer carries the person's unread count, so the bell needs no
poll of its own; its panel, `NotificationCenter` in a `Popover`, loads the notifications
when it opens and again when a new one has arrived while it is open.
-}

import Api exposing (Failure)
import Api.Notifications as Feed exposing (Item)
import Browser.Events
import Context exposing (Context, Out(..))
import Copy.Live as Copy
import Html exposing (Html)
import Html.Attributes
import Json.Encode as E
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.Locale as Locale
import Klar.NotificationCenter as Center
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme as Theme
import Route exposing (Route)
import Time
import Ui


type alias Model =
    { since : Maybe Int
    , paused : Bool
    , visible : Bool
    , asking : Bool
    , unread : Int
    , newest : Int
    , popover : Popover.State
    , items : Remote (List Item)
    , more : Bool
    , onlyUnread : Bool
    , writes : Int
    }


type Msg
    = Tick Time.Posix
    | GotFeed (Result Failure Feed.Feed)
    | Visibility Browser.Events.Visibility
    | TogglePause
    | PopoverMsg Popover.Msg
    | GotItems (Result Failure Feed.Answer)
    | OnlyUnread Bool
    | Open Item
    | MarkRead Int
    | Dismiss Int
    | ReadAll
    | Wrote (Result Failure Int)
    | Reload


init : Model
init =
    { since = Nothing
    , paused = False
    , visible = True
    , asking = False
    , unread = 0
    , newest = 0
    , popover = Popover.init "bell"
    , items = Remote.NotAsked
    , more = False
    , onlyUnread = False
    , writes = 0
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


{-| The first question after a sign-in (also a switch of demo user): it only brings the newest id and the bell's count.
-}
start : Maybe Context -> Cmd Msg
start maybe =
    maybe |> Maybe.map (\ctx -> poll ctx init |> Tuple.second) |> Maybe.withDefault Cmd.none


{-| One question to /api/changes; none while another is on its way.
-}
poll : Context -> Model -> ( Model, Cmd Msg )
poll ctx model =
    if model.asking then
        ( model, Cmd.none )

    else
        ( { model | asking = True }
        , Api.get (Ui.lang ctx)
            (case model.since of
                Just id ->
                    "/api/changes?since=" ++ String.fromInt id

                Nothing ->
                    "/api/changes"
            )
            Feed.feedDecoder
            GotFeed
        )


load : Context -> Cmd Msg
load ctx =
    Api.get (Ui.lang ctx) "/api/notifications" Feed.answerDecoder GotItems


write : Context -> String -> E.Value -> Model -> ( Model, Cmd Msg )
write ctx path body model =
    ( { model | writes = model.writes + 1 }
    , Api.send (Ui.lang ctx) "POST" path (ctx.keySeed ++ "-live-" ++ String.fromInt model.writes) body Feed.unreadDecoder Wrote
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Tick _ ->
            let
                ( next, cmd ) =
                    poll ctx model
            in
            ( next, cmd, [] )

        GotFeed (Err failure) ->
            ( { model | asking = False }
            , Cmd.none
            , if failure.status == 401 then
                [ SessionEnded ]

              else
                []
            )

        GotFeed (Ok feed) ->
            let
                arrived =
                    model.since /= Nothing && feed.newest /= model.newest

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
                    if arrived then
                        "notification" :: changed

                    else
                        changed

                next =
                    { model | asking = False, since = Just feed.latest, unread = feed.unread, newest = feed.newest }
            in
            if arrived && Popover.isOpen model.popover then
                ( { next | items = Remote.refresh next.items }, load ctx, refreshOf named )

            else
                ( next, Cmd.none, refreshOf named )

        Visibility visibility ->
            let
                visible =
                    visibility == Browser.Events.Visible

                next =
                    { model | visible = visible }
            in
            if visible && not model.paused then
                -- back on the tab: catch up at once
                let
                    ( asked, cmd ) =
                        poll ctx next
                in
                ( asked, cmd, [] )

            else
                ( next, Cmd.none, [] )

        TogglePause ->
            ( { model | paused = not model.paused }, Cmd.none, [] )

        PopoverMsg inner ->
            let
                ( popover, cmd ) =
                    Popover.update inner model.popover

                opened =
                    Popover.isOpen popover && not (Popover.isOpen model.popover)

                next =
                    { model | popover = popover }
            in
            if opened then
                ( { next | items = Remote.refresh next.items }, Cmd.batch [ Cmd.map PopoverMsg cmd, load ctx ], [] )

            else
                ( next, Cmd.map PopoverMsg cmd, [] )

        GotItems (Ok answer) ->
            ( { model | items = Remote.Loaded answer.items, more = answer.more, unread = answer.unread }, Cmd.none, [] )

        GotItems (Err failure) ->
            ( { model | items = Ui.settle model.items (Err failure) }
            , Cmd.none
            , if failure.status == 401 then
                [ SessionEnded ]

              else
                []
            )

        Reload ->
            ( { model | items = Remote.refresh model.items }, load ctx, [] )

        OnlyUnread flag ->
            ( { model | onlyUnread = flag }, Cmd.none, [] )

        Open item ->
            let
                ( closed, closeCmd ) =
                    Popover.close model.popover

                ( next, cmd ) =
                    write ctx "/api/notifications/read" (E.object [ ( "ids", E.list E.int [ item.id ] ) ]) { model | popover = closed, items = markRead [ item.id ] model.items }
            in
            ( next
            , Cmd.batch [ Cmd.map PopoverMsg closeCmd, cmd ]
            , destination item |> Maybe.map (\route -> [ Go route ]) |> Maybe.withDefault []
            )

        MarkRead id ->
            let
                ( next, cmd ) =
                    write ctx "/api/notifications/read" (E.object [ ( "ids", E.list E.int [ id ] ) ]) { model | items = markRead [ id ] model.items }
            in
            ( next, cmd, [] )

        ReadAll ->
            let
                ( next, cmd ) =
                    write ctx "/api/notifications/read" (E.object [ ( "all", E.bool True ) ]) { model | items = Remote.map (List.map (\i -> { i | read = True })) model.items }
            in
            ( next, cmd, [] )

        Dismiss id ->
            let
                ( next, cmd ) =
                    write ctx ("/api/notifications/" ++ String.fromInt id ++ "/dismiss") (E.object []) { model | items = Remote.map (List.filter (\i -> i.id /= id)) model.items }
            in
            ( next, cmd, [] )

        Wrote (Ok unread) ->
            ( { model | unread = unread }, Cmd.none, [] )

        Wrote (Err failure) ->
            -- the list is asked again, so the screen shows what the server holds
            ( model
            , load ctx
            , if failure.status == 401 then
                [ SessionEnded ]

              else
                []
            )


markRead : List Int -> Remote (List Item) -> Remote (List Item)
markRead ids =
    Remote.map (List.map (\i -> { i | read = i.read || List.member i.id ids }))


{-| The page a notification is about, when it has one.
-}
destination : Item -> Maybe Route
destination item =
    case item.entity of
        "leave" ->
            Just (Route.LeaveRequest item.entityId)

        "employee" ->
            Just (Route.Employee item.entityId)

        _ ->
            Nothing



-- View


{-| The Live mark (a toggle that pauses the polling) and the bell with its panel.
-}
view : (Msg -> msg) -> Context -> Model -> List (Html msg)
view toMsg ctx model =
    List.map (Html.map toMsg) (parts ctx model)


parts : Context -> Model -> List (Html Msg)
parts ctx model =
    let
        lang =
            Ui.lang ctx
    in
    [ Button.view
        [ Button.ghost
        , Button.small
        , Button.id "live-toggle"
        , Button.settings ctx.settings
        , Button.pressed (not model.paused)
        , Button.icon
            (if model.paused then
                Icon.pause

             else
                Icon.circle
            )
        , Button.onClick TogglePause
        , Button.htmlAttrs
            [ Html.Attributes.title
                (if model.paused then
                    Copy.liveOff lang

                 else
                    Copy.liveOn lang
                )
            ]
        ]
        (Copy.liveOn lang)
    , bell ctx model
    ]


bell : Context -> Model -> Html Msg
bell ctx model =
    let
        lang =
            Ui.lang ctx

        label =
            Copy.bell lang
    in
    Popover.view PopoverMsg
        [ Popover.title label
        , Popover.alignEnd
        , Popover.width 400
        , Popover.closeButton
        , Popover.settings ctx.settings
        , Popover.customTrigger
            (\attrs ->
                Indicator.count
                    [ Indicator.tone Theme.Danger
                    , Indicator.max 99
                    , Indicator.id "bell-unread"
                    , Indicator.ariaLabel (Copy.bellCount lang model.unread)
                    , Indicator.settings ctx.settings
                    ]
                    model.unread
                    (Button.iconOnly
                        [ Button.ghost
                        , Button.small
                        , Button.settings ctx.settings
                        , Button.htmlAttrs (Html.Attributes.attribute "aria-describedby" "bell-unread" :: attrs)
                        ]
                        Icon.bell
                        label
                    )
            )
        ]
        model.popover
        label
        [ Center.view
            [ Center.id "bell-center"
            , Center.unreadOnly model.onlyUnread OnlyUnread
            , Center.unreadCount model.unread
            , Center.onOpen (\id -> openById id model)
            , Center.onRead MarkRead
            , Center.onDismiss Dismiss
            , Center.onReadAll (\_ -> ReadAll)
            , Center.onRetry Reload
            , Center.settings ctx.settings
            ]
            { label = label
            , ids = Ids.int
            , items = Remote.map (List.map (toNotification ctx)) model.items
            }
        ]


openById : Int -> Model -> Msg
openById id model =
    case Remote.toMaybe model.items |> Maybe.andThen (List.filter (\i -> i.id == id) >> List.head) of
        Just item ->
            Open item

        Nothing ->
            MarkRead id


toNotification : Context -> Item -> Center.Notification Int
toNotification ctx item =
    let
        lang =
            Ui.lang ctx
    in
    Center.notification
        { id = item.id
        , title = Copy.title lang item.kind item.params
        , body = Copy.body lang item.kind item.params
        , at = item.createdAt
        , unread = not item.read
        }


refreshOf : List String -> List Out
refreshOf named =
    if List.isEmpty named then
        []

    else
        [ RefreshPages named ]
