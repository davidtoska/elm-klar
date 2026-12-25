module Page.Profile exposing (Model, Msg, enter, init, update, view)

{-| The signed-in person's profile: the name, and the own sessions with a way to end the others.
-}

import Api
import Api.Profile as Profile exposing (OwnSession)
import Context exposing (Context, Out(..))
import Copy
import Copy.Settings as Texts
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.PasswordCard
import Ui


type alias Model =
    { name : Maybe String
    , nameError : Maybe String
    , saving : Bool
    , keys : Api.Keys
    , sessions : Remote (List OwnSession)
    , table : Table.State String
    , password : Page.PasswordCard.Model
    }


type Msg
    = NameInput String
    | SaveClicked
    | Saved (Result Api.Failure String)
    | GotSessions (Result Api.Failure (List OwnSession))
    | RetrySessions
    | RevokeClicked String
    | Revoked (Result Api.Failure ())
    | TableMsg Table.Msg
    | PasswordMsg Page.PasswordCard.Msg


init : Model
init =
    { name = Nothing
    , nameError = Nothing
    , saving = False
    , keys = Api.initKeys
    , sessions = Remote.NotAsked
    , table = Table.init "own-sessions"
    , password = Page.PasswordCard.init
    }


fetchSessions : Context -> Cmd Msg
fetchSessions context =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/profile/sessions"
        , key = ""
        , body = Nothing
        , decoder = Profile.sessionsDecoder
        , toMsg = GotSessions
        }


enter : Context -> Model -> ( Model, Cmd Msg, List Out )
enter context model =
    ( { model | keys = Api.initKeys, name = Nothing, nameError = Nothing, sessions = Remote.refresh model.sessions }
    , fetchSessions context
    , []
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        NameInput text ->
            ( { model | name = Just text, nameError = Nothing }, Cmd.none, [] )

        SaveClicked ->
            if model.saving then
                ( model, Cmd.none, [] )

            else
                let
                    ( key, keys ) =
                        Api.takeKey context.keySeed model.keys
                in
                ( { model | saving = True, keys = keys, nameError = Nothing }
                , Api.request
                    { locale = Settings.locale context.settings
                    , method = "PUT"
                    , path = "/api/profile"
                    , key = key
                    , body = Just (Encode.object [ ( "name", Encode.string (Maybe.withDefault context.user.name model.name) ) ])
                    , decoder = Decode.at [ "user", "name" ] Decode.string
                    , toMsg = Saved
                    }
                , []
                )

        Saved result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok name ->
                    ( { model | saving = False, keys = keys, name = Nothing }
                    , Cmd.none
                    , [ SetName name, Notify Theme.Success (Texts.saved (Settings.locale context.settings)) ]
                    )

                Err failure ->
                    if failure.status == 401 then
                        ( { model | saving = False, keys = keys }, Cmd.none, [ SessionEnded ] )

                    else
                        ( { model | saving = False, keys = keys, nameError = Just (Maybe.withDefault failure.message (Api.fieldMessage "name" failure)) }
                        , Cmd.none
                        , [ FocusOn "profile-name" ]
                        )

        GotSessions (Ok sessions) ->
            ( { model | sessions = Remote.settle model.sessions (Ok sessions) }, Cmd.none, [] )

        GotSessions (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model | sessions = Remote.settle model.sessions (Err (Api.toProblem failure)) }, Cmd.none, [] )

        RetrySessions ->
            ( { model | sessions = Remote.refresh model.sessions }, fetchSessions context, [] )

        RevokeClicked id ->
            let
                ( key, keys ) =
                    Api.takeKey context.keySeed model.keys
            in
            ( { model | keys = keys }
            , Api.request
                { locale = Settings.locale context.settings
                , method = "DELETE"
                , path = "/api/profile/sessions/" ++ id
                , key = key
                , body = Nothing
                , decoder = Decode.succeed ()
                , toMsg = Revoked
                }
            , []
            )

        Revoked result ->
            let
                locale =
                    Settings.locale context.settings

                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok () ->
                    ( { model | keys = keys, sessions = Remote.refresh model.sessions }
                    , -- the row goes, and its menu button with the focus
                      Cmd.batch [ fetchSessions context, Cmd.map TableMsg (Table.focus model.table) ]
                    , [ Notify Theme.Success (Texts.revoked locale) ]
                    )

                Err failure ->
                    if failure.status == 401 then
                        ( { model | keys = keys }, Cmd.none, [ SessionEnded ] )

                    else
                        ( { model | keys = keys }, Cmd.none, [ Notify Theme.Danger (Texts.revokeFailed locale) ] )

        PasswordMsg inner ->
            Page.PasswordCard.update context inner model.password
                |> (\( next, cmd, out ) -> ( { model | password = next }, Cmd.map PasswordMsg cmd, out ))

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )


columns : Context -> List (Table.Column OwnSession Msg)
columns context =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.text (Table.columnId "device") (Texts.colDevice locale) .userAgent [ Table.minWidth 260, Table.unsortable ]
    , Table.text (Table.columnId "ip") (Texts.colIp locale) .ip [ Table.width 140, Table.unsortable ]
    , Table.dateTime (Table.columnId "created") (Texts.colCreated locale) .createdAt [ Table.width 170 ]
    , Table.dateTime (Table.columnId "lastSeen") (Texts.colLastSeen locale) .lastSeenAt [ Table.width 170 ]
    , Table.custom (Table.columnId "current")
        (Texts.colSession locale)
        (\s ->
            if s.current then
                Badge.status Theme.Primary (Texts.currentSession locale)

            else
                Html.text ""
        )
        [ Table.width 150, Table.unsortable ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        name =
            Maybe.withDefault context.user.name model.name
    in
    { header = Ui.pageHeader { title = Copy.profile locale, subtitle = Texts.profileIntro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ Card.view [ Card.title (Texts.nameLabel locale) ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ TextInput.view
                        [ TextInput.id "profile-name"
                        , TextInput.label (Texts.nameLabel locale)
                        , TextInput.value name
                        , TextInput.onInput NameInput
                        , TextInput.onEnter SaveClicked
                        , TextInput.errorMaybe model.nameError
                        , TextInput.maxLength 120
                        , TextInput.settings context.settings
                        ]
                    , -- under the field, as on the other cards: beside it the counter and an error would push it down
                      Layout.row []
                        [ Button.view
                            [ Button.primary
                            , Button.id "profile-save"
                            , Button.onClick SaveClicked
                            , Button.loading model.saving
                            , Button.settings context.settings
                            ]
                            (Texts.save locale)
                        ]
                    ]
                ]
            , Html.map PasswordMsg (Page.PasswordCard.view context model.password)
            , Card.view [ Card.title (Texts.sessionsTitle locale) ]
                [ Table.view TableMsg
                    [ Table.ariaLabel (Texts.sessionsLabel locale)
                    , Table.settings context.settings
                    , Table.columns (columns context)
                    , Table.remote model.sessions
                    , Table.onRetry RetrySessions
                    , Table.rowId Ids.string .id
                    , Table.rowActions
                        (\s ->
                            if s.current then
                                []

                            else
                                [ Menu.item (Texts.revoke locale) (RevokeClicked s.id) ]
                        )
                    ]
                    model.table
                ]
            ]
    }
