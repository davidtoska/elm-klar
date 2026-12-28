module Page.Rooms.Display exposing (Model, Msg, enter, init, quietly, subscriptions, update, view)

{-| The display at the door of a room (screen X6, E3): free or busy and until when, what comes next, and
for those who decide over the rooms two buttons. It is drawn without the app shell, in high contrast.

It is read again when others changed an event, and every minute, so that a display that hangs for weeks
finds the next day and comes back after a lost connection. In between the page's own clock moves it on.

-}

import Api
import Api.Door as DoorApi exposing (Booking, Door)
import Context exposing (Context, Out)
import Copy.Door as Copy
import Copy.Rooms
import Door
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Klar.Theme as Theme
import Time


type alias Model =
    { id : String
    , door : Remote Door
    , ahead : Int -- how far the server's clock is ahead of the page's, in milliseconds
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    , sending : Maybe Action
    , said : Maybe ( Theme.Tone, Said )
    }


type Action
    = CheckIn Int
    | BookNow


type Said
    = Done Action
    | Refused String


type Msg
    = Got (Result Problem Door)
    | Again
    | Press Action
    | Sent Action (KlarApi.Reply ())
    | Quiet


init : String -> Model
init seed =
    { id = "", door = Remote.NotAsked, ahead = 0, keys = KlarApi.keys (seed ++ "-door"), openings = KlarApi.keys (seed ++ "-door-openings"), sending = Nothing, said = Nothing }


enter : String -> Model -> ( Model, Cmd Msg )
enter id model =
    let
        fresh =
            init ""
    in
    ( { fresh | id = id, keys = model.keys, openings = model.openings, door = Remote.Loading }, DoorApi.fetch id Got )


{-| Reads the bookings again without dimming the page.
-}
quietly : Model -> ( Model, Cmd Msg )
quietly model =
    ( model, DoorApi.fetch model.id Got )


subscriptions : Sub Msg
subscriptions =
    Time.every 60000 (\_ -> Again)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got (Ok door) ->
            if door.id == model.id then
                let
                    next =
                        { model | door = Remote.Loaded door, ahead = door.nowMs - Time.posixToMillis ctx.now }

                    ( openings, keys ) =
                        KlarApi.newKeys model.openings
                in
                ( case Door.state door.nowMs door.bookings of
                    Door.Busy _ ->
                        -- The room is taken: the next booking of it is a new wish, not the last one again.
                        if model.sending == Nothing then
                            { next | openings = openings, keys = keys }

                        else
                            next

                    Door.Free _ ->
                        next
                , Cmd.none
                , []
                )

            else
                ( model, Cmd.none, [] )

        Got (Err failure) ->
            ( { model | door = Remote.settle model.door (Err failure) }, Cmd.none, [] )

        Again ->
            ( model, DoorApi.fetch model.id Got, [] )

        Press action ->
            if model.sending /= Nothing then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, cmd ) =
                        case action of
                            CheckIn startMs ->
                                Api.writeAnew (DoorApi.checkIn model.id startMs) (Sent action) model.keys

                            BookNow ->
                                Api.write (DoorApi.bookNow model.id) (Sent action) model.keys
                in
                ( { model | keys = keys, sending = Just action, said = Nothing }, cmd, [] )

        Sent action reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            ( { model
                | keys = keys
                , sending = Nothing
                , said =
                    Just
                        (case result of
                            Ok () ->
                                ( Theme.Success, Done action )

                            Err failure ->
                                ( Theme.Danger, Refused (Api.message (Context.locale ctx) failure) )
                        )
              }
            , DoorApi.fetch model.id Got
            , []
            )

        Quiet ->
            ( { model | said = Nothing }, Cmd.none, [] )


view : Context -> Model -> Html Msg
view ctx model =
    Html.main_ []
        [ Layout.container [ Layout.maxWidth 880, Layout.padding 8 ]
            [ Layout.stack [ Layout.gap 6 ]
                (RemoteView.view [ RemoteView.id "door-read", RemoteView.onRetry Again, RemoteView.settings ctx.settings ]
                    model.door
                    (viewDoor ctx model)
                )
            ]
        ]


viewDoor : Context -> Model -> Door -> List (Html Msg)
viewDoor ctx model door =
    let
        l =
            Context.locale ctx

        now =
            Time.posixToMillis ctx.now + model.ahead

        ( status, title ) =
            case Door.state now door.bookings of
                Door.Busy booking ->
                    ( Copy.busyUntil l booking.to, Just booking )

                Door.Free (Just booking) ->
                    ( Copy.freeUntil l booking.from, Nothing )

                Door.Free Nothing ->
                    ( Copy.free l, Nothing )
    in
    [ Layout.stack [ Layout.gap 1 ]
        [ Text.title door.name
        , Text.paragraph (door.site ++ " · " ++ Copy.Rooms.floorName l door.floor ++ " · " ++ Copy.Rooms.seats l door.capacity)
        ]
    , Card.view []
        [ Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.id "door-state" ] [ Text.figure status ]
            , case title of
                Just booking ->
                    Layout.row [ Layout.gap 3, Layout.wrap ]
                        (Text.strong (titleOf ctx booking)
                            :: (if booking.checkedIn then
                                    [ Badge.view [ Badge.tone Theme.Success, Badge.settings ctx.settings ] (Copy.checkedIn l) ]

                                else
                                    []
                               )
                        )

                Nothing ->
                    Html.text ""
            ]
        ]
    , viewSaid ctx model
    , if List.member "room.decide" ctx.permissions then
        viewButtons ctx model now door

      else
        Html.text ""
    , Card.view [ Card.title (Copy.next l) ]
        [ case List.take 2 (Door.coming now door.bookings) of
            [] ->
                Text.paragraph (Copy.noMore l)

            bookings ->
                ListItem.list [ ListItem.ariaLabel (Copy.next l) ]
                    (List.map (\booking -> ListItem.view [ ListItem.secondary (booking.from ++ "–" ++ booking.to) ] (titleOf ctx booking)) bookings)
        ]
    ]


viewButtons : Context -> Model -> Int -> Door -> Html Msg
viewButtons ctx model now door =
    let
        l =
            Context.locale ctx

        arriving =
            Door.arriving now door.bookings

        free =
            Door.mayBook now door.bookings
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.gap 3, Layout.wrap ]
            [ Button.view
                [ Button.id "door-check-in"
                , Button.size Theme.Large
                , Button.primary
                , Button.icon Icon.check
                , Button.onClick (Maybe.map (.startMs >> CheckIn >> Press) arriving |> Maybe.withDefault Quiet)
                , Button.disabled (arriving == Nothing)
                , Button.loading (Maybe.map isCheckIn model.sending == Just True)
                , Button.settings ctx.settings
                ]
                (Copy.checkIn l)
            , Button.view
                [ Button.id "door-book"
                , Button.size Theme.Large
                , Button.icon Icon.plus
                , Button.onClick (Press BookNow)
                , Button.disabled (not free)
                , Button.loading (model.sending == Just BookNow)
                , Button.settings ctx.settings
                ]
                (Copy.bookNow l)
            ]
        , Text.paragraph
            (case arriving of
                Just booking ->
                    Copy.come l booking.from

                Nothing ->
                    if free then
                        Copy.checkInHelp l

                    else
                        Copy.fits l
            )
        ]


isCheckIn : Action -> Bool
isCheckIn action =
    action /= BookNow


viewSaid : Context -> Model -> Html Msg
viewSaid ctx model =
    case model.said of
        Nothing ->
            Html.text ""

        Just ( tone, said ) ->
            Alert.view [ Alert.id "door-said", Alert.tone tone, Alert.onDismiss Quiet, Alert.settings ctx.settings ]
                (case said of
                    Done BookNow ->
                        Copy.booked (Context.locale ctx)

                    Done (CheckIn _) ->
                        Copy.welcome (Context.locale ctx)

                    Refused reason ->
                        reason
                )


titleOf : Context -> Booking -> String
titleOf ctx booking =
    if booking.title == "" then
        Copy.private (Context.locale ctx)

    else
        booking.title
