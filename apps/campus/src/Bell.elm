module Bell exposing (Msg, Out(..), State, init, start, subscription, update, view)

{-| The bell of the staff (S21): the unread count on the button, the notifications in a popover,
and the Live mark that pauses the asking. The server owns the rows; the bell asks again every ten
seconds and after each change it makes.
-}

import Api
import Context
import Html exposing (Html)
import Html.Attributes
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Date as Date
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Indicator as Indicator
import Klar.Locale as Locale
import Klar.NotificationCenter as Notifications
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Task
import Time


type alias Item =
    { id : Int, at : Time.Posix, title : String, body : String, link : String, read : Bool }


type alias State =
    { popover : Popover.State
    , items : Remote (List Item)
    , unread : Int
    , unreadOnly : Bool
    , tick : Int
    , sent : Int
    , latest : Maybe Int
    , paused : Bool
    }


{-| What the bell asks of the shell: the audit trail moved, or a notification's link was opened.
-}
type Out
    = Moved
    | OpenLink String


type Msg
    = PopoverMsg Popover.Msg
    | Poll Time.Posix
    | Got (Result Api.Failure ( List Item, Int ))
    | Read (List Int)
    | Dismiss Int
    | Changed (Result Api.Failure ())
    | UnreadOnly Bool
    | Retry
    | GotChanges (Result Api.Failure Int)
    | OpenItem Int
    | TogglePaused


init : State
init =
    { popover = Popover.init "bell-popover"
    , items = Remote.NotAsked
    , unread = 0
    , unreadOnly = False
    , tick = 0
    , sent = 0
    , latest = Nothing
    , paused = False
    }


itemDecoder : Decoder Item
itemDecoder =
    Decode.map6 Item
        (Decode.field "id" Decode.int)
        (Decode.field "at" Decode.string |> Decode.map (\s -> Date.posixFromIso s |> Maybe.withDefault (Time.millisToPosix 0)))
        (Decode.field "title" Decode.string)
        (Decode.field "body" Decode.string)
        (Decode.field "link" Decode.string)
        (Decode.field "read" Decode.bool)


answerDecoder : Decoder ( List Item, Int )
answerDecoder =
    Decode.map2 Tuple.pair (Decode.field "items" (Decode.list itemDecoder)) (Decode.field "unread" Decode.int)


load : Settings -> Cmd Msg
load settings =
    Api.get (Context.language settings) "/api/notifications" answerDecoder Got


changes : Settings -> Maybe Int -> Cmd Msg
changes settings latest =
    Api.get (Context.language settings) ("/api/changes?since=" ++ String.fromInt (Maybe.withDefault 0 latest)) (Decode.field "latest" Decode.int) GotChanges


{-| The first read, when the person has signed in.
-}
start : Settings -> Cmd Msg
start settings =
    Cmd.batch [ load settings, changes settings Nothing, Task.perform Poll Time.now ]


subscription : State -> Sub Msg
subscription state =
    if state.paused then
        Sub.none

    else
        Time.every 10000 Poll


change : Settings -> State -> String -> List ( String, Encode.Value ) -> ( State, Cmd Msg )
change settings state path body =
    ( { state | sent = state.sent + 1 }
    , Api.request
        { language = Context.language settings
        , method = "POST"
        , path = path
        , key = "bell-" ++ String.fromInt state.tick ++ "-" ++ String.fromInt state.sent
        , body = Just (Encode.object body)
        , decoder = Decode.succeed ()
        , toMsg = Changed
        }
    )


{-| The third part says what the shell should do: follow the audit trail, or open a link.
-}
update : Settings -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update settings msg state =
    case msg of
        GotChanges (Ok latest) ->
            ( { state | latest = Just latest }
            , Cmd.none
            , if Maybe.withDefault latest state.latest < latest then
                Just Moved

              else
                Nothing
            )

        GotChanges (Err _) ->
            ( state, Cmd.none, Nothing )

        OpenItem id ->
            case List.filter (\i -> i.id == id) (Remote.toMaybe state.items |> Maybe.withDefault []) of
                item :: _ ->
                    let
                        ( next, cmd ) =
                            updateOwn settings (Read [ id ]) state
                    in
                    ( next, cmd, Just (OpenLink item.link) )

                [] ->
                    ( state, Cmd.none, Nothing )

        _ ->
            updateOwn settings msg state
                |> (\( next, cmd ) -> ( next, cmd, Nothing ))


updateOwn : Settings -> Msg -> State -> ( State, Cmd Msg )
updateOwn settings msg state =
    case msg of
        PopoverMsg inner ->
            let
                ( popover, cmd ) =
                    Popover.update inner state.popover
            in
            ( { state | popover = popover }, Cmd.map PopoverMsg cmd )

        Poll now ->
            ( { state | tick = Time.posixToMillis now }, Cmd.batch [ load settings, changes settings state.latest ] )

        Got (Ok ( items, unread )) ->
            ( { state | items = Remote.settle state.items (Ok items), unread = unread }, Cmd.none )

        Got (Err failure) ->
            ( { state | items = Remote.settle state.items (Err (Api.toProblem failure)) }, Cmd.none )

        Read ids ->
            let
                ( next, cmd ) =
                    change settings state "/api/notifications/read" [ ( "ids", Encode.list Encode.int ids ) ]
            in
            ( { next
                | items = Remote.map (List.map (\i -> { i | read = i.read || List.member i.id ids })) next.items
                , unread = max 0 (next.unread - List.length (List.filter (\i -> not i.read && List.member i.id ids) (Remote.toMaybe next.items |> Maybe.withDefault [])))
              }
            , cmd
            )

        Dismiss id ->
            change settings state "/api/notifications/dismiss" [ ( "ids", Encode.list Encode.int [ id ] ) ]

        Changed _ ->
            ( state, load settings )

        UnreadOnly flag ->
            ( { state | unreadOnly = flag }, Cmd.none )

        Retry ->
            ( { state | items = Remote.refresh state.items }, load settings )

        TogglePaused ->
            ( { state | paused = not state.paused }
            , if state.paused then
                Cmd.batch [ load settings, changes settings state.latest ]

              else
                Cmd.none
            )

        GotChanges _ ->
            ( state, Cmd.none )

        OpenItem _ ->
            ( state, Cmd.none )


view : Settings -> State -> Html Msg
view settings state =
    let
        locale =
            Settings.locale settings
    in
    Html.div
        [ Html.Attributes.style "display" "flex"
        , Html.Attributes.style "align-items" "center"
        , Html.Attributes.style "gap" "0.25rem"
        ]
        [ Button.view
            [ Button.ghost
            , Button.small
            , Button.settings settings
            , Button.pressed (not state.paused)
            , Button.onClick TogglePaused
            , Button.htmlAttrs [ Html.Attributes.id "live-toggle" ]
            ]
            (if state.paused then
                Locale.pick locale { nb = "Pauset", en = "Paused" }

             else
                "Live"
            )
        , bell settings state
        ]


bell : Settings -> State -> Html Msg
bell settings state =
    let
        locale =
            Settings.locale settings

        label =
            Locale.pick locale { nb = "Varsler", en = "Notifications" }

        trigger attrs =
            Indicator.count [ Indicator.round, Indicator.id "bell-unread", Indicator.settings settings ]
                state.unread
                (Button.iconOnly
                    [ Button.ghost
                    , Button.htmlAttrs (attrs ++ [ Html.Attributes.id "bell-button", Html.Attributes.attribute "aria-describedby" "bell-unread" ])
                    ]
                    Icon.bell
                    label
                )
    in
    Popover.view PopoverMsg
        [ Popover.customTrigger trigger, Popover.title label, Popover.closeButton, Popover.width 380, Popover.alignEnd, Popover.settings settings ]
        state.popover
        label
        [ Notifications.view
            [ Notifications.id "bell-center"
            , Notifications.unreadOnly state.unreadOnly UnreadOnly
            , Notifications.unreadCount state.unread
            , Notifications.onOpen OpenItem
            , Notifications.onRead (\id -> Read [ id ])
            , Notifications.onReadAll Read
            , Notifications.onDismiss Dismiss
            , Notifications.onRetry Retry
            , Notifications.settings settings
            ]
            { label = label
            , ids = Ids.int
            , items =
                Remote.map
                    (List.map (\i -> Notifications.notification { id = i.id, title = i.title, body = i.body, at = i.at, unread = not i.read }))
                    state.items
            }
        ]
