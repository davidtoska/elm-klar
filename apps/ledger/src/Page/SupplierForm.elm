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
    , parts
    , sample
    , update
    , view
    )

{-| The supplier form (screens 31, new and edit): the customer form's pattern with a bank account
number (the server checks the MOD11 digit and the error lands on the field), an IBAN for foreign
suppliers and the default VAT code. A 409 opens the `ConflictResolver`; `isDirty` feeds the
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
import Klar.Api as KlarApi
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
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
import Ledger.Merge as Merge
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
        |> Spec.with (Spec.number "Payment days" |> Spec.range 0 120 |> Spec.serverKey "paymentDays" |> Spec.label Words.paymentDays |> Spec.required |> Ui.wholeNumber)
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


stateOf : Supplier -> Form.State ()
stateOf record =
    fill (valuesOf record) (Form.init form)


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


type alias Model =
    { mode : Mode
    , id : Maybe Int
    , supplier : Remote Supplier
    , form : Form.State ()
    , base : Maybe Supplier
    , latest : Remote Supplier
    , conflict : ConflictResolver.State
    , keys : KlarApi.Keys
    , accounts : Remote (List Api.Accounts.Account)
    }


type Msg
    = GotSupplier (Result Remote.Problem Supplier)
    | GotAccounts (Result Remote.Problem (List Api.Accounts.Account))
    | Reload
    | FormMsg Form.Msg
    | GotLatest (Result Remote.Problem Supplier)
    | ConflictMsg ConflictResolver.Msg
    | Merged
    | ReloadLatest
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Supplier)


init : String -> Mode -> Maybe Int -> ( Model, Cmd Msg )
init seed mode id =
    ( { mode = mode
      , id = id
      , supplier = Remote.NotAsked |> Remote.refresh
      , form = blank
      , base = Nothing
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "supplier-conflict"
      , keys = KlarApi.keys seed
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
                        , form = Form.markClean (stateOf loaded)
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

                    send r =
                        Ui.write (Settings.locale settings)
                            { method =
                                if model.mode == New then
                                    "POST"

                                else
                                    "PUT"
                            , url =
                                case model.id of
                                    Just id ->
                                        "/api/suppliers/" ++ String.fromInt id

                                    Nothing ->
                                        "/api/suppliers"
                            , body =
                                Just
                                    (body (model.base |> Maybe.map .revision |> Maybe.withDefault 0) r.values)
                            }
                            Api.Suppliers.supplierDecoder
                            (Saved r.ticket)
                            model.keys

                    ( keys, sent ) =
                        Maybe.map send attempt.request |> Maybe.withDefault ( model.keys, Cmd.none )
                in
                ( { model | form = attempt.state, keys = keys, latest = Remote.NotAsked, conflict = ConflictResolver.reset model.conflict }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sent ]
                , NoEffect
                )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> Words.saved (Settings.locale settings)) |> Result.mapError KlarApi.submissionError)
                        form
                        model.form
            in
            case result of
                Ok saved ->
                    ( { model | form = Form.markClean state, keys = keys, base = Just saved }
                    , Cmd.map FormMsg cmd
                    , GoTo (leaveTo model)
                    )

                Err failure ->
                    if Remote.kind failure == Remote.conflict then
                        case Remote.extension "current" Api.Suppliers.supplierDecoder failure of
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

        Merged ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model
                        | form = Merge.apply (Settings.locale settings) (parts (accountName model)) model.conflict (versions model theirs)
                        , base = Just theirs
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                      }
                      -- the panel goes away with the button that was pressed
                    , Form.focus fields.name |> Cmd.map FormMsg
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


{-| The form's three versions: as loaded, as typed here, and as the other person saved it.
-}
versions : Model -> Supplier -> Merge.Versions (Form.State ())
versions model theirs =
    { base = Maybe.map stateOf model.base, yours = model.form, theirs = stateOf theirs }


{-| Every field of the form, as a conflict settles it, with the name of an account.
-}
parts : (Locale -> Int -> String) -> List (Merge.Part (Form.State ()))
parts account =
    [ Merge.text "name" Lists.name fields.name
    , Merge.text "country" Lists.country fields.country
    , Merge.choice "orgNo" Words.orgNo (\_ -> identity) fields.orgNo
    , Merge.text "email" Words.email fields.email
    , Merge.text "address" Words.address fields.address
    , Merge.text "postalCode" Words.postalCode fields.postalCode
    , Merge.text "city" Words.city fields.city
    , Merge.choice "currency" Lists.currency (\_ -> identity) fields.currency
    , Merge.text "bankAccountNo" S.bankAccount fields.bankAccountNo
    , Merge.text "iban" S.iban fields.iban
    , Merge.number "paymentDays" Words.paymentDays fields.paymentDays
    , Merge.choice "defaultAccount" S.defaultAccount account fields.defaultAccount
    , Merge.text "defaultVatCode" S.vatCode fields.defaultVatCode
    , Merge.toggle "active" Words.activeLabel fields.active
    ]


accountName : Model -> Locale -> Int -> String
accountName model locale id =
    Remote.withDefault [] model.accounts
        |> List.filter (\a -> a.id == id)
        |> List.head
        |> Maybe.map (accountLabel locale)
        |> Maybe.withDefault (String.fromInt id)


accountLabel : Locale -> Api.Accounts.Account -> String
accountLabel locale a =
    a.code ++ " " ++ Locale.pick locale { nb = a.nameNb, en = a.name }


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
                    [ ConflictResolver.onApply (\_ -> Merged), ConflictResolver.onRetry ReloadLatest, ConflictResolver.settings settings ]
                    { label = S.conflict locale
                    , ids = Ids.string
                    , fields = Remote.map (versions model >> Merge.fields locale (parts (accountName model))) model.latest
                    }
                    model.conflict
                ]


{-| Where Save and Cancel go: the page of the supplier that was edited, the list from a new one.
-}
leaveTo : Model -> String
leaveTo model =
    Route.href (model.id |> Maybe.map Route.SupplierDetail |> Maybe.withDefault Route.Suppliers)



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
            leaveTo model

        frame =
            [ Ui.formFrame settings
                { id = "supplier-form"
                , form = form
                , state = model.form
                , toMsg = FormMsg
                , onSave = Save
                , saveLabel = Words.saveLabel locale
                , cancel = Just cancel
                , body = sections settings model.accounts
                }
            , viewConflict settings model
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = title
            , subtitle = ""
            , back =
                Just
                    ( cancel
                    , if model.mode == New then
                        S.suppliers locale

                      else
                        Words.back locale
                    )
            , actions = []
            , badges = []
            }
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
            [ Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
            , Form.textInput bound f.country [ TextInput.hint (Words.countryHint locale), TextInput.maxLength 2, TextInput.settings settings ]
            , Form.maskedInput bound f.orgNo [ MaskedInput.settings settings ]
            ]
        ]
    , FormLayout.section (Words.sectionContact locale)
        ""
        [ FormLayout.grid 2
            [ Form.textInput bound f.email [ TextInput.email, TextInput.settings settings ]
            , Form.textInput bound f.address [ TextInput.settings settings ]
            , Form.textInput bound f.postalCode [ TextInput.settings settings ]
            , Form.textInput bound f.city [ TextInput.settings settings ]
            ]
        ]
    , FormLayout.section (S.sectionPayment locale)
        ""
        [ FormLayout.grid 2
            [ Form.textInput bound f.bankAccountNo [ TextInput.settings settings ]
            , Form.textInput bound f.iban [ TextInput.settings settings ]
            , Form.select bound
                f.currency
                (Remote.Loaded (List.map (\c -> Select.option c c) Api.currencies))
                [ Select.settings settings ]
            , Form.numberInput bound f.paymentDays [ NumberInput.settings settings ]
            , Form.select bound
                f.defaultAccount
                (Remote.map (List.map (\a -> Select.option a.id (accountLabel locale a))) accounts)
                [ Select.clearable, Select.settings settings ]
            , Form.textInput bound f.defaultVatCode [ TextInput.settings settings ]
            , Form.switch bound f.active [ Switch.settings settings ]
            ]
        ]
    ]
