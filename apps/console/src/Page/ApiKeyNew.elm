module Page.ApiKeyNew exposing (Model, Msg, Values, enter, fillValues, init, isDirty, keyForm, update, view)

{-| New API key: name, environment, scopes, expiry and allowed addresses. After the save the page
becomes "Copy your key now": the secret in a `CodeBlock` and a read-only field, a `curl` line, and
"I have stored this key", which enables Done. Leaving before that asks first (`isDirty`); a reload
shows the list and the secret is gone for good.
-}

import Api
import Api.Keys as Keys exposing (Made)
import Browser.Dom
import Context exposing (Context, Out(..))
import Copy.Keys as Texts
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.CodeBlock as CodeBlock
import Klar.CopyField as CopyField
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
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
import Ports
import Route
import Task
import Transport
import Ui


type alias Fields =
    { name : Form.Field String
    , env : Form.Field (Maybe String)
    , scopes : Form.Field (List String)
    , expiry : Form.Field (Maybe Date)
    , ips : Form.Field (List String)
    }


type alias Values =
    { name : String
    , env : String
    , scopes : List String
    , expiry : Maybe Date
    , ips : List String
    }


keyForm : Locale -> Form.Form () Fields Values
keyForm locale =
    Spec.define "api-key" Fields Values
        |> Spec.with (Spec.text (Texts.nameLabel locale) |> Spec.required |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.string (Texts.envLabel locale) |> Spec.required |> Spec.initial (Just "live") |> Spec.serverKey "env")
        |> Spec.with (Spec.choices Ids.string (Texts.scopesLabel locale) |> Spec.atLeast 1 |> Spec.serverKey "scopes")
        |> Spec.with (Spec.date (Texts.expiryLabel locale) |> Spec.hint Texts.expiryHint |> Spec.serverKey "expiresOn")
        |> Spec.with (Spec.tags (Texts.ipsLabel locale) |> Spec.atMost 20 |> Spec.hint Texts.ipsHint |> Spec.serverKey "ipAllowlist")
        |> Spec.build


type alias Model =
    { tenantId : Int
    , form : Form.State ()
    , made : Maybe Made
    , stored : Bool
    , secretField : CopyField.State
    , keys : KlarApi.Keys
    }


type Msg
    = FormMsg Form.Msg
    | Send
    | Sent Submission.Ticket (KlarApi.Reply Made)
    | Stored Bool
    | SecretMsg CopyField.Msg
    | Focused


init : Model
init =
    { tenantId = 0
    , form = Form.init (keyForm Klar.Locale.default)
    , made = Nothing
    , stored = False
    , secretField = CopyField.init "api-key-secret"
    , keys = KlarApi.keys ""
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
                KlarApi.keys ""
    in
    ( { init | tenantId = tenantId, keys = keys, form = Form.init (keyForm (Settings.locale context.settings)) |> defaultExpiry context.settings }, Cmd.none, [] )


{-| A new key expires in 90 days unless the person clears the date. The day is known only at run
time, so it is set after `Form.init` (Klar.Form.Spec.initial).
-}
defaultExpiry : Settings.Settings -> Form.State () -> Form.State ()
defaultExpiry settings state =
    case Settings.today settings of
        Just today ->
            state |> Form.set (Form.fields (keyForm (Settings.locale settings))).expiry (Just (Date.addDays 90 today)) |> Form.markClean

        Nothing ->
            state


{-| A record written into the form, for the round-trip test of `tests/FormsTest.elm`.
-}
fillValues : Locale -> Values -> Form.State () -> Form.State ()
fillValues locale v state =
    let
        f =
            Form.fields (keyForm locale)
    in
    state
        |> Form.set f.name v.name
        |> Form.set f.env (Just v.env)
        |> Form.set f.scopes v.scopes
        |> Form.set f.expiry v.expiry
        |> Form.set f.ips v.ips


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
            in
            case attempt.request of
                Just r ->
                    let
                        ( keys, request ) =
                            Context.write context
                                { method = "POST"
                                , url = path model.tenantId
                                , body = Just (Keys.createBody { name = String.trim r.values.name, env = r.values.env, scopes = r.values.scopes, expiresOn = Maybe.map Date.toIso r.values.expiry, ips = r.values.ips })
                                }
                                Keys.madeDecoder
                                model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Transport.send locale request (Sent r.ticket) ]
                    , []
                    )

                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Sent ticket reply ->
            let
                ( keys, answer ) =
                    KlarApi.settle reply model.keys

                result =
                    Api.secretLost (Texts.secretLost locale) answer

                ( next, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Texts.created locale) result |> Result.mapError Api.toSubmission) form model.form

                settled =
                    { model | form = next, keys = keys }
            in
            case result of
                Err failure ->
                    ( settled
                    , Cmd.map FormMsg cmd
                    , if KlarApi.sessionEnded failure then
                        [ SessionEnded ]

                      else
                        []
                    )

                Ok made ->
                    ( { settled | form = Form.markClean next, made = Just made }, Cmd.batch [ Cmd.map FormMsg cmd, Task.attempt (\_ -> Focused) (Browser.Dom.focus "api-key-secret-head") ], [ Notify Theme.Success (Texts.created locale) ] )

        Stored value ->
            ( { model | stored = value }, Cmd.none, [] )

        Focused ->
            ( model, Cmd.none, [] )

        SecretMsg inner ->
            let
                ( field, cmd ) =
                    CopyField.update Ports.copyToClipboard inner model.secretField
            in
            ( { model | secretField = field }, Cmd.map SecretMsg cmd, [] )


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
        , Form.datePicker v f.expiry (List.filterMap identity [ Just (DatePicker.settings context.settings), Maybe.map DatePicker.min (Settings.today context.settings), Just DatePicker.clearable, Just (DatePicker.name "expiresOn") ])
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
        [ Html.div [ Attr.id "api-key-secret-head", Attr.tabindex -1 ]
            [ Alert.view [ Alert.tone Theme.Warning, Alert.title (Texts.secretTitle locale), Alert.id "api-key-created", Alert.settings context.settings ] (Texts.secretIntro locale) ]
        , Text.strong made.key.name
        , CodeBlock.view [ CodeBlock.language CodeBlock.plain, CodeBlock.settings context.settings ] { id = "api-key-secret-code", label = Texts.secretLabel locale, source = made.secret }
        , CopyField.view SecretMsg [ CopyField.label (Texts.secretLabel locale), CopyField.settings context.settings ] made.secret model.secretField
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
