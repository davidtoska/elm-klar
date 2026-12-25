module SecretDialog exposing (Msg, State, init, isOpen, open, overlay, update)

{-| A secret that is shown once: a key rotated without a page of its own, a webhook's signing
secret. The dialog does not go away with `Escape`, the backdrop or the close button before the person
has ticked that the secret is stored; trying to close it says so. Nothing of the secret is kept when
the dialog closes.
-}

import Copy.Keys as Texts
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.CopyField as CopyField
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Ports


type State
    = State
        { prefix : String
        , modal : Modal.State
        , field : CopyField.State
        , secret : Maybe String
        , stored : Bool
        , reminded : Bool
        }


type Msg
    = ModalMsg Modal.Msg
    | FieldMsg CopyField.Msg
    | Stored Bool
    | Close


{-| The ids are made from the prefix: `api-key-secret-dialog`, `api-key-secret-stored`,
`api-key-secret-close`.
-}
init : String -> State
init prefix =
    State
        { prefix = prefix
        , modal = Modal.init (prefix ++ "-secret-dialog")
        , field = CopyField.init (prefix ++ "-secret")
        , secret = Nothing
        , stored = False
        , reminded = False
        }


isOpen : State -> Bool
isOpen (State state) =
    state.secret /= Nothing


open : String -> State -> ( State, Cmd Msg )
open secret (State state) =
    Modal.open "" state.modal
        |> Tuple.mapBoth (\modal -> State { state | modal = modal, secret = Just secret, stored = False, reminded = False }) (Cmd.map ModalMsg)


update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    case msg of
        ModalMsg inner ->
            Modal.update inner state.modal
                |> Tuple.mapBoth (\modal -> State { state | modal = modal }) (Cmd.map ModalMsg)

        FieldMsg inner ->
            CopyField.update Ports.copyToClipboard inner state.field
                |> Tuple.mapBoth (\field -> State { state | field = field }) (Cmd.map FieldMsg)

        Stored value ->
            ( State { state | stored = value, reminded = False }, Cmd.none )

        Close ->
            if state.stored then
                Modal.close state.modal
                    |> Tuple.mapBoth (\modal -> State { state | modal = modal, secret = Nothing }) (Cmd.map ModalMsg)

            else
                ( State { state | reminded = True }, Cmd.none )


overlay : Settings -> (Msg -> msg) -> { title : String, intro : String, label : String } -> State -> List (Overlay msg)
overlay settings toMsg words (State state) =
    let
        locale =
            Settings.locale settings
    in
    case state.secret of
        Just secret ->
            [ Modal.view (ModalMsg >> toMsg)
                [ Modal.small
                , Modal.onRequestClose (toMsg Close)
                , Modal.footer
                    [ Button.view [ Button.primary, Button.id (state.prefix ++ "-secret-close"), Button.onClick (toMsg Close), Button.settings settings ] (Texts.doneLabel locale) ]
                , Modal.settings settings
                ]
                state.modal
                words.title
                [ Layout.stack [ Layout.gap 3 ]
                    [ Text.caption words.intro
                    , CopyField.view (FieldMsg >> toMsg) [ CopyField.label words.label, CopyField.settings settings ] secret state.field
                    , Checkbox.view
                        [ Checkbox.id (state.prefix ++ "-secret-stored")
                        , Checkbox.label (Texts.secretStored locale)
                        , Checkbox.checked state.stored
                        , Checkbox.onCheck (Stored >> toMsg)
                        , Checkbox.errorMaybe
                            (if state.reminded then
                                Just (Texts.secretStoreFirst locale)

                             else
                                Nothing
                            )
                        ]
                    ]
                ]
            ]

        Nothing ->
            []
