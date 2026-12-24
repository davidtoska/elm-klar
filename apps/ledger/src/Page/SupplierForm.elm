module Page.SupplierForm exposing
    ( Mode(..)
    , Model
    , Msg
    , Values
    , blank
    , fill
    , form
    , init
    , isDirty
    , sample
    , update
    , view
    )

{-| The supplier form (screens 31, new and edit): the customer form's pattern with a bank account
number (the server checks the MOD11 digit and the error lands on the field), an IBAN for foreign
suppliers and the default VAT code. A 409 is an `Alert` with Reload; `isDirty` feeds the
application's `LeaveGuard`.
-}

import Api
import Api.Accounts
import Api.Suppliers exposing (Supplier)
import Copy
import Copy.Customers as Words
import Copy.Lists as Lists
import Copy.Suppliers as S
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.MaskedInput as MaskedInput
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui exposing (Effect(..))


type Mode
    = New
    | Edit


type alias Fields =
    { name : Form.Field String
    , country : Form.Field String
    , orgNo : Form.Field (Maybe String)
    , email : Form.Field String
    , address : Form.Field String
    , postalCode : Form.Field String
    , city : Form.Field String
    , currency : Form.Field (Maybe String)
    , bankAccountNo : Form.Field String
    , iban : Form.Field String
    , paymentDays : Form.Field (Maybe Float)
    , defaultAccount : Form.Field (Maybe Int)
    , defaultVatCode : Form.Field String
    , active : Form.Field Bool
    }


type alias Values =
    { name : String
    , country : String
    , orgNo : Maybe String
    , email : Maybe String
    , address : Maybe String
    , postalCode : Maybe String
    , city : Maybe String
    , currency : String
    , bankAccountNo : Maybe String
    , iban : Maybe String
    , paymentDays : Float
    , defaultAccount : Maybe Int
    , defaultVatCode : Maybe String
    , active : Bool
    }


form : Form.Form () Fields Values
form =
    Spec.define "supplier" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.label Lists.name)
        |> Spec.with (Spec.text "Country" |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 2 ] |> Spec.label Lists.country)
        |> Spec.with (Spec.masked MaskedInput.norwegianOrganisationNumber "Organisation number" |> Spec.serverKey "orgNo" |> Spec.label Words.orgNo)
        |> Spec.with (Spec.text "Email" |> Spec.rules [ Validate.email ] |> Spec.label Words.email)
        |> Spec.with (Spec.text "Address" |> Spec.rules [ Validate.maxLength 120 ] |> Spec.label Words.address)
        |> Spec.with (Spec.text "Postal code" |> Spec.serverKey "postalCode" |> Spec.rules [ Validate.maxLength 12 ] |> Spec.label Words.postalCode)
        |> Spec.with (Spec.text "City" |> Spec.rules [ Validate.maxLength 60 ] |> Spec.label Words.city)
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.required |> Spec.label Lists.currency)
        |> Spec.with (Spec.text "Bank account" |> Spec.serverKey "bankAccountNo" |> Spec.rules [ Validate.maxLength 16 ] |> Spec.label S.bankAccount)
        |> Spec.with (Spec.text "IBAN" |> Spec.rules [ Validate.maxLength 40 ] |> Spec.label S.iban)
        |> Spec.with (Spec.number "Payment days" |> Spec.required |> Spec.whole |> Spec.range 0 120 |> Spec.serverKey "paymentDays" |> Spec.label Words.paymentDays)
        |> Spec.with (Spec.choice Ids.int "Default account" |> Spec.serverKey "defaultAccountId" |> Spec.label S.defaultAccount)
        |> Spec.with (Spec.text "Default VAT code" |> Spec.serverKey "defaultVatCode" |> Spec.rules [ Validate.maxLength 4 ] |> Spec.label S.vatCode)
        |> Spec.with (Spec.toggle "Active" |> Spec.label Words.activeLabel)
        |> Spec.shownWhen isNorway .orgNo
        |> Spec.build


fields : Fields
fields =
    Form.fields form


isNorway : Fields -> Form.State () -> Bool
isNorway handles state =
    String.toUpper (String.trim (Form.get handles.country state)) == "NO"


{-| A record that loads into the form and reads back unchanged: a different value in every field.
-}
sample : Values
sample =
    { name = "Nordhavn Rederiutstyr"
    , country = "NO"
    , orgNo = Just "987654325"
    , email = Just "post@nordhavn.example"
    , address = Just "Kaiveien 4"
    , postalCode = Just "5003"
    , city = Just "Bergen"
    , currency = "EUR"
    , bankAccountNo = Just "12345678903"
    , iban = Just "NO9386011117947"
    , paymentDays = 45
    , defaultAccount = Just 4300
    , defaultVatCode = Just "1"
    , active = False
    }


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.name v.name
        |> Form.set fields.country v.country
        |> Form.set fields.orgNo v.orgNo
        |> Form.set fields.email (Maybe.withDefault "" v.email)
        |> Form.set fields.address (Maybe.withDefault "" v.address)
        |> Form.set fields.postalCode (Maybe.withDefault "" v.postalCode)
        |> Form.set fields.city (Maybe.withDefault "" v.city)
        |> Form.set fields.currency (Just v.currency)
        |> Form.set fields.bankAccountNo (Maybe.withDefault "" v.bankAccountNo)
        |> Form.set fields.iban (Maybe.withDefault "" v.iban)
        |> Form.set fields.paymentDays (Just v.paymentDays)
        |> Form.set fields.defaultAccount v.defaultAccount
        |> Form.set fields.defaultVatCode (Maybe.withDefault "" v.defaultVatCode)
        |> Form.set fields.active v.active


valuesOf : Supplier -> Values
valuesOf s =
    let
        text value =
            if String.isEmpty value then
                Nothing

            else
                Just value
    in
    { name = s.name
    , country = s.country
    , orgNo = text s.orgNo
    , email = text s.email
    , address = text s.address
    , postalCode = text s.postalCode
    , city = text s.city
    , currency = s.currency
    , bankAccountNo = text s.bankAccountNo
    , iban = text s.iban
    , paymentDays = toFloat s.paymentDays
    , defaultAccount = s.defaultAccountId
    , defaultVatCode = text s.defaultVatCode
    , active = s.active
    }


{-| A new supplier starts in Norway, in kroner, with 30 days.
-}
blank : Form.State ()
blank =
    fill
        { name = ""
        , country = "NO"
        , orgNo = Nothing
        , email = Nothing
        , address = Nothing
        , postalCode = Nothing
        , city = Nothing
        , currency = "NOK"
        , bankAccountNo = Nothing
        , iban = Nothing
        , paymentDays = 30
        , defaultAccount = Nothing
        , defaultVatCode = Nothing
        , active = True
        }
        (Form.init form)
        |> Form.markClean


type ConflictField
    = CName
    | CEmail
    | CBank
    | CCountry


conflictIds : Ids ConflictField
conflictIds =
    Ids.list
        (\id ->
            case id of
                CName ->
                    "name"

                CEmail ->
                    "email"

                CBank ->
                    "bankAccountNo"

                CCountry ->
                    "country"
        )
        [ CName, CEmail, CBank, CCountry ]


type alias Model =
    { mode : Mode
    , id : Maybe Int
    , supplier : Remote Supplier
    , form : Form.State ()
    , base : Maybe Supplier
    , latest : Remote Supplier
    , conflict : ConflictResolver.State
    , keys : Api.Keys
    , accounts : Remote (List Api.Accounts.Account)
    }


type Msg
    = GotSupplier (Result Api.Failure Supplier)
    | GotAccounts (Result Api.Failure (List Api.Accounts.Account))
    | Reload
    | FormMsg Form.Msg
    | GotLatest (Result Api.Failure Supplier)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( ConflictField, Maybe String ))
    | ReloadLatest
    | Save
    | Saved Submission.Ticket (Result Api.Failure Supplier)


init : String -> Mode -> Maybe Int -> ( Model, Cmd Msg )
init seed mode id =
    ( { mode = mode
      , id = id
      , supplier = Remote.NotAsked |> Remote.refresh
      , form = blank
      , base = Nothing
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "supplier-conflict"
      , keys = Api.initKeys seed
      , accounts = Remote.NotAsked |> Remote.refresh
      }
    , Cmd.batch
        [ case id of
            Just supplierId ->
                load supplierId

            Nothing ->
                Cmd.none
        , loadAccounts
        ]
    )


{-| The accounts a bill line may default to: active expense accounts that can be posted to.
-}
loadAccounts : Cmd Msg
loadAccounts =
    Ui.get "/api/accounts?kind=expense&postable=true&active=true&pageSize=200&sort=code"
        (Decode.field "items" (Decode.list Api.Accounts.accountDecoder))
        GotAccounts


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/suppliers/" ++ String.fromInt id) Api.Suppliers.supplierDecoder GotSupplier


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


body : Int -> Values -> Encode.Value
body revision v =
    let
        text value =
            Encode.string (Maybe.withDefault "" value)
    in
    Encode.object
        [ ( "name", Encode.string v.name )
        , ( "country", Encode.string (String.toUpper v.country) )
        , ( "orgNo", text v.orgNo )
        , ( "email", text v.email )
        , ( "address", text v.address )
        , ( "postalCode", text v.postalCode )
        , ( "city", text v.city )
        , ( "currency", Encode.string v.currency )
        , ( "bankAccountNo", text v.bankAccountNo )
        , ( "iban", text v.iban )
        , ( "paymentDays", Encode.int (round v.paymentDays) )
        , ( "defaultAccountId", Maybe.map Encode.int v.defaultAccount |> Maybe.withDefault Encode.null )
        , ( "defaultVatCode", text v.defaultVatCode )
        , ( "active", Encode.bool v.active )
        , ( "version", Encode.int revision )
        ]


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotAccounts result ->
            let
                ( accounts, effect ) =
                    Ui.settle model.accounts result
            in
            ( { model | accounts = accounts }, Cmd.none, effect )

        GotSupplier result ->
            let
                ( supplier, effect ) =
                    Ui.settle model.supplier result
            in
            case result of
                Ok loaded ->
                    ( { model
                        | supplier = supplier
                        , base = Just loaded
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                        , form = Form.markClean (fill (valuesOf loaded) (Form.init form))
                      }
                    , Cmd.none
                    , effect
                    )

                Err _ ->
                    ( { model | supplier = supplier }, Cmd.none, effect )

        Reload ->
            case model.id of
                Just id ->
                    ( { model | supplier = Remote.refresh model.supplier }, load id, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, NoEffect )

            else
                let
                    attempt =
                        Form.submit (Settings.locale settings) form model.form

                    ( key, keys ) =
                        Api.takeKey model.keys

                    send r =
                        Api.requestIn (Settings.locale settings)
                            { method =
                                if model.mode == New then
                                    "POST"

                                else
                                    "PUT"
                            , path =
                                case model.id of
                                    Just id ->
                                        "/api/suppliers/" ++ String.fromInt id

                                    Nothing ->
                                        "/api/suppliers"
                            , key = key
                            , body =
                                Just
                                    (body (model.base |> Maybe.map .revision |> Maybe.withDefault 0) r.values)
                            , decoder = Api.Suppliers.supplierDecoder
                            , toMsg = Saved r.ticket
                            }
                in
                ( { model | form = attempt.state, keys = keys, latest = Remote.NotAsked, conflict = ConflictResolver.reset model.conflict }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> Words.saved (Settings.locale settings)) |> Result.mapError Api.submissionError)
                        form
                        model.form

                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok saved ->
                    ( { model | form = Form.markClean state, keys = keys, base = Just saved }
                    , Cmd.map FormMsg cmd
                    , GoTo (Route.href Route.Suppliers)
                    )

                Err failure ->
                    if failure.status == 409 then
                        case Api.current Api.Suppliers.supplierDecoder failure of
                            Just theirs ->
                                ( { model | form = state, keys = keys, latest = Remote.settle (Remote.refresh model.latest) (Ok theirs) }
                                , Cmd.map FormMsg cmd
                                , NoEffect
                                )

                            Nothing ->
                                ( { model | form = state, keys = keys, latest = Remote.refresh model.latest }
                                , Cmd.batch [ Cmd.map FormMsg cmd, latestCmd model.id ]
                                , NoEffect
                                )

                    else
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, Ui.unauthorized failure )

        GotLatest result ->
            let
                ( latest, effect ) =
                    Ui.settle model.latest result
            in
            ( { model | latest = latest }, Cmd.none, effect )

        ReloadLatest ->
            ( { model | latest = Remote.refresh model.latest }, latestCmd model.id, NoEffect )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    ConflictResolver.update inner model.conflict
            in
            ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, NoEffect )

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model
                        | form = List.foldl applyChoice model.form choices
                        , base = Just theirs
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                      }
                    , Cmd.none
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )


latestCmd : Maybe Int -> Cmd Msg
latestCmd id =
    case id of
        Just supplierId ->
            Ui.get ("/api/suppliers/" ++ String.fromInt supplierId) Api.Suppliers.supplierDecoder GotLatest

        Nothing ->
            Cmd.none


applyChoice : ( ConflictField, Maybe String ) -> Form.State () -> Form.State ()
applyChoice ( field, value ) state =
    case field of
        CName ->
            Form.set fields.name (Maybe.withDefault "" value) state

        CEmail ->
            Form.set fields.email (Maybe.withDefault "" value) state

        CBank ->
            Form.set fields.bankAccountNo (Maybe.withDefault "" value) state

        CCountry ->
            Form.set fields.country (Maybe.withDefault "" value) state


conflictFields : Settings -> Model -> Supplier -> List (ConflictResolver.Field ConflictField)
conflictFields settings model theirs =
    let
        locale =
            Settings.locale settings

        one id label mine base their =
            ConflictResolver.field id label { base = Maybe.map base model.base, yours = mine, theirs = Just (their theirs) }
    in
    [ one CName (Lists.name locale) (Just (Form.get fields.name model.form)) .name .name
    , one CEmail (Words.email locale) (Just (Form.get fields.email model.form)) .email .email
    , one CBank (S.bankAccount locale) (Just (Form.get fields.bankAccountNo model.form)) .bankAccountNo .bankAccountNo
    , one CCountry (Lists.country locale) (Just (Form.get fields.country model.form)) .country .country
    ]


viewConflict : Settings -> Model -> Html Msg
viewConflict settings model =
    let
        locale =
            Settings.locale settings
    in
    case model.latest of
        Remote.NotAsked ->
            Html.text ""

        _ ->
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.id "supplier-conflict-alert", Alert.title (S.conflict locale), Alert.settings settings ] (Words.conflictText locale)
                , ConflictResolver.view ConflictMsg
                    [ ConflictResolver.onApply Merged, ConflictResolver.onRetry ReloadLatest, ConflictResolver.settings settings ]
                    { label = S.conflict locale
                    , ids = conflictIds
                    , fields = Remote.map (conflictFields settings model) model.latest
                    }
                    model.conflict
                ]



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        title =
            if model.mode == New then
                S.newSupplier locale

            else
                S.editSupplier locale

        cancel =
            Route.href Route.Suppliers

        frame =
            [ Ui.formFrame settings
                { id = "supplier-form"
                , form = form
                , state = model.form
                , toMsg = FormMsg
                , onSave = Save
                , saveLabel = Words.saveLabel locale
                , cancel = Just cancel
                , labels =
                    [ ( Form.domId fields.name, Lists.name locale )
                    , ( Form.domId fields.country, Lists.country locale )
                    , ( Form.domId fields.orgNo, Words.orgNo locale )
                    , ( Form.domId fields.email, Words.email locale )
                    , ( Form.domId fields.address, Words.address locale )
                    , ( Form.domId fields.postalCode, Words.postalCode locale )
                    , ( Form.domId fields.city, Words.city locale )
                    , ( Form.domId fields.currency, Lists.currency locale )
                    , ( Form.domId fields.bankAccountNo, S.bankAccount locale )
                    , ( Form.domId fields.iban, S.iban locale )
                    , ( Form.domId fields.paymentDays, Words.paymentDays locale )
                    , ( Form.domId fields.defaultAccount, S.defaultAccount locale )
                    , ( Form.domId fields.defaultVatCode, S.vatCode locale )
                    ]
                , body = sections settings model.accounts
                }
            , viewConflict settings model
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = title, subtitle = "", back = Just ( cancel, S.suppliers locale ), actions = [], badges = [] }
        , Card.view [ Card.title title, Card.headingLevel 2, Card.id "supplier-body" ]
            (if model.mode == New then
                frame

             else
                RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                    model.supplier
                    (\_ -> frame)
            )
        ]


sections : Settings -> Remote (List Api.Accounts.Account) -> Form.View Msg -> Fields -> List (Html Msg)
sections settings accounts bound f =
    let
        locale =
            Settings.locale settings
    in
    [ FormLayout.section (Words.sectionCompany locale)
        ""
        [ FormLayout.grid 2
            [ Form.textInput bound f.name [ TextInput.label (Lists.name locale), TextInput.autofocus, TextInput.settings settings ]
            , Form.textInput bound f.country [ TextInput.label (Lists.country locale), TextInput.hint (Words.countryHint locale), TextInput.maxLength 2, TextInput.settings settings ]
            , Form.maskedInput bound f.orgNo [ MaskedInput.label (Words.orgNo locale), MaskedInput.settings settings ]
            ]
        ]
    , FormLayout.section (Words.sectionContact locale)
        ""
        [ FormLayout.grid 2
            [ Form.textInput bound f.email [ TextInput.label (Words.email locale), TextInput.email, TextInput.settings settings ]
            , Form.textInput bound f.address [ TextInput.label (Words.address locale), TextInput.settings settings ]
            , Form.textInput bound f.postalCode [ TextInput.label (Words.postalCode locale), TextInput.settings settings ]
            , Form.textInput bound f.city [ TextInput.label (Words.city locale), TextInput.settings settings ]
            ]
        ]
    , FormLayout.section (S.sectionPayment locale)
        ""
        [ FormLayout.grid 2
            [ Form.textInput bound f.bankAccountNo [ TextInput.label (S.bankAccount locale), TextInput.settings settings ]
            , Form.textInput bound f.iban [ TextInput.label (S.iban locale), TextInput.settings settings ]
            , Form.select bound
                f.currency
                (Remote.Loaded (List.map (\c -> Select.option c c) Api.currencies))
                [ Select.label (Lists.currency locale), Select.settings settings ]
            , Form.numberInput bound f.paymentDays [ NumberInput.label (Words.paymentDays locale), NumberInput.decimals 0, NumberInput.settings settings ]
            , Form.select bound
                f.defaultAccount
                (Remote.map (List.map (\a -> Select.option a.id (a.code ++ " " ++ Locale.pick locale { nb = a.nameNb, en = a.name }))) accounts)
                [ Select.label (S.defaultAccount locale), Select.clearable, Select.settings settings ]
            , Form.textInput bound f.defaultVatCode [ TextInput.label (S.vatCode locale), TextInput.settings settings ]
            , Form.switch bound f.active [ Switch.label (Words.activeLabel locale), Switch.settings settings ]
            ]
        ]
    ]
