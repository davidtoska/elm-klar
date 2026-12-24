module Page.Settings exposing (Config, Model, Msg, failure, init, update, view)

{-| The person's own settings: profile, language, mode, density with a preview, and the password.
Language, mode and density are kept by Main through `PUT /api/preferences` and the port; the
password form is this page's own.
-}

import Api exposing (Failure, User)
import Context exposing (Context)
import Copy
import Copy.Settings as Words
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Tag as Tag
import Klar.Theme as Theme
import Klar.Validate as Validate
import Ui


type alias Model =
    { form : Form.State (), attempt : Ui.Attempt, changed : Bool, counter : Int }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Failure ())


type alias Fields =
    { current : Form.Field String, new : Form.Field String, repeat : Form.Field String }


type alias Values =
    { current : String, new : String, repeat : String }


type alias Config msg =
    { context : Context
    , user : User
    , depots : Remote (List Api.Depot)
    , toMsg : Msg -> msg
    , setLocale : Locale.Locale -> msg
    , setMode : Theme.Mode -> msg
    , setDensity : Theme.Density -> msg
    }


say : String -> Locale.Locale -> String
say key locale =
    Words.word locale key


form : Form.Form () Fields Values
form =
    Spec.define "own-password" Fields Values
        |> Spec.with (Spec.password "Current" |> Spec.label (say "current") |> Spec.required |> Spec.serverKey "current")
        |> Spec.with (Spec.password "New" |> Spec.label (say "new") |> Spec.required |> Spec.rules [ Validate.minLength 10 ] |> Spec.serverKey "new")
        |> Spec.with (Spec.password "Repeat" |> Spec.label (say "repeat") |> Spec.required)
        |> Spec.checkFields
            (\locale f state ->
                if Form.get f.repeat state /= "" && Form.get f.repeat state /= Form.get f.new state then
                    [ Form.problem f.repeat (Words.word locale "differs") ]

                else
                    []
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


init : Model
init =
    { form = Form.init form, attempt = Nothing, changed = False, counter = 0 }


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Saved _ (Err f) ->
            Just f

        _ ->
            Nothing


update : Context -> String -> Msg -> Model -> ( Model, Cmd Msg )
update ctx seed msg model =
    case msg of
        FormMsg inner ->
            Form.update form inner model.form |> Tuple.mapBoth (\state -> { model | form = state }) (Cmd.map FormMsg)

        Save ->
            if saving model then
                ( model, Cmd.none )

            else
                let
                    step =
                        Form.submit ctx.locale form model.form

                    next =
                        { model | form = step.state, changed = False }
                in
                case step.request of
                    Nothing ->
                        ( next, Cmd.map FormMsg step.cmd )

                    Just request ->
                        let
                            body =
                                E.object [ ( "current", E.string request.values.current ), ( "new", E.string request.values.new ) ]

                            ( key, remembered ) =
                                Ui.attemptKey (seed ++ "-password-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)
                        in
                        ( { next | attempt = remembered, counter = model.counter + 1 }
                        , Cmd.batch [ Cmd.map FormMsg step.cmd, Api.send "PUT" "/api/session/password" (Just key) (Just body) (D.succeed ()) (Saved request.ticket) ]
                        )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Words.word ctx.locale "changed") |> Result.mapError Api.submissionError) form model.form
            in
            case result of
                Ok () ->
                    ( { init | changed = True, counter = model.counter }, Cmd.map FormMsg cmd )

                Err f ->
                    ( { model | form = state, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.map FormMsg cmd )


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


view : Config msg -> Model -> Html msg
view config model =
    let
        settings =
            config.context.settings

        locale =
            config.context.locale

        word =
            Words.word locale

        choice label pressed msg =
            Button.view [ Button.secondary, Button.pressed pressed, Button.onClick msg, Button.settings settings ] label

        choices =
            Layout.row [ Layout.gap 2, Layout.wrap ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.settingsTitle locale) ]
        , Layout.grid [ Layout.gap 4, Layout.minColumn 320 ]
            [ profile config
            , Card.view [ Card.title (Copy.language locale), Card.subtitle (Copy.languageHint locale), Card.headingLevel 2 ]
                [ choices
                    [ choice "English" (locale == Locale.en) (config.setLocale Locale.en)
                    , choice "Norsk" (locale == Locale.nb) (config.setLocale Locale.nb)
                    ]
                ]
            , Card.view [ Card.title (Copy.themeMode locale), Card.subtitle (Copy.themeModeHint locale), Card.headingLevel 2 ]
                [ choices
                    [ choice (Copy.light locale) (Settings.mode settings == Theme.Light) (config.setMode Theme.Light)
                    , choice (Copy.dark locale) (Settings.mode settings == Theme.Dark) (config.setMode Theme.Dark)
                    , choice (word "system") (Settings.mode settings == Theme.System) (config.setMode Theme.System)
                    ]
                ]
            , Card.view [ Card.title (Copy.density locale), Card.subtitle (Copy.densityHint locale), Card.headingLevel 2 ]
                [ choices
                    [ choice (Copy.compact locale) (Settings.density settings == Theme.Compact) (config.setDensity Theme.Compact)
                    , choice (Copy.normal locale) (Settings.density settings == Theme.Normal) (config.setDensity Theme.Normal)
                    , choice (Copy.comfortable locale) (Settings.density settings == Theme.Comfortable) (config.setDensity Theme.Comfortable)
                    ]
                ]
            , Card.view [ Card.title (word "preview"), Card.subtitle (word "previewHint"), Card.headingLevel 2 ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ choices
                        [ Tag.view [ Tag.tone Theme.Success, Tag.settings settings ] (word "onTime")
                        , Tag.view [ Tag.tone Theme.Warning, Tag.settings settings ] (word "late")
                        , Tag.view [ Tag.tone Theme.Danger, Tag.settings settings ] (word "failed")
                        ]
                    , Alert.view [ Alert.tone Theme.Success, Alert.settings settings ] (word "previewNote")
                    ]
                ]
            , passwordCard config model
            ]
        ]


profile : Config msg -> Html msg
profile config =
    let
        word =
            Words.word config.context.locale

        depots =
            if List.isEmpty config.user.depotIds then
                word "allDepots"

            else
                Remote.toMaybe config.depots
                    |> Maybe.withDefault []
                    |> List.filter (\d -> List.member d.id config.user.depotIds)
                    |> List.map .city
                    |> String.join ", "
    in
    Card.view [ Card.title (word "profile"), Card.subtitle (word "profileHint"), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.labelBeside, DescriptionList.settings config.context.settings ]
            (List.concat
                [ [ DescriptionList.text (word "name") config.user.name
                  , DescriptionList.text (word "email") config.user.email
                  , DescriptionList.text (word "role") (Copy.role config.context.locale config.user.role)
                  ]
                , if config.user.role == "dispatcher" then
                    [ DescriptionList.text (word "depots") depots ]

                  else
                    []
                ]
            )
        ]


passwordCard : Config msg -> Model -> Html msg
passwordCard config model =
    let
        settings =
            config.context.settings

        word =
            Words.word config.context.locale

        bound =
            Form.bind config.context.locale (config.toMsg << FormMsg) form model.form
    in
    Card.view [ Card.title (word "password"), Card.subtitle (word "passwordHint"), Card.headingLevel 2 ]
        [ FormLayout.view [ FormLayout.id "own-password-form", FormLayout.settings settings, FormLayout.onSubmit (config.toMsg Save), FormLayout.saving (saving model) ]
            [ Form.summary bound
            , if model.changed then
                Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "password-changed", Alert.settings settings ] (word "changed")

              else
                Html.text ""
            , FormLayout.grid 1
                [ Form.passwordInput bound fields.current [ PasswordInput.settings settings ]
                , Form.passwordInput bound fields.new [ PasswordInput.hint (word "atLeast"), PasswordInput.newPassword, PasswordInput.settings settings ]
                , Form.passwordInput bound fields.repeat [ PasswordInput.newPassword, PasswordInput.settings settings ]
                ]
            , Submission.view [ FormLayout.onRetry (config.toMsg Save), FormLayout.settings settings ] (Form.submission model.form)
            , Layout.row []
                [ Button.view [ Button.secondary, Button.id "password-change", Button.submit, Button.loading (saving model), Button.settings settings ] (word "change") ]
            ]
        ]
