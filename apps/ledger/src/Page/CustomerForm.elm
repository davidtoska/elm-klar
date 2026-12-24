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
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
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
        |> Spec.with (Spec.number "Payment days" |> Spec.required |> Spec.whole |> Spec.range 0 120 |> Spec.serverKey "paymentDays" |> Spec.label Words.paymentDays)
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


{-| A new customer starts in Norway, in kroner, with 30 days and Norwegian documents.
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


type ConflictField
    = CName
    | CEmail
    | CCountry
    | CCurrency


conflictIds : Ids ConflictField
conflictIds =
    Ids.list
        (\id ->
            case id of
                CName ->
                    "name"

                CEmail ->
                    "email"

                CCountry ->
                    "country"

                CCurrency ->
                    "currency"
        )
        [ CName, CEmail, CCountry, CCurrency ]


type alias Model =
    { mode : Mode
    , id : Maybe Int
    , customer : Remote Api.Customers.Detail
    , form : Form.State ()
    , base : Maybe Api.Customers.Customer
    , latest : Remote Api.Customers.Customer
    , conflict : ConflictResolver.State
    , keys : Api.Keys
    }


type Msg
    = GotCustomer (Result Api.Failure Api.Customers.Detail)
    | Reload
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Api.Customers.Customer)
    | GotLatest (Result Api.Failure Api.Customers.Customer)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( ConflictField, Maybe String ))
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
      , keys = Api.initKeys seed
      }
    , case id of
        Just customerId ->
            load customerId

        Nothing ->
            Cmd.none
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
                        , form = Form.markClean (fill (valuesOf loaded.customer) (Form.init form))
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

                    revision =
                        model.base |> Maybe.map .revision |> Maybe.withDefault 0

                    notesText =
                        model.base |> Maybe.map .notes |> Maybe.withDefault ""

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
                                        "/api/customers/" ++ String.fromInt id

                                    Nothing ->
                                        "/api/customers"
                            , key = key
                            , body = Just (body revision r.values notesText)
                            , decoder = Api.Customers.customerDecoder
                            , toMsg = Saved r.ticket
                            }
                in
                ( { model | form = attempt.state, keys = keys }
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
                    , GoTo (Route.href (Route.CustomerDetail saved.id))
                    )

                Err failure ->
                    if failure.status == 401 then
                        -- the draft stays; the form is no longer busy when the same person signs in again
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, Unauthorized )

                    else if failure.status == 409 then
                        case Api.current Api.Customers.customerDecoder failure of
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
        Just customerId ->
            Ui.get ("/api/customers/" ++ String.fromInt customerId) Api.Customers.customerDecoder GotLatest

        Nothing ->
            Cmd.none


applyChoice : ( ConflictField, Maybe String ) -> Form.State () -> Form.State ()
applyChoice ( field, value ) state =
    case field of
        CName ->
            Form.set fields.name (Maybe.withDefault "" value) state

        CEmail ->
            Form.set fields.email (Maybe.withDefault "" value) state

        CCountry ->
            Form.set fields.country (Maybe.withDefault "" value) state

        CCurrency ->
            Form.set fields.currency value state


conflictFields : Settings -> Model -> Api.Customers.Customer -> List (ConflictResolver.Field ConflictField)
conflictFields settings model theirs =
    let
        locale =
            Settings.locale settings

        one id label mine base their =
            ConflictResolver.field id label { base = Maybe.map base model.base, yours = mine, theirs = Just (their theirs) }
    in
    [ one CName (Lists.name locale) (Just (Form.get fields.name model.form)) .name .name
    , one CEmail (Words.email locale) (Just (Form.get fields.email model.form)) .email .email
    , one CCountry (Lists.country locale) (Just (Form.get fields.country model.form)) .country .country
    , one CCurrency (Lists.currency locale) (Form.get fields.currency model.form) .currency .currency
    ]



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
                , labels =
                    [ ( Form.domId fields.name, Lists.name locale )
                    , ( Form.domId fields.email, Words.email locale )
                    , ( Form.domId fields.country, Lists.country locale )
                    , ( Form.domId fields.currency, Lists.currency locale )
                    , ( Form.domId fields.vatNo, Words.vatNo locale )
                    , ( Form.domId fields.paymentDays, Words.paymentDays locale )
                    , ( Form.domId fields.orgNo, Words.orgNo locale )
                    , ( Form.domId fields.address, Words.address locale )
                    , ( Form.domId fields.postalCode, Words.postalCode locale )
                    , ( Form.domId fields.city, Words.city locale )
                    , ( Form.domId fields.contactName, Words.contactName locale )
                    , ( Form.domId fields.phone, Words.phone locale )
                    , ( Form.domId fields.language, Words.language locale )
                    , ( Form.domId fields.creditLimit, Words.creditLimit locale )
                    ]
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
            [ Form.textInput bound f.name [ TextInput.label (Lists.name locale), TextInput.autofocus, TextInput.settings settings ]
            , Form.textInput bound f.country [ TextInput.label (Lists.country locale), TextInput.hint (Words.countryHint locale), TextInput.maxLength 2, TextInput.settings settings ]
            , Form.maskedInput bound f.orgNo [ MaskedInput.label (Words.orgNo locale), MaskedInput.settings settings ]
            , Form.textInput bound f.vatNo [ TextInput.label (Words.vatNo locale), TextInput.settings settings ]
            ]
        ]
    , FormLayout.section (Words.sectionContact locale)
        ""
        [ FormLayout.grid 2
            [ Form.textInput bound f.contactName [ TextInput.label (Words.contactName locale), TextInput.settings settings ]
            , Form.textInput bound f.email [ TextInput.label (Words.email locale), TextInput.email, TextInput.settings settings ]
            , Form.textInput bound f.phone [ TextInput.label (Words.phone locale), TextInput.settings settings ]
            , Form.textInput bound f.address [ TextInput.label (Words.address locale), TextInput.settings settings ]
            , Form.textInput bound f.postalCode [ TextInput.label (Words.postalCode locale), TextInput.settings settings ]
            , Form.textInput bound f.city [ TextInput.label (Words.city locale), TextInput.settings settings ]
            ]
        ]
    , FormLayout.section (Words.sectionTerms locale)
        ""
        [ FormLayout.grid 2
            [ Form.select bound
                f.currency
                (Remote.Loaded (List.map (\c -> Select.option c c) Api.currencies))
                [ Select.label (Lists.currency locale), Select.settings settings ]
            , Form.numberInput bound f.paymentDays [ NumberInput.label (Words.paymentDays locale), NumberInput.decimals 0, NumberInput.settings settings ]
            , Form.select bound
                f.language
                (Remote.Loaded [ Select.option "nb" (Words.languageNb locale), Select.option "en" (Words.languageEn locale) ])
                [ Select.label (Words.language locale), Select.settings settings ]
            , Form.numberInput bound f.creditLimit [ NumberInput.label (Words.creditLimit locale), NumberInput.decimals 2, NumberInput.settings settings ]
            , Form.switch bound f.active [ Switch.label (Words.activeLabel locale), Switch.settings settings ]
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
                    [ ConflictResolver.onApply Merged, ConflictResolver.onRetry ReloadLatest, ConflictResolver.settings settings ]
                    { label = Words.conflictTitle locale
                    , ids = conflictIds
                    , fields = Remote.map (conflictFields settings model) model.latest
                    }
                    model.conflict
                ]
