module Paging exposing (Model, Msg, banner, bell, init, load, subscriptions, titlePrefix, update)

{-| The shell's paging signals (plan S19, section 7): the banner with Acknowledge while pages wait for the
signed-in person, the `(1) Paged` prefix of the document title, and the bell (`Indicator.count`) that opens
the notification inbox in a `Popover`. Polls `/overview/me` and `/notifications` every ten seconds.
-}

import Api exposing (Failure)
import Context exposing (Out(..))
import Copy.Paging as Copy
import Html exposing (Html)
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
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
import Route
import Time


type alias Paged =
    { number : Int, title : String }


type alias Note =
    { id : Int, title : String, body : String, entity : String, entityId : String, at : Time.Posix, read : Bool }


type alias Model =
    { pages : List Paged
    , notes : Remote (List Note)
    , unread : Int
    , acking : Maybe Int
    , popover : Popover.State
    }


type Msg
    = Poll
    | GotMe (Result Failure (List Paged))
    | GotNotes (Result Failure ( List Note, Int ))
    | Ack Int
    | Acked Int (Result Failure ())
    | PopoverMsg Popover.Msg
    | Open Int
    | Read (List Int)
    | Dismiss Int
    | Saved (Result Failure ())


init : Model
init =
    { pages = [], notes = Remote.Loading, unread = 0, acking = Nothing, popover = Popover.init "bell" }


load : Locale -> Cmd Msg
load l =
    Cmd.batch
        [ Api.get l "/overview/me" (D.field "pages" (D.list (D.map2 Paged (D.field "number" D.int) (D.field "title" D.string)))) GotMe
        , Api.get l "/notifications" (D.map2 Tuple.pair (D.field "items" (D.list noteDecoder)) (D.field "unread" D.int)) GotNotes
        ]


noteDecoder : D.Decoder Note
noteDecoder =
    D.map7 Note
        (D.field "id" D.int)
        (D.field "title" D.string)
        (D.field "body" D.string)
        (D.field "entity" D.string)
        (D.field "entityId" D.string)
        (D.field "at" Api.moment)
        (D.field "read" D.bool)


subscriptions : Sub Msg
subscriptions =
    Time.every 10000 (\_ -> Poll)


ended : Result Failure a -> List Out
ended result =
    case result of
        Err failure ->
            if Api.endsSession failure then
                [ SessionEnded ]

            else
                []

        Ok _ ->
            []


update : Locale -> String -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update l key msg model =
    case msg of
        Poll ->
            ( model, load l, [] )

        GotMe result ->
            ( { model | pages = Result.withDefault model.pages result }, Cmd.none, ended result )

        GotNotes result ->
            case result of
                Ok ( notes, unread ) ->
                    ( { model | notes = Remote.Loaded notes, unread = unread }, Cmd.none, [] )

                Err failure ->
                    ( { model | notes = Remote.settle model.notes (Err (Api.toProblem failure)) }, Cmd.none, ended result )

        Ack number ->
            ( { model | acking = Just number }
            , Api.send l "POST" ("/incidents/" ++ String.fromInt number ++ "/ack") key (Just (E.object [ ( "force", E.bool False ) ])) (D.succeed ()) (Acked number)
            , []
            )

        Acked number result ->
            ( { model | acking = Nothing, pages = List.filter (\p -> p.number /= number) model.pages }
            , load l
            , case result of
                Ok _ ->
                    [ Notify Success (Copy.acknowledged l number) ]

                Err failure ->
                    if Api.endsSession failure then
                        [ SessionEnded ]

                    else
                        [ Notify Danger failure.message ]
            )

        PopoverMsg inner ->
            let
                ( popover, cmd ) =
                    Popover.update inner model.popover
            in
            ( { model | popover = popover }, Cmd.map PopoverMsg cmd, [] )

        Open id ->
            let
                note =
                    Remote.withDefault [] model.notes |> List.filter (\n -> n.id == id) |> List.head

                ( popover, cmd ) =
                    Popover.close model.popover

                ( read, readCmd ) =
                    markRead l key [ id ] { model | popover = popover }
            in
            ( read
            , Cmd.batch [ Cmd.map PopoverMsg cmd, readCmd ]
            , case Maybe.andThen (\n -> String.toInt n.entityId |> Maybe.map (\number -> ( n.entity, number ))) note of
                Just ( "incident", number ) ->
                    [ Go (Route.Incident number) ]

                Just ( "error", number ) ->
                    [ Go (Route.Error number) ]

                Just ( "postmortem", number ) ->
                    [ Go (Route.Postmortem number) ]

                _ ->
                    []
            )

        Read ids ->
            markRead l key ids model |> (\( m, c ) -> ( m, c, [] ))

        Dismiss id ->
            ( { model | notes = Remote.map (List.filter (\n -> n.id /= id)) model.notes }
            , Api.send l "POST" ("/notifications/" ++ String.fromInt id ++ "/dismiss") key Nothing (D.succeed ()) Saved
            , []
            )

        Saved result ->
            ( model, load l, ended result )


{-| Marks notifications read at once (the count drops by the unread ones among them) and tells the server.
-}
markRead : Locale -> String -> List Int -> Model -> ( Model, Cmd Msg )
markRead l key ids model =
    let
        fresh =
            Remote.withDefault [] model.notes |> List.filter (\n -> List.member n.id ids && not n.read) |> List.length
    in
    ( { model
        | notes = Remote.map (List.map (\n -> { n | read = n.read || List.member n.id ids })) model.notes
        , unread = max 0 (model.unread - fresh)
      }
    , Api.send l "POST" "/notifications/read" key (Just (E.object [ ( "ids", E.list E.int ids ) ])) (D.succeed ()) Saved
    )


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
                            , Button.onClick (Ack p.number)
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
    in
    Popover.view PopoverMsg
        [ Popover.customTrigger
            (\attrs ->
                Indicator.count [ Indicator.tone Danger, Indicator.id "bell-unread", Indicator.settings settings ]
                    model.unread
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
            , Notifications.unreadCount model.unread
            , Notifications.onOpen Open
            , Notifications.onRead (\id -> Read [ id ])
            , Notifications.onReadAll Read
            , Notifications.onDismiss Dismiss
            , Notifications.onRetry Poll
            , Notifications.settings settings
            ]
            { label = Copy.notifications l
            , ids = Ids.int
            , items =
                Remote.map
                    (List.map (\n -> Notifications.notification { id = n.id, title = n.title, body = n.body, at = n.at, unread = not n.read }))
                    model.notes
            }
        ]
