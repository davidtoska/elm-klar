module Page.Blocks.NotificationSettings exposing (Model, Msg, init, overlays, update, view)

{-| A settings card of switches that save at once: each switch shows a spinner
while it saves, a toast confirms, and a failed save puts the old value back and
says why under the switch.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Theme exposing (Tone(..))
import Klar.Toast as Toast
import Process
import Task


type alias Preference =
    { key : String, label : String, hint : String }


preferences : List Preference
preferences =
    [ { key = "mentions", label = "Mentions and replies", hint = "An email when someone mentions you or replies to your comment." }
    , { key = "digest", label = "Weekly digest", hint = "Open orders and overdue invoices, every Monday at 08:00." }
    , { key = "invoices", label = "Invoice reminders", hint = "Three days before an invoice to a customer is due." }
    , { key = "sms", label = "Text messages", hint = "Urgent alerts to your phone." }
    ]


type alias Model =
    { on : Dict String Bool
    , saving : Dict String Bool
    , errors : Dict String String
    , toasts : Toast.State Msg
    }


init : Model
init =
    { on = Dict.fromList [ ( "mentions", True ), ( "digest", True ), ( "invoices", False ), ( "sms", False ) ]
    , saving = Dict.empty
    , errors = Dict.empty
    , toasts = Toast.init "notification-toasts"
    }


type Msg
    = Switched Preference Bool
    | Saved Preference Bool (Result String ())
    | ToastMsg Toast.Msg


isOn : String -> Model -> Bool
isOn key model =
    Dict.get key model.on |> Maybe.withDefault False


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Switched preference value ->
            ( { model
                | on = Dict.insert preference.key value model.on
                , saving = Dict.insert preference.key True model.saving
                , errors = Dict.remove preference.key model.errors
              }
            , save preference value
            )

        Saved preference value (Ok ()) ->
            let
                ( toasts, cmd ) =
                    Toast.push
                        [ Toast.tone Success
                        , Toast.title "Saved"
                        , Toast.message
                            (if value then
                                preference.label ++ " turned on."

                             else
                                preference.label ++ " turned off."
                            )
                        ]
                        model.toasts
            in
            ( { model | saving = Dict.remove preference.key model.saving, toasts = toasts }, Cmd.map ToastMsg cmd )

        Saved preference value (Err reason) ->
            ( { model
                | on = Dict.insert preference.key (not value) model.on
                , saving = Dict.remove preference.key model.saving
                , errors = Dict.insert preference.key reason model.errors
              }
            , Cmd.none
            )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )


{-| Stands in for your request to the server. Here text messages need a phone
number first.
-}
save : Preference -> Bool -> Cmd Msg
save preference value =
    let
        answer =
            if preference.key == "sms" && value then
                Err "Add a mobile number to your profile first."

            else
                Ok ()
    in
    Process.sleep 700 |> Task.perform (\_ -> Saved preference value answer)


view : Settings -> Model -> Html Msg
view settings model =
    Card.view [ Card.title "Notifications", Card.subtitle "Choose what we email you about.", Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 5 ]
            (List.map
                (\preference ->
                    Switch.view
                        [ Switch.label preference.label
                        , Switch.hint preference.hint
                        , Switch.checked (isOn preference.key model)
                        , Switch.onCheck (Switched preference)
                        , Switch.loading (Dict.member preference.key model.saving)
                        , Switch.errorMaybe (Dict.get preference.key model.errors)
                        , Switch.controlAtEnd
                        , Switch.settings settings
                        ]
                )
                preferences
            )
        ]


{-| Give these to your `AppShell.overlays` or `Overlay.host`, once.
-}
overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    [ Toast.view ToastMsg [ Toast.settings settings ] model.toasts ]
