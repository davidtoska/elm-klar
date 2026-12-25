module Ask exposing (Msg, State, Words, init, open, overlay, update)

{-| One question before something that is hard to take back: Void an invoice, end a subscription,
remove a verified domain, rotate a key without an overlap. The state holds what is asked about, so
that `update` gives it back when, and only when, the person confirms:

    case Ask.update inner model.void of
        ( void, cmd, Just invoice ) ->
            -- confirmed

        ( void, cmd, Nothing ) ->
            -- still asking, or cancelled

-}

import Klar.ConfirmDialog as ConfirmDialog
import Klar.Locale as Locale
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type State a
    = State { dialog : ConfirmDialog.State, about : Maybe a }


type Msg
    = Dialog ConfirmDialog.Msg
    | Cancelled
    | Confirmed


{-| What the dialog says: the question (it names the thing), what happens, and the confirm button.
-}
type alias Words =
    { question : String
    , message : String
    , consequences : List String
    , confirm : String
    }


init : String -> State a
init id =
    State { dialog = ConfirmDialog.init id, about = Nothing }


{-| Ask about `about`. The first argument is the id of the button that opened it, where the focus
goes back; an empty one is the element that had the focus.
-}
open : String -> a -> State a -> ( State a, Cmd Msg )
open opener about (State state) =
    ConfirmDialog.open opener state.dialog
        |> Tuple.mapBoth (\dialog -> State { dialog = dialog, about = Just about }) (Cmd.map Dialog)


update : Msg -> State a -> ( State a, Cmd Msg, Maybe a )
update msg (State state) =
    let
        close answer =
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close state.dialog
            in
            ( State { dialog = dialog, about = Nothing }, Cmd.map Dialog cmd, answer )
    in
    case msg of
        Dialog inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner state.dialog
            in
            ( State { state | dialog = dialog }, Cmd.map Dialog cmd, Nothing )

        Cancelled ->
            close Nothing

        Confirmed ->
            close state.about


{-| For the page's `overlays`: nothing while nothing is asked.
-}
overlay : Settings -> (Msg -> msg) -> (a -> Words) -> State a -> List (Overlay msg)
overlay settings toMsg words (State state) =
    case state.about of
        Just about ->
            let
                { question, message, consequences, confirm } =
                    words about
            in
            [ ConfirmDialog.view (Dialog >> toMsg)
                [ ConfirmDialog.message message
                , ConfirmDialog.consequences consequences
                , ConfirmDialog.confirmLabel confirm
                , ConfirmDialog.cancelLabel (Locale.pick (Settings.locale settings) { nb = "Gå tilbake", en = "Go back" })
                , ConfirmDialog.tone Theme.Danger
                , ConfirmDialog.onConfirm (toMsg Confirmed)
                , ConfirmDialog.onCancel (toMsg Cancelled)
                , ConfirmDialog.settings settings
                ]
                state.dialog
                question
            ]

        Nothing ->
            []
