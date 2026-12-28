module Page.MfaEnrol exposing (Model, Msg, init, update, view)

{-| Second factor (screen 41, E2). Two steps share the page: `enrol` (the policy requires a
second factor and the person has none: the secret is shown once, with the current code under a
"Demo" label, and six digits in a `PinInput` finish it) and `code` (asked after the password).
Main shows it in place of every other page while the session says so.
-}

import Api
import Browser.Navigation as Navigation
import Context exposing (Context, Out(..))
import Copy.Security as Texts
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.CodeBlock as CodeBlock
import Klar.Layout as Layout
import Klar.PinInput as PinInput
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Transport
import Ui


type alias Started =
    { secret : String
    , demoCode : Maybe String
    }


type alias Model =
    { started : Maybe Started
    , pin : PinInput.State
    , busy : Bool
    , error : Maybe String
    , keys : KlarApi.Keys
    }


type Msg
    = Start
    | GotStart (KlarApi.Reply Started)
    | PinMsg PinInput.Msg
    | Submit
    | Done (KlarApi.Reply ())


init : Model
init =
    { started = Nothing
    , pin = PinInput.init "mfa-code" |> PinInput.setKind PinInput.digits |> PinInput.setLength 6
    , busy = False
    , error = Nothing
    , keys = KlarApi.keys ""
    }


startedDecoder : Decoder Started
startedDecoder =
    Decode.map2 Started
        (Decode.field "secret" Decode.string)
        (Decode.field "demoCode" (Decode.nullable Decode.string))


post : Context -> Model -> String -> Encode.Value -> ( Model, Cmd Msg )
post context model path body =
    let
        ( keys, request ) =
            Context.write context { method = "POST", url = path, body = Just body } (Decode.succeed ()) model.keys
    in
    ( { model | busy = True, keys = keys, error = Nothing }, Transport.send (Settings.locale context.settings) request Done )


submit : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
submit context state model =
    case ( model.busy, PinInput.value model.pin ) of
        ( False, Just code ) ->
            let
                path =
                    if state == "code" then
                        "/api/session/mfa"

                    else
                        "/api/mfa/enrol"

                ( next, cmd ) =
                    post context model path (Encode.object [ ( "code", Encode.string code ) ])
            in
            ( next, cmd, [] )

        _ ->
            ( model, Cmd.none, [] )


update : Context -> String -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context state msg model =
    case msg of
        Start ->
            let
                ( keys, request ) =
                    Context.writeAnew context { method = "POST", url = "/api/mfa/enrol", body = Just (Encode.object []) } startedDecoder model.keys
            in
            ( { model | busy = True, keys = keys }
            , Transport.send (Settings.locale context.settings) request GotStart
            , []
            )

        GotStart reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok started ->
                    ( { settled | started = Just started }, Cmd.none, [] )

                Err failure ->
                    ( settled, Cmd.none, [ Notify Theme.Danger (Api.message (Settings.locale context.settings) failure) ] )

        PinMsg inner ->
            let
                ( pin, cmd ) =
                    PinInput.update inner model.pin

                changed =
                    { model | pin = pin, error = Nothing }
            in
            if PinInput.isComplete pin && not (PinInput.isComplete model.pin) then
                let
                    ( next, submitCmd, out ) =
                        submit context state changed
                in
                ( next, Cmd.batch [ Cmd.map PinMsg cmd, submitCmd ], out )

            else
                ( changed, Cmd.map PinMsg cmd, [] )

        Submit ->
            submit context state model

        Done reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok () ->
                    ( settled, Navigation.load "/", [] )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else
                        ( { settled | error = Just (Api.message (Settings.locale context.settings) failure), pin = PinInput.clear model.pin }, Cmd.none, [ FocusOn "mfa-code" ] )


view : Context -> String -> Model -> { header : Html Msg, body : Html Msg }
view context state model =
    let
        locale =
            Settings.locale context.settings

        title =
            if state == "code" then
                Texts.codeTitle locale

            else
                Texts.enrolTitle locale

        pinView =
            Layout.stack [ Layout.gap 3 ]
                [ PinInput.view PinMsg
                    [ PinInput.label (Texts.codeLabel locale)
                    , PinInput.errorMaybe model.error
                    , PinInput.settings context.settings
                    ]
                    model.pin
                , Button.view [ Button.primary, Button.id "mfa-submit", Button.loading model.busy, Button.onClick Submit, Button.settings context.settings ] (Texts.verifyCode locale)
                ]

        content =
            if state == "code" then
                [ pinView ]

            else
                case model.started of
                    Nothing ->
                        [ Text.paragraph (Texts.enrolIntro locale)
                        , Button.view [ Button.primary, Button.id "mfa-start", Button.loading model.busy, Button.onClick Start, Button.settings context.settings ] (Texts.startEnrol locale)
                        ]

                    Just started ->
                        [ Text.paragraph (Texts.enrolIntro locale)
                        , CodeBlock.view [ CodeBlock.settings context.settings ] { id = "mfa-secret", label = Texts.secretLabel locale, source = started.secret }
                        , case started.demoCode of
                            Just code ->
                                Layout.stack [ Layout.id "mfa-demo" ] [ Text.caption (Texts.demoLabel locale code) ]

                            Nothing ->
                                Layout.stack [] []
                        , pinView
                        ]
    in
    { header = Ui.pageHeader { title = title, subtitle = "", actions = [] }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ Card.view [ Card.title title ] [ Layout.stack [ Layout.gap 3, Layout.id "mfa-page" ] content ] ]
    }
