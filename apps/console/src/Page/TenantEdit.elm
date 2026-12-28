module Page.TenantEdit exposing (Model, Msg, Values, enter, fillValues, init, isDirty, kept, tenantForm, update, view)

{-| Edit tenant: the model for every form of the application (PATTERNS.md). The form is a
`Form.Spec`; Save goes through `Form.submit` / `Form.finish` with `Api.toSubmission`, so a 422
lands on its fields. A 409 keeps the draft, fetches the server's version and opens the
`ConflictResolver` with base (what the form was loaded from), yours and theirs; the merge
writes the choices into the draft and the next save sends the new version (recipes 2, 14).
-}

import Api
import Api.TenantEdit as TenantEdit exposing (Editable)
import Api.Tenants as Tenants
import Context exposing (Context, Out(..))
import Copy
import Copy.TenantEdit as Texts
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Route
import Transport
import Ui


type alias Fields =
    { name : Form.Field String
    , billingEmail : Form.Field String
    , country : Form.Field (Maybe String)
    , orgNumber : Form.Field String
    , vatId : Form.Field String
    , addressLine : Form.Field String
    , postalCode : Form.Field String
    , city : Form.Field String
    , timezone : Form.Field String
    , tags : Form.Field (List String)
    , theme : Form.Field (Maybe String)
    }


type alias Values =
    { name : String
    , billingEmail : String
    , country : String
    , orgNumber : Maybe String
    , vatId : Maybe String
    , addressLine : String
    , postalCode : String
    , city : String
    , timezone : String
    , tags : List String
    , theme : Maybe String
    }


{-| The form, declared once per language; `serverKey` is the server's JSON name of each field.
-}
tenantForm : Locale -> Form.Form () Fields Values
tenantForm locale =
    Spec.define "tenant" Fields Values
        |> Spec.with (Spec.text (Texts.name locale) |> Spec.required |> Spec.serverKey "name")
        |> Spec.with (Spec.text (Texts.billingEmail locale) |> Spec.required |> Spec.serverKey "billingEmail")
        |> Spec.with (Spec.choice (Ids.list identity Tenants.countries) (Texts.country locale) |> Spec.required |> Spec.serverKey "country")
        |> Spec.with (Spec.text (Texts.orgNumber locale) |> Spec.serverKey "orgNumber")
        |> Spec.with (Spec.text (Texts.vatId locale) |> Spec.serverKey "vatId")
        |> Spec.with (Spec.text (Texts.address locale) |> Spec.required |> Spec.serverKey "addressLine")
        |> Spec.with (Spec.text (Texts.postalCode locale) |> Spec.required |> Spec.serverKey "postalCode")
        |> Spec.with (Spec.text (Texts.city locale) |> Spec.required |> Spec.serverKey "city")
        |> Spec.with (Spec.text (Texts.timezone locale) |> Spec.required |> Spec.serverKey "timezone")
        |> Spec.with (Spec.tags (Texts.tags locale) |> Spec.atMost 12 |> Spec.serverKey "tags")
        |> Spec.with (Spec.choice (Ids.list identity themeKeys) (Texts.theme locale) |> Spec.serverKey "theme")
        |> Spec.checkFields norwegianPostalCode
        |> Spec.build


{-| The rule the server also keeps: a Norwegian postal code is four digits. (New tenant has a masked
field for it; here the country can change under a code that is already written.)
-}
norwegianPostalCode : Locale -> Fields -> Form.State () -> List (Form.Problem ())
norwegianPostalCode locale f state =
    let
        code =
            String.trim (Form.get f.postalCode state)
    in
    if Form.get f.country state == Just "NO" && code /= "" && not (String.length code == 4 && String.all Char.isDigit code) then
        [ Form.problem f.postalCode (Texts.postalCodeNorway locale) ]

    else
        []


themeKeys : List String
themeKeys =
    List.map Theme.key Theme.all


fieldsOf : Locale -> Fields
fieldsOf locale =
    Form.fields (tenantForm locale)


type alias Model =
    { id : Int
    , base : Remote Editable
    , form : Form.State ()
    , latest : Remote Editable
    , conflict : ConflictResolver.State
    , keys : KlarApi.Keys
    , saved : Bool
    }


type Msg
    = Got Int (Result Remote.Problem Editable)
    | Retry
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Editable)
    | GotLatest (Result Remote.Problem Editable)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( String, Maybe String ))


init : Model
init =
    { id = 0
    , base = Remote.NotAsked
    , form = Form.init (tenantForm Klar.Locale.default)
    , latest = Remote.NotAsked
    , conflict = ConflictResolver.init "tenant-conflict"
    , keys = KlarApi.keys ""
    , saved = False
    }


{-| Main asks before leaving a page with unsaved edits (LeaveGuard).
-}
isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


fetch : Context -> Int -> (Result Remote.Problem Editable -> Msg) -> Cmd Msg
fetch context id toMsg =
    Transport.send (Settings.locale context.settings) (KlarApi.get ("/api/tenants/" ++ String.fromInt id) TenantEdit.decoder) toMsg


{-| The same tenant with a dirty draft keeps the draft (it survives a sign-in); another
tenant starts from the server.
-}
enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context id model =
    if model.id == id && Form.isDirty model.form then
        ( model, Cmd.none, [] )

    else
        ( { init | id = id, base = Remote.refresh Remote.NotAsked, keys = KlarApi.keys "" }
        , fetch context id (Got id)
        , []
        )


fill : Locale -> Editable -> Form.State () -> Form.State ()
fill locale e state =
    let
        f =
            fieldsOf locale
    in
    state
        |> Form.set f.name e.name
        |> Form.set f.billingEmail e.billingEmail
        |> Form.set f.country (Just e.country)
        |> Form.set f.orgNumber e.orgNumber
        |> Form.set f.vatId e.vatId
        |> Form.set f.addressLine e.addressLine
        |> Form.set f.postalCode e.postalCode
        |> Form.set f.city e.city
        |> Form.set f.timezone e.timezone
        |> Form.set f.tags e.tags
        |> Form.set f.theme e.theme


{-| A record written into a form, for the round-trip test of `tests/FormsTest.elm`.
-}
fillValues : Locale -> Values -> Form.State () -> Form.State ()
fillValues locale v state =
    let
        f =
            fieldsOf locale
    in
    state
        |> Form.set f.name v.name
        |> Form.set f.billingEmail v.billingEmail
        |> Form.set f.country (Just v.country)
        |> Form.set f.orgNumber (Maybe.withDefault "" v.orgNumber)
        |> Form.set f.vatId (Maybe.withDefault "" v.vatId)
        |> Form.set f.addressLine v.addressLine
        |> Form.set f.postalCode v.postalCode
        |> Form.set f.city v.city
        |> Form.set f.timezone v.timezone
        |> Form.set f.tags v.tags
        |> Form.set f.theme v.theme


{-| The draft of a session that ended. The answer to a save on its way does not come back to it, so the form
stops waiting: the same save, with the same key, is sent when the person presses again.
-}
kept : Model -> Model
kept model =
    let
        form =
            tenantForm Klar.Locale.default
    in
    case ( Submission.status (Form.submission model.form), Form.toValues Klar.Locale.default form model.form ) of
        ( FormLayout.Submitting, Ok values ) ->
            { model | form = Form.revert form model.form |> fillValues Klar.Locale.default values, latest = Remote.NotAsked }

        _ ->
            { model | latest = Remote.NotAsked }


{-| One choice of the conflict view, written into the draft.
-}
applyChoice : Locale -> ( String, Maybe String ) -> Form.State () -> Form.State ()
applyChoice locale ( key, chosen ) state =
    let
        f =
            fieldsOf locale

        value =
            Maybe.withDefault "" chosen
    in
    case key of
        "name" ->
            Form.set f.name value state

        "billingEmail" ->
            Form.set f.billingEmail value state

        "country" ->
            Form.set f.country (Just value) state

        "orgNumber" ->
            Form.set f.orgNumber value state

        "vatId" ->
            Form.set f.vatId value state

        "addressLine" ->
            Form.set f.addressLine value state

        "postalCode" ->
            Form.set f.postalCode value state

        "city" ->
            Form.set f.city value state

        "timezone" ->
            Form.set f.timezone value state

        "tags" ->
            Form.set f.tags (String.split "," value |> List.map String.trim |> List.filter ((/=) "")) state

        "theme" ->
            Form.set f.theme chosen state

        _ ->
            state


{-| The draft as the server's record, for the conflict view.
-}
draft : Locale -> Form.State () -> Editable -> Editable
draft locale state e =
    let
        f =
            fieldsOf locale
    in
    { e
        | name = Form.get f.name state
        , billingEmail = Form.get f.billingEmail state
        , country = Form.get f.country state |> Maybe.withDefault e.country
        , orgNumber = Form.get f.orgNumber state
        , vatId = Form.get f.vatId state
        , addressLine = Form.get f.addressLine state
        , postalCode = Form.get f.postalCode state
        , city = Form.get f.city state
        , timezone = Form.get f.timezone state
        , tags = Form.get f.tags state
        , theme = Form.get f.theme state
    }


fieldKeys : List String
fieldKeys =
    [ "name", "billingEmail", "country", "orgNumber", "vatId", "addressLine", "postalCode", "city", "timezone", "tags", "theme" ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        form =
            tenantForm locale
    in
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | base = Remote.settle model.base (Err failure) }, Cmd.none, [] )

                    Ok e ->
                        ( { model | saved = False, base = Remote.settle model.base (Ok e), form = Form.markClean (fill locale e (Form.init form)) }, Cmd.none, [] )

        Retry ->
            ( { model | base = Remote.refresh model.base }, fetch context model.id (Got model.id), [] )

        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = next }, Cmd.map FormMsg cmd, [] )

        Save ->
            case ( model.saved, Remote.toMaybe model.base ) of
                -- The save was answered and the page is on its way to the overview: a second press
                -- (Enter twice, B13/B14) would send the new version with a new key and write twice.
                ( True, _ ) ->
                    ( model, Cmd.none, [] )

                ( False, Nothing ) ->
                    ( model, Cmd.none, [] )

                ( False, Just base ) ->
                    let
                        attempt =
                            Form.submit locale form model.form

                        edited values =
                            TenantEdit.encode
                                { base
                                    | name = values.name
                                    , billingEmail = values.billingEmail
                                    , country = values.country
                                    , orgNumber = Maybe.withDefault "" values.orgNumber
                                    , vatId = Maybe.withDefault "" values.vatId
                                    , addressLine = values.addressLine
                                    , postalCode = values.postalCode
                                    , city = values.city
                                    , timezone = values.timezone
                                    , tags = values.tags
                                    , theme = values.theme
                                }
                    in
                    case attempt.request of
                        Just r ->
                            let
                                ( keys, request ) =
                                    Context.write context
                                        { method = "PUT", url = "/api/tenants/" ++ String.fromInt model.id, body = Just (edited r.values) }
                                        TenantEdit.decoder
                                        model.keys
                            in
                            ( { model | form = attempt.state, keys = keys }
                            , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Transport.send locale request (Saved r.ticket) ]
                            , []
                            )

                        Nothing ->
                            ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( next, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Texts.saved locale) result |> Result.mapError Api.toSubmission) form model.form

                settled =
                    { model | form = next, keys = keys }
            in
            case result of
                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( settled, Cmd.map FormMsg cmd, [ SessionEnded ] )

                    else if KlarApi.code failure == "conflict" then
                        ( { settled | latest = Remote.refresh model.latest }
                        , Cmd.batch [ Cmd.map FormMsg cmd, fetch context model.id GotLatest ]
                        , []
                        )

                    else
                        ( settled, Cmd.map FormMsg cmd, [] )

                Ok saved ->
                    ( { settled | form = Form.markClean next, base = Remote.Loaded saved, saved = True }
                    , Cmd.map FormMsg cmd
                    , [ Notify Theme.Success (Texts.saved locale), Go (Route.href (Route.Tenant model.id)) ]
                    )

        GotLatest result ->
            ( { model | latest = Remote.settle model.latest result }, Cmd.none, [ FocusOn "tenant-conflict" ] )

        ConflictMsg inner ->
            let
                ( next, cmd ) =
                    ConflictResolver.update inner model.conflict
            in
            ( { model | conflict = next }, Cmd.map ConflictMsg cmd, [] )

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model
                        | form = List.foldl (applyChoice locale) model.form choices
                        , base = Remote.Loaded theirs
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                      }
                    , Cmd.none
                    , [ FocusOn "tenant-save" ]
                    )

                Nothing ->
                    ( model, Cmd.none, [] )


conflictView : Context -> Model -> Editable -> Html Msg
conflictView context model base =
    let
        locale =
            Settings.locale context.settings

        yours =
            draft locale model.form base

        label key =
            case key of
                "name" ->
                    Texts.name locale

                "billingEmail" ->
                    Texts.billingEmail locale

                "country" ->
                    Texts.country locale

                "orgNumber" ->
                    Texts.orgNumber locale

                "vatId" ->
                    Texts.vatId locale

                "addressLine" ->
                    Texts.address locale

                "postalCode" ->
                    Texts.postalCode locale

                "city" ->
                    Texts.city locale

                "timezone" ->
                    Texts.timezone locale

                "theme" ->
                    Texts.theme locale

                _ ->
                    Texts.tags locale

        fieldsFor theirs =
            fieldKeys
                |> List.map
                    (\key ->
                        ConflictResolver.field key
                            (label key)
                            { base = Just (TenantEdit.fieldValue key base)
                            , yours = Just (TenantEdit.fieldValue key yours)
                            , theirs = Just (TenantEdit.fieldValue key theirs)
                            }
                    )
    in
    if model.latest == Remote.NotAsked then
        Html.text ""

    else
        ConflictResolver.view ConflictMsg
            [ ConflictResolver.onApply Merged, ConflictResolver.settings context.settings ]
            { label = Texts.conflictTitle locale, ids = Ids.list identity fieldKeys, fields = Remote.map fieldsFor model.latest }
            model.conflict


body : Context -> Model -> Editable -> List (Html Msg)
body context model base =
    let
        locale =
            Settings.locale context.settings

        f =
            fieldsOf locale

        v =
            Form.bind locale FormMsg (tenantForm locale) model.form

        countryOptions =
            Remote.Loaded (List.map (\code -> Select.option code (Copy.country locale code)) Tenants.countries)

        themeOptions =
            Remote.Loaded (List.map (\theme -> Select.option (Theme.key theme) (Theme.name locale theme)) Theme.all)
    in
    [ conflictView context model base
    , FormLayout.view [ FormLayout.id "tenant-edit", FormLayout.onSubmit Save, FormLayout.settings context.settings ]
        [ FormLayout.requiredNote [ FormLayout.settings context.settings ]
        , Form.summary v
        , FormLayout.grid 2
            [ Form.textInput v f.name []
            , Form.textInput v f.billingEmail []
            , Form.select v f.country countryOptions []
            , Form.textInput v f.timezone []
            , Form.textInput v f.orgNumber []
            , Form.textInput v f.vatId []
            , Form.textInput v f.addressLine []
            , Form.textInput v f.postalCode []
            , Form.textInput v f.city []
            , Form.tagInput v f.tags []
            , Form.select v f.theme themeOptions []
            ]
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings context.settings ] (Form.submission model.form)
            , Button.view [ Button.primary, Button.submit, Button.id "tenant-save", Button.settings context.settings ] (Texts.save locale)
            , Button.view [ Button.secondary, Button.href (Link.internal (Route.href (Route.Tenant model.id))), Button.settings context.settings ] (Texts.cancel locale)
            ]
        ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Copy.editTenant locale, subtitle = Texts.intro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.base (body context model))
    }
