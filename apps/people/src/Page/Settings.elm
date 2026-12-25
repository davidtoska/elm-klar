module Page.Settings exposing (Model, Msg, init, update, view)

{-| Language, mode and density. A change applies at once and is stored on the server
as the one preferences object of `Klar.Settings`. Below them the password and, for somebody
who approves, the deputy.
-}

import Api exposing (Failure)
import Context exposing (Context, Out(..))
import Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Deputy
import Page.Password
import Ui


type alias Model =
    { language : Select.State String
    , mode : Select.State String
    , density : Select.State String
    , writes : Api.Writes
    , deputy : Maybe Page.Deputy.Model
    , password : Page.Password.Model
    }


type Msg
    = LanguageMsg (Select.Msg String)
    | ModeMsg (Select.Msg String)
    | DensityMsg (Select.Msg String)
    | Saved (Result Failure D.Value)
    | DeputyMsg Page.Deputy.Msg
    | PasswordMsg Page.Password.Msg


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        settings =
            ctx.settings

        ( deputy, cmd ) =
            if Page.Deputy.offered ctx then
                Page.Deputy.init ctx |> Tuple.mapBoth Just (Cmd.map DeputyMsg)

            else
                ( Nothing, Cmd.none )
    in
    ( { language = Select.init "settings-language" |> Select.setValue (Just (Locale.toCode (Settings.locale settings)))
      , mode = Select.init "settings-theme" |> Select.setValue (Just (Theme.modeKey (Settings.mode settings)))
      , density = Select.init "settings-density" |> Select.setValue (Just (densityKey (Settings.density settings)))
      , writes = Api.noWrites
      , deputy = deputy
      , password = Page.Password.init
      }
    , cmd
    )


densityKey : Theme.Density -> String
densityKey density =
    case density of
        Theme.Compact ->
            "compact"

        Theme.Normal ->
            "normal"

        Theme.Comfortable ->
            "comfortable"


densityFromKey : String -> Theme.Density
densityFromKey key =
    case key of
        "compact" ->
            Theme.Compact

        "comfortable" ->
            Theme.Comfortable

        _ ->
            Theme.Normal


{-| The settings as the three selects say them.
-}
chosen : Settings -> Model -> Settings
chosen settings model =
    settings
        |> Settings.withLocale (Select.value model.language |> Maybe.andThen Locale.fromCode |> Maybe.withDefault (Settings.locale settings))
        |> Settings.withMode (Select.value model.mode |> Maybe.andThen Theme.modeFromKey |> Maybe.withDefault (Settings.mode settings))
        |> Settings.withDensity (Select.value model.density |> Maybe.map densityFromKey |> Maybe.withDefault (Settings.density settings))


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        LanguageMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.language
            in
            changed ctx { model | language = select } (Cmd.map LanguageMsg cmd)

        ModeMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.mode
            in
            changed ctx { model | mode = select } (Cmd.map ModeMsg cmd)

        DensityMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.density
            in
            changed ctx { model | density = select } (Cmd.map DensityMsg cmd)

        DeputyMsg inner ->
            case model.deputy of
                Just deputy ->
                    let
                        ( next, cmd, outs ) =
                            Page.Deputy.update ctx inner deputy
                    in
                    ( { model | deputy = Just next }, Cmd.map DeputyMsg cmd, outs )

                Nothing ->
                    ( model, Cmd.none, [] )

        PasswordMsg inner ->
            let
                ( password, cmd, outs ) =
                    Page.Password.update { settings = ctx.settings, keySeed = ctx.keySeed, first = False } inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd, outs )

        Saved (Ok _) ->
            ( model, Cmd.none, [ Notify Theme.Success (Ui.t ctx Copy.settingsSaved) ] )

        Saved (Err failure) ->
            ( model
            , Cmd.none
            , if failure.status == 401 then
                [ SessionEnded ]

              else
                [ Notify Theme.Warning (Ui.t ctx Copy.settingsSaveFailed) ]
            )


{-| After a change in one of the selects: apply it at once and store it on the server.
-}
changed : Context -> Model -> Cmd Msg -> ( Model, Cmd Msg, List Out )
changed ctx model cmd =
    let
        next =
            chosen ctx.settings model

        encode settings =
            E.encode 0 (Settings.encodePreferences settings)
    in
    if encode next == encode ctx.settings then
        ( model, cmd, [] )

    else
        let
            payload =
                Settings.encodePreferences next

            ( key, writes ) =
                Api.keyFor ctx.keySeed "preferences" payload model.writes
        in
        ( { model | writes = writes }
        , Cmd.batch [ cmd, Api.send (Settings.locale next) "PUT" "/api/me/preferences" key payload D.value Saved ]
        , [ SettingsChanged next ]
        )


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.t ctx
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view [ PageHeader.title (t Copy.navSettings) ]
        , Card.view [ Card.title (t Copy.navSettings) ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Select.view LanguageMsg
                    [ Select.label (t Copy.settingsLanguage)
                    , Select.options [ Select.option "en" "English", Select.option "nb" "Norsk (bokmål)" ]
                    , Select.settings ctx.settings
                    ]
                    model.language
                , Select.view ModeMsg
                    [ Select.label (t Copy.settingsTheme)
                    , Select.options
                        [ Select.option "light" (t Copy.themeLight)
                        , Select.option "dark" (t Copy.themeDark)
                        , Select.option "system" (t Copy.themeSystem)
                        ]
                    , Select.settings ctx.settings
                    ]
                    model.mode
                , Select.view DensityMsg
                    [ Select.label (t Copy.settingsDensity)
                    , Select.options [ Select.option "compact" (t Copy.densityCompact), Select.option "normal" (t Copy.densityNormal), Select.option "comfortable" (t Copy.densityComfortable) ]
                    , Select.settings ctx.settings
                    ]
                    model.density
                ]
            ]
        , case model.deputy of
            Just deputy ->
                Html.map DeputyMsg (Page.Deputy.view ctx deputy)

            Nothing ->
                Html.text ""
        , Html.map PasswordMsg (Page.Password.card ctx.settings model.password)
        ]
