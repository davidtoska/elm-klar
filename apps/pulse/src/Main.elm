module Main exposing (main)

{-| Pulse, slice S1 shell: sign-in and the log explorer (a scrolling ServerList over one
million rows). The other screens come in the next slices.
-}

import Browser
import Html exposing (Html)
import Http
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Url.Builder


type alias User =
    { id : Int, name : String, email : String, role : String }


type alias LogRow =
    { id : Int
    , time : String
    , service : String
    , level : String
    , host : String
    , message : String
    , traceId : String
    , status : Int
    , durationMs : Int
    }


type alias Model =
    { settings : Settings
    , session : Remote User
    , email : String
    , password : PasswordInput.State
    , loginProblem : Maybe String
    , logs : ServerList.State Int LogRow
    }


type Msg
    = GotSession (Result Http.Error User)
    | EmailInput String
    | PasswordMsg PasswordInput.Msg
    | SubmitLogin
    | GotLogin (Result Http.Error User)
    | SignOut
    | GotSignOut (Result Http.Error ())
    | LogsMsg (ServerList.Msg LogRow)


main : Program String Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        }


init : String -> ( Model, Cmd Msg )
init _ =
    let
        step =
            ServerList.initScrolling "logs" []
    in
    ( { settings = Settings.default |> Settings.withTheme Theme.indigo
      , session = Remote.Loading
      , email = ""
      , password = PasswordInput.init "login-password"
      , loginProblem = Nothing
      , logs = step.state
      }
    , Cmd.batch [ getSession, Cmd.map LogsMsg step.cmd ]
    )



-- HTTP


request : String -> String -> Maybe E.Value -> D.Decoder a -> (Result Http.Error a -> Msg) -> Cmd Msg
request method path body decoder toMsg =
    Http.request
        { method = method
        , headers = [ Http.header "X-Pulse-Request" "1" ]
        , url = "/api/v1/" ++ path
        , body = Maybe.map Http.jsonBody body |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectJson toMsg decoder
        , timeout = Just 15000
        , tracker = Nothing
        }


getSession : Cmd Msg
getSession =
    request "GET" "session" Nothing sessionDecoder GotSession


sessionDecoder : D.Decoder User
sessionDecoder =
    D.field "user"
        (D.map4 User
            (D.field "id" D.int)
            (D.field "name" D.string)
            (D.field "email" D.string)
            (D.field "role" D.string)
        )


logDecoder : D.Decoder LogRow
logDecoder =
    D.map8 (\id time service level host message traceId status -> LogRow id time service level host message traceId status)
        (D.field "id" D.int)
        (D.field "time" D.string)
        (D.field "service" D.string)
        (D.field "level" D.string)
        (D.field "host" D.string)
        (D.field "message" D.string)
        (D.field "traceId" D.string)
        (D.field "status" D.int)
        |> D.andThen (\make -> D.map make (D.field "durationMs" D.int))


answerDecoder : D.Decoder (ServerList.Answer LogRow)
answerDecoder =
    D.map2 ServerList.Answer
        (D.field "rows" (D.list logDecoder))
        (D.map Just (D.field "total" D.int))


toProblem : Http.Error -> Remote.Problem
toProblem error =
    Remote.problem
        (case error of
            Http.BadStatus 401 ->
                Remote.unauthorized

            Http.BadStatus 403 ->
                Remote.forbidden

            Http.BadStatus 422 ->
                Remote.validation

            Http.Timeout ->
                Remote.timeout

            Http.BadStatus _ ->
                Remote.server

            _ ->
                Remote.network
        )


{-| The question of the list as the server reads it: offset and limit, the search, the sort
and the settled rule. See SPEC.md.
-}
fetchLogs : ServerList.Request -> Cmd Msg
fetchLogs req =
    let
        sortParams =
            case req.query.sort of
                ( column, direction ) :: _ ->
                    [ Url.Builder.string "sort" (Table.columnName column)
                    , Url.Builder.string "dir"
                        (if direction == Table.Descending then
                            "desc"

                         else
                            "asc"
                        )
                    ]

                [] ->
                    []

        ruleParams =
            if Rule.isEmpty req.rule then
                []

            else
                [ Url.Builder.string "rule" (E.encode 0 (Rule.encode (Rule.settled fields req.rule))) ]

        searchParams =
            if String.isEmpty req.query.search then
                []

            else
                [ Url.Builder.string "q" req.query.search ]
    in
    Http.request
        { method = "GET"
        , headers = []
        , url =
            Url.Builder.absolute [ "api", "v1", "logs" ]
                ([ Url.Builder.int "offset" req.offset, Url.Builder.int "limit" req.limit ]
                    ++ searchParams
                    ++ sortParams
                    ++ ruleParams
                )
        , body = Http.emptyBody
        , expect =
            Http.expectJson
                (\result -> LogsMsg (ServerList.got req (Result.mapError toProblem result)))
                answerDecoder
        , timeout = Just 20000
        , tracker = Nothing
        }



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotSession (Ok user) ->
            ( { model | session = Remote.Loaded user }, Cmd.none )

        GotSession (Err _) ->
            ( { model | session = Remote.NotAsked }, Cmd.none )

        EmailInput value ->
            ( { model | email = value }, Cmd.none )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd )

        SubmitLogin ->
            ( { model | session = Remote.Loading, loginProblem = Nothing }
            , request "POST"
                "session"
                (Just (E.object [ ( "email", E.string model.email ), ( "password", E.string (PasswordInput.value model.password) ) ]))
                sessionDecoder
                GotLogin
            )

        GotLogin (Ok user) ->
            ( { model | session = Remote.Loaded user, password = PasswordInput.clear model.password }
            , Cmd.none
            )

        GotLogin (Err _) ->
            ( { model | session = Remote.NotAsked, loginProblem = Just "The email or password is not right." }, Cmd.none )

        SignOut ->
            ( model, request "DELETE" "session" Nothing (D.succeed ()) GotSignOut )

        GotSignOut _ ->
            ( { model | session = Remote.NotAsked }, Cmd.none )

        LogsMsg inner ->
            let
                step =
                    ServerList.update inner model.logs
            in
            ( { model | logs = step.state }
            , Cmd.batch (Cmd.map LogsMsg step.cmd :: List.map fetchLogs step.requests)
            )



-- VIEW


fields : List (Rule.Field LogRow)
fields =
    [ Rule.choiceField "service" "Service" (List.map choice [ "gateway", "checkout", "payments", "search", "catalog", "auth", "notifications", "reports" ]) .service
    , Rule.choiceField "level" "Level" (List.map choice [ "debug", "info", "warn", "error", "fatal" ]) .level
    , Rule.textField "host" "Host" .host
    , Rule.textField "message" "Message" .message
    , Rule.textField "trace_id" "Trace id" .traceId
    , Rule.numberField "status" "HTTP status" (.status >> toFloat >> Just)
    , Rule.numberField "duration" "Duration (ms)" (.durationMs >> toFloat >> Just)
    ]


choice : String -> Rule.Choice
choice value =
    { value = value, label = value }


columns : List (Table.Column LogRow Msg)
columns =
    [ Table.text (Table.columnId "time") "Time" .time [ Table.width 190 ]
    , Table.text (Table.columnId "level") "Level" .level [ Table.width 80 ]
    , Table.text (Table.columnId "service") "Service" .service [ Table.width 130 ]
    , Table.text (Table.columnId "host") "Host" .host [ Table.width 220 ]
    , Table.text (Table.columnId "message") "Message" .message [ Table.minWidth 320 ]
    , Table.text (Table.columnId "status") "Status" (.status >> String.fromInt) [ Table.width 80 ]
    , Table.text (Table.columnId "duration") "ms" (.durationMs >> String.fromInt) [ Table.width 80 ]
    ]


view : Model -> Html Msg
view model =
    Settings.scope model.settings
        [ case model.session of
            Remote.Loaded user ->
                explorer model user

            _ ->
                signIn model
        ]


signIn : Model -> Html Msg
signIn model =
    Layout.container [ Layout.maxWidth 520, Layout.padding 12 ]
        [ Layout.stack [ Layout.gap 6 ]
            [ Text.title "Pulse"
            , Text.lead "Sign in to the operations console."
            , Card.view [ Card.title "Sign in" ]
                [ Layout.stack [ Layout.gap 4 ]
                    [ case model.loginProblem of
                        Just message ->
                            Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings model.settings ] message

                        Nothing ->
                            Html.text ""
                    , TextInput.view
                        [ TextInput.id "login-email"
                        , TextInput.label "Email"
                        , TextInput.email
                        , TextInput.autocomplete "username"
                        , TextInput.autofocus
                        , TextInput.value model.email
                        , TextInput.onInput EmailInput
                        , TextInput.settings model.settings
                        ]
                    , PasswordInput.view PasswordMsg
                        [ PasswordInput.label "Password"
                        , PasswordInput.currentPassword
                        , PasswordInput.onEnter SubmitLogin
                        , PasswordInput.settings model.settings
                        ]
                        model.password
                    , Button.view [ Button.primary, Button.id "sign-in", Button.onClick SubmitLogin, Button.loading (Remote.isLoading model.session), Button.settings model.settings ] "Sign in"
                    ]
                ]
            ]
        ]


explorer : Model -> User -> Html Msg
explorer model user =
    Layout.container [ Layout.padding 8 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Layout.row [ Layout.gap 4 ]
                [ Text.title "Log explorer"
                , Text.caption (user.name ++ " (" ++ user.role ++ ")")
                , Button.view [ Button.id "sign-out", Button.onClick SignOut, Button.settings model.settings ] "Sign out"
                ]
            , ServerList.viewFilterBar LogsMsg [ FilterBar.fields fields ] model.logs
            , ServerList.viewTable LogsMsg
                [ Table.columns columns
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.maxHeight 600
                , Table.settings model.settings
                ]
                model.logs
            ]
        ]
