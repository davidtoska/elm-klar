module Page.CustomerForm exposing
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

{-| The customer form (screens 11): the reference form of the application. Create and edit
share it; sections Company, Contact and Terms; the organisation number is a masked field that
shows only for Norway; the server's field errors land on their field; a 409 opens the
`ConflictResolver` with both versions; `isDirty` feeds the application's `LeaveGuard`.
-}

import Api
import Api.Customers
import Copy
import Copy.Customers as Words
import Copy.Lists as Lists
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
import Klar.Locale exposing (Locale)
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
    , email : Form.Field String
    , country : Form.Field String
    , currency : Form.Field (Maybe String)
    , vatNo : Form.Field String
    , paymentDays : Form.Field (Maybe Float)
    , active : Form.Field Bool
    , orgNo : Form.Field (Maybe String)
    , address : Form.Field String
    , postalCode : Form.Field String
    , city : Form.Field String
    , contactName : Form.Field String
    , phone : Form.Field String
    , language : Form.Field (Maybe String)
    , creditLimit : Form.Field (Maybe Float)
    }


type alias Values =
    { name : String
    , email : Maybe String
    , country : String
    , currency : String
    , vatNo : Maybe String
    , paymentDays : Float
    , active : Bool
    , orgNo : Maybe String
    , address : Maybe String
    , postalCode : Maybe String
    , city : Maybe String
    , contactName : Maybe String
    , phone : Maybe String
    , language : String
    , creditLimit : Maybe Float
    }


form : Form.Form () Fields Values
form =
    Spec.define "customer" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 100 ] |> Spec.label Lists.name)
        |> Spec.with (Spec.text "Email" |> Spec.rules [ Validate.email ] |> Spec.label Words.email)
        |> Spec.with (Spec.text "Country" |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 2 ] |> Spec.label Lists.country)
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.required |> Spec.label Lists.currency)
        |> Spec.with (Spec.text "VAT number" |> Spec.serverKey "vatNo" |> Spec.rules [ Validate.maxLength 20 ] |> Spec.label Words.vatNo)
        |> Spec.with (Spec.number "Payment days" |> Spec.range 0 120 |> Spec.serverKey "paymentDays" |> Spec.label Words.paymentDays |> Spec.required |> Ui.wholeNumber)
        |> Spec.with (Spec.toggle "Active" |> Spec.label Words.activeLabel)
        |> Spec.with (Spec.masked MaskedInput.norwegianOrganisationNumber "Organisation number" |> Spec.serverKey "orgNo" |> Spec.label Words.orgNo)
        |> Spec.with (Spec.text "Address" |> Spec.rules [ Validate.maxLength 120 ] |> Spec.label Words.address)
        |> Spec.with (Spec.text "Postal code" |> Spec.serverKey "postalCode" |> Spec.rules [ Validate.maxLength 12 ] |> Spec.label Words.postalCode)
        |> Spec.with (Spec.text "City" |> Spec.rules [ Validate.maxLength 60 ] |> Spec.label Words.city)
        |> Spec.with (Spec.text "Contact person" |> Spec.serverKey "contactName" |> Spec.rules [ Validate.maxLength 100 ] |> Spec.label Words.contactName)
        |> Spec.with (Spec.text "Phone" |> Spec.rules [ Validate.maxLength 40 ] |> Spec.label Words.phone)
        |> Spec.with (Spec.choice Ids.string "Language" |> Spec.required |> Spec.label Words.language)
        |> Spec.with (Spec.number "Credit limit" |> Spec.serverKey "creditLimit" |> Spec.label Words.creditLimit)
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
    { name = "Nordlys AS"
    , email = Just "post@nordlys.example"
    , country = "NO"
    , currency = "EUR"
    , vatNo = Just "NO987654325MVA"
    , paymentDays = 45
    , active = False
    , orgNo = Just "987654325"
    , address = Just "Storgata 1"
    , postalCode = Just "0150"
    , city = Just "Oslo"
    , contactName = Just "Kari Nordmann"
    , phone = Just "+47 22 00 00 00"
    , language = "en"
    , creditLimit = Just 25000
    }


{-| Put a record into a form state: what the edit page does with the customer it loaded, and what
the round-trip test does with `sample`.
-}
fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.name v.name
        |> Form.set fields.email (Maybe.withDefault "" v.email)
        |> Form.set fields.country v.country
        |> Form.set fields.currency (Just v.currency)
        |> Form.set fields.vatNo (Maybe.withDefault "" v.vatNo)
        |> Form.set fields.paymentDays (Just v.paymentDays)
        |> Form.set fields.active v.active
        |> Form.set fields.orgNo v.orgNo
        |> Form.set fields.address (Maybe.withDefault "" v.address)
        |> Form.set fields.postalCode (Maybe.withDefault "" v.postalCode)
        |> Form.set fields.city (Maybe.withDefault "" v.city)
        |> Form.set fields.contactName (Maybe.withDefault "" v.contactName)
        |> Form.set fields.phone (Maybe.withDefault "" v.phone)
        |> Form.set fields.language (Just v.language)
        |> Form.set fields.creditLimit v.creditLimit


valuesOf : Api.Customers.Customer -> Values
valuesOf c =
    let
        text value =
            if String.isEmpty value then
                Nothing

            else
                Just value
    in
    { name = c.name
    , email = text c.email
    , country = c.country
    , currency = c.currency
    , vatNo = text c.vatNo
    , paymentDays = toFloat c.paymentDays
    , active = c.active
    , orgNo = text c.orgNo
    , address = text c.address
    , postalCode = text c.postalCode
    , city = text c.city
    , contactName = text c.contactName
    , phone = text c.phone
    , language = c.language
    , creditLimit =
        if c.creditLimit == 0 then
            Nothing

        else
            Just (toFloat c.creditLimit / 100)
    }


stateOf : Api.Customers.Customer -> Form.State ()
stateOf record =
    fill (valuesOf record) (Form.init form)


{-| A new customer starts in Norway, in kroner, with 30 days (until the company's own terms are
known) and Norwegian documents.
-}
blank : Form.State ()
blank =
    fill
        { name = ""
        , email = Nothing
        , country = "NO"
        , currency = "NOK"
        , vatNo = Nothing
        , paymentDays = 30
        , active = True
        , orgNo = Nothing
        , address = Nothing
        , postalCode = Nothing
        , city = Nothing
        , contactName = Nothing
        , phone = Nothing
        , language = "nb"
        , creditLimit = Nothing
        }
        (Form.init form)
        |> Form.markClean


type alias Model =
    { mode : Mode
    , id : Maybe Int
    , customer : Remote Api.Customers.Detail
    , form : Form.State ()
    , base : Maybe Api.Customers.Customer
    , latest : Remote Api.Customers.Customer
    , conflict : ConflictResolver.State
    , keys : KlarApi.Keys
    }


type Msg
    = GotCustomer (Result Remote.Problem Api.Customers.Detail)
    | GotTerms (Result Remote.Problem Int)
    | Reload
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Api.Customers.Customer)
    | GotLatest (Result Remote.Problem Api.Customers.Customer)
    | ConflictMsg ConflictResolver.Msg
    | Merged
    | ReloadLatest


init : String -> Mode -> Maybe Int -> ( Model, Cmd Msg )
init seed mode id =
    ( { mode = mode
      , id = id
      , customer = Remote.NotAsked |> Remote.refresh
      , form = blank
      , base = Nothing
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "customer-conflict"
      , keys = KlarApi.keys seed
      }
    , case id of
        Just customerId ->
            load customerId

        Nothing ->
            Ui.get "/api/company" (Decode.field "invoiceTermsDays" Decode.int) GotTerms
    )


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/customers/" ++ String.fromInt id) Api.Customers.detailDecoder GotCustomer


{-| Unsaved typing, for the application's `LeaveGuard`.
-}
isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


body : Int -> Values -> String -> Encode.Value
body revision v notesText =
    let
        text value =
            Encode.string (Maybe.withDefault "" value)
    in
    Encode.object
        [ ( "name", Encode.string v.name )
        , ( "email", text v.email )
        , ( "country", Encode.string (String.toUpper v.country) )
        , ( "currency", Encode.string v.currency )
        , ( "vatNo", text v.vatNo )
        , ( "paymentDays", Encode.int (round v.paymentDays) )
        , ( "active", Encode.bool v.active )
        , ( "orgNo", text v.orgNo )
        , ( "address", text v.address )
        , ( "postalCode", text v.postalCode )
        , ( "city", text v.city )
        , ( "contactName", text v.contactName )
        , ( "phone", text v.phone )
        , ( "language", Encode.string v.language )
        , ( "creditLimit", Encode.int (round (Maybe.withDefault 0 v.creditLimit * 100)) )
        , ( "notes", Encode.string notesText )
        , ( "version", Encode.int revision )
        ]


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotCustomer result ->
            let
                ( customer, effect ) =
                    Ui.settle model.customer result
            in
            case result of
                Ok loaded ->
                    ( { model
                        | customer = customer
                        , base = Just loaded.customer
                        , form = Form.markClean (stateOf loaded.customer)
                      }
                    , Cmd.none
                    , effect
                    )

                Err _ ->
                    ( { model | customer = customer }, Cmd.none, effect )

        Reload ->
            case model.id of
                Just id ->
                    ( { model | customer = Remote.refresh model.customer }, load id, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        GotTerms result ->
            case result of
                Ok days ->
                    ( if Form.get fields.paymentDays model.form == Just 30 then
                        { model | form = Ui.byItself (Form.set fields.paymentDays (Just (toFloat days))) model.form }

                      else
                        model
                    , Cmd.none
                    , NoEffect
                    )

                Err failure ->
                    ( model, Cmd.none, Ui.unauthorized failure )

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

                    revision =
                        model.base |> Maybe.map .revision |> Maybe.withDefault 0

                    notesText =
                        model.base |> Maybe.map .notes |> Maybe.withDefault ""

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
                                        "/api/customers/" ++ String.fromInt id

                                    Nothing ->
                                        "/api/customers"
                            , body = Just (body revision r.values notesText)
                            }
                            Api.Customers.customerDecoder
                            (Saved r.ticket)
                            model.keys

                    ( keys, sent ) =
                        Maybe.map send attempt.request |> Maybe.withDefault ( model.keys, Cmd.none )
                in
                ( { model | form = attempt.state, keys = keys }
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
                    , GoTo (Route.href (Route.CustomerDetail saved.id))
                    )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        -- the draft stays; the form is no longer busy when the same person signs in again
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, Unauthorized )

                    else if Remote.kind failure == Remote.conflict then
                        case Remote.extension "current" Api.Customers.customerDecoder failure of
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
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, NoEffect )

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
                        | form = Merge.apply (Settings.locale settings) parts model.conflict (versions model theirs)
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
        Just customerId ->
            Ui.get ("/api/customers/" ++ String.fromInt customerId) Api.Customers.customerDecoder GotLatest

        Nothing ->
            Cmd.none


{-| The form's three versions: as loaded, as typed here, and as the other person saved it.
-}
versions : Model -> Api.Customers.Customer -> Merge.Versions (Form.State ())
versions model theirs =
    { base = Maybe.map stateOf model.base, yours = model.form, theirs = stateOf theirs }


{-| Every field of the form, as a conflict settles it.
-}
parts : List (Merge.Part (Form.State ()))
parts =
    [ Merge.text "name" Lists.name fields.name
    , Merge.text "country" Lists.country fields.country
    , Merge.choice "orgNo" Words.orgNo (\_ -> identity) fields.orgNo
    , Merge.text "vatNo" Words.vatNo fields.vatNo
    , Merge.text "contactName" Words.contactName fields.contactName
    , Merge.text "email" Words.email fields.email
    , Merge.text "phone" Words.phone fields.phone
    , Merge.text "address" Words.address fields.address
    , Merge.text "postalCode" Words.postalCode fields.postalCode
    , Merge.text "city" Words.city fields.city
    , Merge.choice "currency" Lists.currency (\_ -> identity) fields.currency
    , Merge.number "paymentDays" Words.paymentDays fields.paymentDays
    , Merge.choice "language" Words.language languageName fields.language
    , Merge.number "creditLimit" Words.creditLimit fields.creditLimit
    , Merge.toggle "active" Words.activeLabel fields.active
    ]


languageName : Locale -> String -> String
languageName locale code =
    if code == "nb" then
        Words.languageNb locale

    else
        Words.languageEn locale



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        title =
            if model.mode == New then
                Copy.newCustomer locale

            else
                Copy.editCustomer locale

        cancel =
            case model.id of
                Just id ->
                    Route.href (Route.CustomerDetail id)

                Nothing ->
                    Route.href Route.Customers

        frame =
            [ Ui.formFrame settings
                { id = "customer-form"
                , form = form
                , state = model.form
                , toMsg = FormMsg
                , onSave = Save
                , saveLabel = Words.saveLabel locale
                , cancel = Just cancel
                , body = sections settings
                }
            , viewConflict settings model
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = title, subtitle = "", back = Just ( cancel, Words.back locale ), actions = [], badges = [] }
        , Card.view [ Card.title title, Card.headingLevel 2, Card.id "customer-body" ]
            (if model.mode == New then
                frame

             else
                RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                    model.customer
                    (\_ -> frame)
            )
        ]


sections : Settings -> Form.View Msg -> Fields -> List (Html Msg)
sections settings bound f =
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
            , Form.textInput bound f.vatNo [ TextInput.settings settings ]
            ]
        ]
    , FormLayout.section (Words.sectionContact locale)
        ""
        [ FormLayout.grid 2
            [ Form.textInput bound f.contactName [ TextInput.settings settings ]
            , Form.textInput bound f.email [ TextInput.email, TextInput.settings settings ]
            , Form.textInput bound f.phone [ TextInput.settings settings ]
            , Form.textInput bound f.address [ TextInput.settings settings ]
            , Form.textInput bound f.postalCode [ TextInput.settings settings ]
            , Form.textInput bound f.city [ TextInput.settings settings ]
            ]
        ]
    , FormLayout.section (Words.sectionTerms locale)
        ""
        [ FormLayout.grid 2
            [ Form.select bound
                f.currency
                (Remote.Loaded (List.map (\c -> Select.option c c) Api.currencies))
                [ Select.settings settings ]
            , Form.numberInput bound f.paymentDays [ NumberInput.settings settings ]
            , Form.select bound
                f.language
                (Remote.Loaded [ Select.option "nb" (Words.languageNb locale), Select.option "en" (Words.languageEn locale) ])
                [ Select.settings settings ]
            , Form.numberInput bound f.creditLimit [ NumberInput.decimals 2, NumberInput.settings settings ]
            , Form.switch bound f.active [ Switch.settings settings ]
            ]
        ]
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
                [ Alert.view [ Alert.tone Theme.Warning, Alert.title (Words.conflictTitle locale), Alert.settings settings ] (Words.conflictText locale)
                , ConflictResolver.view ConflictMsg
                    [ ConflictResolver.onApply (\_ -> Merged), ConflictResolver.onRetry ReloadLatest, ConflictResolver.settings settings ]
                    { label = Words.conflictTitle locale
                    , ids = Ids.string
                    , fields = Remote.map (versions model >> Merge.fields locale parts) model.latest
                    }
                    model.conflict
                ]
