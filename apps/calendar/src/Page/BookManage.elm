module Page.BookManage exposing (Model, Msg, enter, init, update, view)

{-| One booking for the visitor who made it (E2), found by the secret of its link: when it is, another
time for it, or no booking at all.
-}

import Api
import Api.PublicBooking as Public exposing (Booking)
import Browser.Dom as Dom
import Context exposing (Visitor)
import Copy.Book as Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Klar.Theme as Theme
import Links
import Page.Book.Picker as Picker
import Task


{-| What the page says above the booking: it was moved, a time was taken, or a write failed.
-}
type Word
    = Silent
    | Moved
    | Taken
    | Wrong String


type alias Model =
    { token : String
    , booking : Remote Booking
    , picker : Picker.Model
    , moving : Bool
    , busy : Bool
    , word : Word
    , dialog : ConfirmDialog.State
    , keys : KlarApi.Keys
    }


type Msg
    = GotBooking String (Result Problem Booking)
    | Read
    | PickerMsg Picker.Msg
    | StartMove
    | StopMove
    | Move Int
    | GotMoved (KlarApi.Reply Booking)
    | AskCancel
    | DialogMsg ConfirmDialog.Msg
    | Cancel
    | Cancelled (KlarApi.Reply Booking)
    | NoOp


init : String -> Model
init seed =
    { token = ""
    , booking = Remote.NotAsked
    , picker = Picker.init
    , moving = False
    , busy = False
    , word = Silent
    , dialog = ConfirmDialog.init "book-cancel-dialog"
    , keys = KlarApi.keys (seed ++ "-book-manage")
    }


enter : String -> Model -> ( Model, Cmd Msg )
enter token model =
    ( { model | token = token, booking = Remote.Loading, picker = Picker.init, moving = False, busy = False, word = Silent }
    , Public.booking token (GotBooking token)
    )


{-| The picker is there from the start: it knows the clock of the visitor's zone.
-}
opened : Booking -> Model -> ( Model, Cmd Msg )
opened booking model =
    let
        ( picker, cmd ) =
            Picker.start { path = Public.slotsOfBooking model.token, first = booking.first, last = booking.last, zone = Just booking.zone, fallback = booking.zone }
    in
    ( { model | booking = Remote.Loaded booking, picker = picker, moving = False, busy = False }, Cmd.map PickerMsg cmd )


update : Visitor -> Msg -> Model -> ( Model, Cmd Msg )
update visitor msg model =
    let
        l =
            Settings.locale visitor.settings
    in
    case msg of
        GotBooking token result ->
            if token /= model.token then
                ( model, Cmd.none )

            else
                case result of
                    Ok booking ->
                        opened booking model

                    Err failure ->
                        ( { model | booking = Remote.Failed failure }, Cmd.none )

        Read ->
            enter model.token model

        PickerMsg inner ->
            Picker.update inner model.picker |> Tuple.mapBoth (\picker -> { model | picker = picker }) (Cmd.map PickerMsg)

        StartMove ->
            let
                ( picker, cmd ) =
                    Picker.refresh model.picker
            in
            -- The button goes away, and with it the one that cancels: neither the focus nor a second press may
            -- land there.
            ( { model | moving = True, word = Silent, picker = picker }, Cmd.batch [ Cmd.map PickerMsg cmd, focusOn "book-mover" ] )

        StopMove ->
            ( { model | moving = False, word = Silent }, focusOn "book-move" )

        Move ms ->
            Api.write (Public.move model.token { startMs = ms, zone = Picker.zoneName model.picker }) GotMoved model.keys
                |> Tuple.mapFirst (\keys -> { model | keys = keys, busy = True })

        GotMoved reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok booking ) ->
                    opened booking { model | word = Moved, keys = keys }
                        |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, focusOn "book-move" ])

                ( keys, Err failure ) ->
                    if KlarApi.code failure == "slotTaken" then
                        Picker.refresh model.picker
                            |> Tuple.mapBoth (\picker -> { model | busy = False, word = Taken, picker = picker, keys = keys }) (\cmd -> Cmd.batch [ Cmd.map PickerMsg cmd, focusOn "book-word" ])

                    else
                        ( { model | busy = False, word = Wrong (Api.message l failure) }, Cmd.none )

        AskCancel ->
            ConfirmDialog.open "book-cancel" model.dialog |> Tuple.mapBoth (\dialog -> { model | dialog = dialog }) (Cmd.map DialogMsg)

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> Tuple.mapBoth (\dialog -> { model | dialog = dialog }) (Cmd.map DialogMsg)

        Cancel ->
            Api.writeAnew (Public.cancel model.token) Cancelled model.keys
                |> Tuple.mapFirst (\keys -> { model | keys = keys, dialog = ConfirmDialog.setBusy model.dialog })

        Cancelled reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok booking ) ->
                    let
                        ( dialog, closing ) =
                            ConfirmDialog.close model.dialog
                    in
                    ( { model | booking = Remote.Loaded booking, dialog = dialog, moving = False, word = Silent, keys = keys }
                    , Cmd.batch [ Cmd.map DialogMsg closing, focusOn "book-again" ]
                    )

                ( keys, Err failure ) ->
                    ( { model | keys = keys, dialog = ConfirmDialog.setFailed failure model.dialog }, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


focusOn : String -> Cmd Msg
focusOn id =
    Task.attempt (\_ -> NoOp) (Dom.focus id)



-- VIEW


view : Visitor -> Model -> Html Msg
view visitor model =
    let
        settings =
            visitor.settings

        l =
            Settings.locale settings
    in
    Overlay.host
        { attributes = []
        , page =
            [ Settings.scope settings
                [ Html.main_ []
                    [ Layout.container [ Layout.maxWidth 880, Layout.padding 6 ]
                        (case model.booking of
                            Remote.Failed problem ->
                                if Remote.kind problem == Remote.notFound then
                                    [ StatusPage.view
                                        [ StatusPage.title (Copy.notHere l), StatusPage.description (Copy.notHereHelp l), StatusPage.standalone, StatusPage.settings settings ]
                                        StatusPage.pageNotFound
                                    ]

                                else
                                    [ StatusPage.view [ StatusPage.onRetry Read, StatusPage.settings settings ] (StatusPage.fromProblem problem) ]

                            _ ->
                                [ Layout.stack [ Layout.gap 5 ]
                                    (PageHeader.view (PageHeader.title (Copy.titleManage l) :: (Remote.toMaybe model.booking |> Maybe.map (\booking -> [ PageHeader.subtitle booking.title ]) |> Maybe.withDefault []))
                                        :: RemoteView.view [ RemoteView.id "book-manage-read", RemoteView.settings settings ] model.booking (viewBooking settings l model)
                                    )
                                ]
                        )
                    ]
                ]
            ]
        , overlays =
            [ ConfirmDialog.view DialogMsg
                [ ConfirmDialog.message (Copy.cancelHelp l (Remote.toMaybe model.booking |> Maybe.map .ownerName |> Maybe.withDefault ""))
                , ConfirmDialog.confirmLabel (Copy.confirmCancel l)
                , ConfirmDialog.cancelLabel (Copy.keep l)
                , ConfirmDialog.tone Theme.Danger
                , ConfirmDialog.onConfirm Cancel
                , ConfirmDialog.settings settings
                ]
                model.dialog
                (Copy.askCancel l)
            ]
        }


viewBooking : Settings -> Locale -> Model -> Booking -> List (Html Msg)
viewBooking settings l model booking =
    let
        filled text =
            if text == "" then
                Nothing

            else
                Just text
    in
    [ Layout.stack [ Layout.gap 5 ]
        [ word settings l model booking
        , Card.view []
            [ Layout.stack [ Layout.gap 4 ]
                [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                    [ DescriptionList.text (Copy.when l) (Picker.at settings model.picker booking.startMs)
                    , DescriptionList.text (Copy.yourZone l) (Picker.zoneName model.picker)
                    , DescriptionList.text (Copy.with l "" |> String.trim) booking.ownerName
                    , DescriptionList.maybe (Copy.place l) (filled booking.place)
                    , DescriptionList.text (Copy.name l) booking.name
                    , DescriptionList.text (Copy.email l) booking.email
                    , DescriptionList.maybe (Copy.note l) (filled booking.note) |> DescriptionList.fullWidth
                    ]
                , buttons settings l model booking
                ]
            ]
        , if model.moving then
            mover settings l model

          else
            Html.text ""
        ]
    ]


buttons : Settings -> Locale -> Model -> Booking -> Html Msg
buttons settings l model booking =
    Layout.row [ Layout.gap 2, Layout.wrap ]
        ((if booking.canMove && not model.moving then
            [ Button.view [ Button.primary, Button.id "book-move", Button.icon Icon.clock, Button.onClick StartMove, Button.settings settings ] (Copy.change l) ]

          else
            []
         )
            ++ (if booking.canCancel && not model.moving then
                    [ Button.view [ Button.danger, Button.id "book-cancel", Button.onClick AskCancel, Button.settings settings ] (Copy.cancel l) ]

                else
                    []
               )
            ++ (if booking.status == "cancelled" then
                    [ Button.view [ Button.primary, Button.id "book-again", Button.href (Link.internal (Links.publicPageHere booking.slug)), Button.settings settings ] (Copy.title l) ]

                else
                    []
               )
        )


word : Settings -> Locale -> Model -> Booking -> Html Msg
word settings l model booking =
    let
        say tone text =
            Alert.view [ Alert.tone tone, Alert.id "book-word", Alert.settings settings ] text
    in
    case ( booking.status, model.word ) of
        ( "cancelled", _ ) ->
            say Theme.Neutral (Copy.cancelled l ++ ". " ++ Copy.cancelledHelp l)

        ( "past", _ ) ->
            say Theme.Neutral (Copy.over l)

        ( _, Moved ) ->
            say Theme.Success (Copy.moved l (Picker.at settings model.picker booking.startMs))

        ( _, Taken ) ->
            say Theme.Warning (Copy.taken l)

        ( _, Wrong text ) ->
            say Theme.Danger text

        ( _, Silent ) ->
            Html.text ""


mover : Settings -> Locale -> Model -> Html Msg
mover settings l model =
    Card.view [ Card.id "book-mover", Card.title (Copy.change l), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Picker.view settings model.picker |> Html.map PickerMsg
            , Layout.row [ Layout.gap 2, Layout.wrap ]
                [ case model.picker.chosen of
                    Just ms ->
                        Button.view [ Button.primary, Button.id "book-move-confirm", Button.loading model.busy, Button.onClick (Move ms), Button.settings settings ]
                            (Copy.confirmMove l (Picker.at settings model.picker ms))

                    Nothing ->
                        Html.text ""
                , Button.view [ Button.id "book-move-stop", Button.onClick StopMove, Button.settings settings ] (Copy.stay l)
                ]
            ]
        ]
