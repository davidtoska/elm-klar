module Main exposing (main)

{-| Pulse, slice S2: sign-in and a signed-in placeholder. Slice S4 replaces this module.
-}

import Browser
import Dict exposing (Dict)
import Html exposing (Html)
import Http
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.PasswordInput as PasswordInput
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme


type alias Failure =
    { message : String, fields : Dict String String }


type alias Session =
    { name : String, role : String, title : String, permissions : List String, preferences : D.Value }


type alias DemoUser =
    { name : String, email : String, role : String }


type Auth
    = Checking
    | SignedOut
    | SignedIn Session


type alias Model =
    { seed : String
    , counter : Int
    , settings : Settings
    , auth : Auth
    , email : String
    , password : PasswordInput.State
    , busy : Bool
    , failure : Maybe Failure
    , demoUsers : List DemoUser
    }


type Msg
    = GotSession (Result Failure Session)
    | GotDemoUsers (Result Failure (List DemoUser))
    | EmailChanged String
    | PasswordMsg PasswordInput.Msg
    | Submit
    | Entered (Result Failure Session)
    | SignOut
    | LeftSession (Result Failure ())


main : Program D.Value Model Msg
main =
    Browser.element { init = init, update = update, view = view, subscriptions = \_ -> Sub.none }


init : D.Value -> ( Model, Cmd Msg )
init flags =
    ( { seed = D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "pulse", counter = 0, settings = Settings.default |> Settings.withTheme Theme.graphite, auth = Checking, email = "", password = PasswordInput.init "sign-in-password", busy = False, failure = Nothing, demoUsers = [] }
    , Cmd.batch [ send "GET" "/session" "" Nothing sessionDecoder GotSession, send "GET" "/demo-users" "" Nothing demoUsersDecoder GotDemoUsers ]
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotSession result ->
            ( Result.map (\session -> enter session model) result |> Result.withDefault { model | auth = SignedOut }, Cmd.none )

        GotDemoUsers result ->
            ( { model | demoUsers = Result.withDefault [] result }, Cmd.none )

        EmailChanged email ->
            ( { model | email = email }, Cmd.none )

        PasswordMsg inner ->
            PasswordInput.update inner model.password |> (\( password, cmd ) -> ( { model | password = password }, Cmd.map PasswordMsg cmd ))

        Submit ->
            if model.busy then
                ( model, Cmd.none )

            else
                ( { model | busy = True, failure = Nothing, counter = model.counter + 1 }
                , send "POST" "/session" "" (Just (E.object [ ( "email", E.string model.email ), ( "password", E.string (PasswordInput.value model.password) ) ])) sessionDecoder Entered
                )

        Entered result ->
            case result of
                Ok session ->
                    ( enter session { model | password = PasswordInput.clear model.password }, Cmd.none )

                Err failure ->
                    ( { model | busy = False, failure = Just failure }, Cmd.none )

        SignOut ->
            ( { model | counter = model.counter + 1 }
            , send "DELETE" "/session" (model.seed ++ "-" ++ String.fromInt model.counter) Nothing (D.succeed ()) LeftSession
            )

        LeftSession _ ->
            ( { model | auth = SignedOut, busy = False, failure = Nothing }, Cmd.none )


enter : Session -> Model -> Model
enter session model =
    let
        settings =
            D.decodeValue (Settings.preferencesDecoder model.settings) session.preferences |> Result.withDefault model.settings
    in
    { model | auth = SignedIn session, busy = False, failure = Nothing, settings = settings }


view : Model -> Html Msg
view model =
    case model.auth of
        Checking ->
            Settings.scope model.settings [ Text.lead "Loading" ]

        SignedOut ->
            signInView model

        SignedIn session ->
            Settings.scope model.settings
                [ Layout.container [ Layout.maxWidth 720, Layout.padding 10 ]
                    [ Layout.stack [ Layout.gap 4 ]
                        [ Text.title "Pulse"
                        , Card.view [ Card.title session.name, Card.subtitle (session.role ++ " · " ++ session.title) ]
                            [ Text.lead (String.fromInt (List.length session.permissions) ++ " permissions")
                            , Button.view [ Button.secondary, Button.id "sign-out", Button.onClick SignOut, Button.settings model.settings ] "Sign out"
                            ]
                        ]
                    ]
                ]


signInView : Model -> Html Msg
signInView model =
    let
        problem field =
            model.failure |> Maybe.andThen (\f -> Dict.get field f.fields)
    in
    Settings.scope model.settings
        [ Layout.container [ Layout.maxWidth 720, Layout.padding 10 ]
            [ Layout.stack [ Layout.gap 6 ]
                [ Text.title "Pulse"
                , Text.lead "Sign in to the operations console."
                , Card.view [ Card.title "Sign in" ]
                    [ Layout.stack [ Layout.gap 4 ]
                        [ Maybe.map (\f -> Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings model.settings ] f.message) model.failure |> Maybe.withDefault (Html.text "")
                        , TextInput.view
                            [ TextInput.id "sign-in-email"
                            , TextInput.label "Email"
                            , TextInput.email
                            , TextInput.autocomplete "username"
                            , TextInput.value model.email
                            , TextInput.onInput EmailChanged
                            , TextInput.errorMaybe (problem "email")
                            , TextInput.settings model.settings
                            ]
                        , PasswordInput.view PasswordMsg
                            [ PasswordInput.label "Password"
                            , PasswordInput.currentPassword
                            , PasswordInput.onEnter Submit
                            , PasswordInput.errorMaybe (problem "password")
                            , PasswordInput.settings model.settings
                            ]
                            model.password
                        , Button.view [ Button.primary, Button.id "sign-in", Button.onClick Submit, Button.loading model.busy, Button.settings model.settings ] "Sign in"
                        ]
                    ]
                , Card.view [ Card.title "Demo users", Card.headingLevel 2 ]
                    [ Layout.row [ Layout.gap 2, Layout.wrap ]
                        (List.map (\demo -> Button.view [ Button.secondary, Button.small, Button.onClick (EmailChanged demo.email), Button.settings model.settings ] (demo.name ++ " · " ++ demo.role)) model.demoUsers)
                    ]
                ]
            ]
        ]


sessionDecoder : D.Decoder Session
sessionDecoder =
    D.map5 Session
        (D.at [ "user", "name" ] D.string)
        (D.at [ "user", "role" ] D.string)
        (D.at [ "user", "title" ] D.string)
        (D.field "permissions" (D.list D.string))
        (D.field "preferences" D.value)


demoUsersDecoder : D.Decoder (List DemoUser)
demoUsersDecoder =
    D.field "items" (D.list (D.map3 DemoUser (D.field "name" D.string) (D.field "email" D.string) (D.field "role" D.string)))


failureDecoder : D.Decoder Failure
failureDecoder =
    D.map2 Failure (D.field "message" D.string) (D.field "fields" (D.dict D.string))


send : String -> String -> String -> Maybe E.Value -> D.Decoder a -> (Result Failure a -> Msg) -> Cmd Msg
send method path key body decoder toMsg =
    Http.request
        { method = method
        , headers =
            Http.header "Accept-Language" "en"
                :: (if key == "" then
                        []

                    else
                        [ Http.header "Idempotency-Key" key ]
                   )
        , url = "/api" ++ path
        , body = Maybe.map Http.jsonBody body |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse toMsg (readResponse decoder)
        , timeout = Just 20000
        , tracker = Nothing
        }


readResponse : D.Decoder a -> Http.Response String -> Result Failure a
readResponse decoder response =
    case response of
        Http.BadStatus_ _ text ->
            Err (D.decodeString failureDecoder text |> Result.withDefault (Failure text Dict.empty))

        Http.GoodStatus_ _ text ->
            D.decodeString decoder (List.head (List.filter (not << String.isEmpty) [ text ]) |> Maybe.withDefault "null")
                |> Result.mapError (\e -> Failure (D.errorToString e) Dict.empty)

        Http.Timeout_ ->
            Err (Failure "Timeout" Dict.empty)

        _ ->
            Err (Failure "No network" Dict.empty)
