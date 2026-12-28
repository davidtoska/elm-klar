module Live exposing (Model, Msg, Outcome(..), init, subscriptions, toggle, update, view)

{-| The "Live" mark of the header and the poll behind it (COMMON 1.17): every 10 seconds `GET /api/changes`
answers the server's clock, which Main uses to keep the offset right (so a server on a virtual clock and a
browser on the real date agree on what "the last hour" is). The person can pause it.
-}

import Api
import Copy.Observe as Copy
import Html exposing (Html)
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Time


type alias Model =
    { running : Bool, latest : Int }


type Msg
    = Poll Time.Posix
    | Got (Result Remote.Problem ( Int, Time.Posix ))


type Outcome
    = Quiet
    | Clock Time.Posix
    | Ended


init : Model
init =
    { running = True, latest = 0 }


toggle : Model -> Model
toggle model =
    { model | running = not model.running }


subscriptions : Model -> Sub Msg
subscriptions model =
    if model.running then
        Time.every 10000 Poll

    else
        Sub.none


update : Locale -> Msg -> Model -> ( Model, Cmd Msg, Outcome )
update locale msg model =
    case msg of
        Poll _ ->
            ( model
            , Api.get locale
                ("/changes?since=" ++ String.fromInt model.latest)
                (D.map2 Tuple.pair (D.field "latest" D.int) (D.field "now" Api.moment))
                Got
            , Quiet
            )

        Got (Ok ( latest, now )) ->
            ( { model | latest = latest }, Cmd.none, Clock now )

        Got (Err failure) ->
            ( model
            , Cmd.none
            , if KlarApi.sessionEnded failure then
                Ended

              else
                Quiet
            )


view : Settings -> msg -> Model -> Html msg
view settings onToggle model =
    Button.view
        [ Button.id "live-mark"
        , Button.ghost
        , Button.small
        , Button.icon
            (if model.running then
                Icon.activity

             else
                Icon.pause
            )
        , Button.pressed model.running
        , Button.onClick onToggle
        , Button.settings settings
        ]
        (Copy.liveMark (Settings.locale settings) model.running)
