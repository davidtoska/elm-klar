module Page.ApiKeyNew exposing (Model, Msg, enter, init, isDirty, update, view)

{-| New API key: name, environment, scopes, expiry and allowed addresses. After the save the page
becomes "Copy your key now": the secret in a `CodeBlock` and a read-only field, a `curl` line, and
"I have stored this key", which enables Done. Leaving before that asks first (`isDirty`); a reload
shows the list and the secret is gone for good.
-}

import Api
import Api.Keys as Keys exposing (Made)
import Context exposing (Context, Out(..))
import Copy.Keys as Texts
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.CodeBlock as CodeBlock
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route
import Ui


type alias Fields =
    { name : Form.Field String
    , env : Form.Field (Maybe String)
    , scopes : Form.Field (List String)
    , expiry : Form.Field (Maybe Int)
    , ips : Form.Field (List String)
    }


type alias Values =
    { name : String
    , env : String
    , scopes : List String
    , expiry : Int
    , ips : List String
    }


keyForm : Locale -> Form.Form () Fields Values
keyForm locale =
    Spec.define "api-key" Fields Values
        |> Spec.with (Spec.text (Texts.nameLabel locale) |> Spec.required |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.string (Texts.envLabel locale) |> Spec.required |> Spec.initial (Just "live") |> Spec.serverKey "env")
        |> Spec.with (Spec.choices Ids.string (Texts.scopesLabel locale) |> Spec.atLeast 1 |> Spec.serverKey "scopes")
        |> Spec.with (Spec.choice Ids.int (Texts.expiryLabel locale) |> Spec.required |> Spec.initial (Just 90) |> Spec.serverKey "expiresInDays")
        |> Spec.with (Spec.tags (Texts.ipsLabel locale) |> Spec.atMost 20 |> Spec.hint (Texts.ipsHint locale) |> Spec.serverKey "ipAllowlist")
        |> Spec.build


type alias Model =
    { tenantId : Int
    , form : Form.State ()
    , made : Maybe Made
    , stored : Bool
    , keys : Api.Keys
    }


type Msg
    = FormMsg Form.Msg
    | Send
    | Sent Submission.Ticket (Result Api.Failure Made)
    | Stored Bool


init : Model
init =
    { tenantId = 0
    , form = Form.init (keyForm Klar.Locale.default)
    , made = Nothing
    , stored = False
    , keys = Api.initKeys "api-key-new"
    }


{-| Unsaved input, or a secret shown that "I have stored this key" has not been ticked for.
-}
isDirty : Model -> Bool
isDirty model =
    case model.made of
        Just _ ->
            not model.stored

        Nothing ->
            Form.isDirty model.form


path : Int -> String
path tenantId =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/api-keys"


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId model =
    let
        keys =
            if model.tenantId == tenantId then
                model.keys

            else
                Api.initKeys (context.keySeed ++ "-api-key-new-" ++ String.fromInt tenantId)
    in
    ( { init | tenantId = tenantId, keys = keys, form = Form.init (keyForm (Settings.locale context.settings)) }, Cmd.none, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        form =
            keyForm locale
    in
    case msg of
        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = next }, Cmd.map FormMsg cmd, [] )

        Send ->
            let
                attempt =
                    Form.submit locale form model.form

                ( key, keys ) =
                    Api.takeKey model.keys
            in
            case attempt.request of
                Just r ->
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.request
                            { locale = locale
                            , method = "POST"
                            , path = path model.tenantId
                            , key = key
                            , body = Just (Keys.createBody { name = String.trim r.values.name, env = r.values.env, scopes = r.values.scopes, expiresInDays = r.values.expiry, ips = r.values.ips })
                            , decoder = Keys.madeDecoder
                            , toMsg = Sent r.ticket
                            }
                        ]
                    , []
                    )

                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Sent ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Texts.created locale) result |> Result.mapError Api.toSubmission) form model.form

                settled =
                    { model | form = next, keys = Api.settleKey result model.keys }
            in
            case result of
                Err failure ->
                    ( settled
                    , Cmd.map FormMsg cmd
                    , if failure.status == 401 then
                        [ SessionEnded ]

                      else
                        []
                    )

                Ok made ->
                    ( { settled | form = Form.markClean next, made = Just made }, Cmd.map FormMsg cmd, [ Notify Theme.Success (Texts.created locale) ] )

        Stored value ->
            ( { model | stored = value }, Cmd.none, [] )


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header =
        Ui.pageHeader
            { title =
                if model.made == Nothing then
                    Texts.newTitle locale

                else
                    Texts.secretTitle locale
            , subtitle = Texts.newIntro locale
            , actions = []
            }
    , body =
        case model.made of
            Just made ->
                secretView context model made

            Nothing ->
                formView context model
    }


formView : Context -> Model -> Html Msg
formView context model =
    let
        locale =
            Settings.locale context.settings

        f =
            Form.fields (keyForm locale)

        v =
            Form.bind locale FormMsg (keyForm locale) model.form
    in
    FormLayout.view [ FormLayout.id "api-key-form", FormLayout.onSubmit Send, FormLayout.settings context.settings ]
        [ FormLayout.requiredNote [ FormLayout.settings context.settings ]
        , Form.summary v
        , Form.textInput v f.name [ TextInput.id "api-key-name" ]
        , Form.radio v f.env (List.map (\env -> Select.option env (Texts.envName locale env)) [ "live", "test" ]) []
        , Form.multiSelect v f.scopes (Remote.Loaded (List.map (\s -> Select.option s s) Keys.scopeCatalogue)) []
        , Form.radio v f.expiry (List.map (\d -> Select.option d (Texts.expiryName locale d)) [ 0, 30, 90, 365 ]) []
        , Form.tagInput v f.ips []
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Send, FormLayout.settings context.settings ] (Form.submission model.form)
            , Button.view [ Button.secondary, Button.id "api-key-cancel", Button.href (Link.internal (Route.href (Route.TenantApiKeys model.tenantId))), Button.settings context.settings ] (Texts.back locale)
            , Button.view [ Button.primary, Button.submit, Button.id "api-key-save", Button.settings context.settings ] (Texts.saveLabel locale)
            ]
        ]


secretView : Context -> Model -> Made -> Html Msg
secretView context model made =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ Alert.view [ Alert.tone Theme.Warning, Alert.title (Texts.secretTitle locale), Alert.id "api-key-created", Alert.settings context.settings ] (Texts.secretIntro locale)
        , Text.strong made.key.name
        , CodeBlock.view [ CodeBlock.language CodeBlock.plain, CodeBlock.settings context.settings ] { id = "api-key-secret-code", label = Texts.secretLabel locale, source = made.secret }
        , TextInput.view
            [ TextInput.id "api-key-secret"
            , TextInput.label (Texts.secretLabel locale)
            , TextInput.readOnly True
            , TextInput.value made.secret
            , TextInput.settings context.settings
            ]
        , CodeBlock.view [ CodeBlock.language CodeBlock.plain, CodeBlock.settings context.settings ] { id = "api-key-curl", label = "curl", source = Texts.curlLine context.origin made.secret }
        , Checkbox.view [ Checkbox.id "api-key-stored", Checkbox.label (Texts.ackLabel locale), Checkbox.checked model.stored, Checkbox.onCheck Stored ]
        , Button.view
            ([ Button.primary, Button.id "api-key-done", Button.settings context.settings ]
                ++ (if model.stored then
                        [ Button.href (Link.internal (Route.href (Route.TenantApiKeys model.tenantId))) ]

                    else
                        [ Button.disabled True ]
                   )
            )
            (Texts.doneLabel locale)
        ]
