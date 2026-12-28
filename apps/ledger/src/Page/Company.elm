module Page.Company exposing (Model, Msg, Values, fill, form, init, isDirty, sample, update, view)

{-| The company (screen 43): the seller printed on every invoice, the invoice terms and the
amount from which a bill needs two approvals. A save on a record someone else changed opens a
`ConflictResolver` over all the fields; `isDirty` feeds the application's `LeaveGuard`.
-}

import Api.Json exposing (nokMoney, req)
import Copy
import Copy.Customers as Words
import Copy.Lists as Lists
import Copy.Setup as S
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.MaskedInput as MaskedInput
import Klar.Money as Money exposing (Money)
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Ui exposing (Effect(..))


type alias Fields =
    { name : Form.Field String
    , orgNo : Form.Field (Maybe String)
    , address : Form.Field String
    , postalCode : Form.Field String
    , city : Form.Field String
    , bankAccountNo : Form.Field String
    , iban : Form.Field String
    , terms : Form.Field (Maybe Float)
    , threshold : Form.Field (Maybe Money)
    , fee : Form.Field (Maybe Money)
    , feeMax : Form.Field (Maybe Money)
    }


type alias Values =
    { name : String
    , orgNo : String
    , address : Maybe String
    , postalCode : Maybe String
    , city : Maybe String
    , bankAccountNo : String
    , iban : Maybe String
    , terms : Float
    , threshold : Money
    , fee : Money
    , feeMax : Money
    }


{-| The record: what the form holds, and the version it was read at.
-}
type alias Company =
    { values : Values
    , version : Int
    }


form : Form.Form () Fields Values
form =
    Spec.define "company" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.label Lists.name)
        |> Spec.with (Spec.masked MaskedInput.norwegianOrganisationNumber "Organisation number" |> Spec.required |> Spec.serverKey "orgNo" |> Spec.label S.orgNo)
        |> Spec.with (Spec.text "Address" |> Spec.rules [ Validate.maxLength 120 ] |> Spec.label Words.address)
        |> Spec.with (Spec.text "Postal code" |> Spec.serverKey "postalCode" |> Spec.rules [ Validate.maxLength 12 ] |> Spec.label S.postalCode)
        |> Spec.with (Spec.text "City" |> Spec.rules [ Validate.maxLength 60 ] |> Spec.label Words.city)
        |> Spec.with (Spec.text "Bank account" |> Spec.required |> Spec.serverKey "bankAccountNo" |> Spec.rules [ Validate.maxLength 16 ] |> Spec.label S.bankAccount)
        |> Spec.with (Spec.text "IBAN" |> Spec.rules [ Validate.maxLength 40 ])
        |> Spec.with (Spec.number "Invoice terms" |> Spec.range 0 120 |> Spec.serverKey "invoiceTermsDays" |> Spec.label S.terms |> Spec.required |> Ui.wholeNumber)
        |> Spec.with (Spec.money Money.nok "Second approval from" |> Spec.required |> Spec.serverKey "billApprovalThreshold" |> Spec.label S.threshold)
        |> Spec.with (Spec.money Money.nok "Reminder fee" |> Spec.required |> Spec.serverKey "reminderFee" |> Spec.label S.reminderFee)
        |> Spec.with (Spec.money Money.nok "Highest reminder fee" |> Spec.required |> Spec.serverKey "reminderFeeMax" |> Spec.label S.reminderFeeMax)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| A record that loads into the form and reads back unchanged: a value in every field.
-}
sample : Values
sample =
    { name = "Fjordvik Handel AS"
    , orgNo = "923456783"
    , address = Just "Strandkaien 14"
    , postalCode = Just "5013"
    , city = Just "Bergen"
    , bankAccountNo = "12345678903"
    , iban = Just "NO7112345678903"
    , terms = 30
    , threshold = Money.fromMinor Money.nok 10000000 |> Maybe.withDefault (Money.zero Money.nok)
    , fee = Money.fromMinor Money.nok 3500 |> Maybe.withDefault (Money.zero Money.nok)
    , feeMax = Money.fromMinor Money.nok 7000 |> Maybe.withDefault (Money.zero Money.nok)
    }


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.name v.name
        |> Form.set fields.orgNo (Just v.orgNo)
        |> Form.set fields.address (Maybe.withDefault "" v.address)
        |> Form.set fields.postalCode (Maybe.withDefault "" v.postalCode)
        |> Form.set fields.city (Maybe.withDefault "" v.city)
        |> Form.set fields.bankAccountNo v.bankAccountNo
        |> Form.set fields.iban (Maybe.withDefault "" v.iban)
        |> Form.set fields.terms (Just v.terms)
        |> Form.set fields.threshold (Just v.threshold)
        |> Form.set fields.fee (Just v.fee)
        |> Form.set fields.feeMax (Just v.feeMax)


decoder : Decoder Company
decoder =
    let
        optional =
            Decode.map
                (\text ->
                    if String.isEmpty text then
                        Nothing

                    else
                        Just text
                )
                Decode.string
    in
    Decode.map2 Company
        (Decode.succeed Values
            |> req "name" Decode.string
            |> req "orgNo" Decode.string
            |> req "address" optional
            |> req "postalCode" optional
            |> req "city" optional
            |> req "bankAccountNo" Decode.string
            |> req "iban" optional
            |> req "invoiceTermsDays" Decode.float
            |> Api.Json.andMap (nokMoney "billApprovalThreshold")
            |> Api.Json.andMap (nokMoney "reminderFee")
            |> Api.Json.andMap (nokMoney "reminderFeeMax")
        )
        (Decode.field "version" Decode.int)


encode : Int -> Values -> Encode.Value
encode version v =
    let
        text =
            Maybe.withDefault "" >> Encode.string
    in
    Encode.object
        [ ( "name", Encode.string v.name )
        , ( "orgNo", Encode.string v.orgNo )
        , ( "address", text v.address )
        , ( "postalCode", text v.postalCode )
        , ( "city", text v.city )
        , ( "bankAccountNo", Encode.string v.bankAccountNo )
        , ( "iban", text v.iban )
        , ( "invoiceTermsDays", Encode.int (round v.terms) )
        , ( "billApprovalThreshold", Encode.int (Money.toMinor v.threshold) )
        , ( "reminderFee", Encode.int (Money.toMinor v.fee) )
        , ( "reminderFeeMax", Encode.int (Money.toMinor v.feeMax) )
        , ( "version", Encode.int version )
        ]


type Conflicting
    = CName
    | COrgNo
    | CAddress
    | CPostalCode
    | CCity
    | CBank
    | CIban
    | CTerms
    | CThreshold
    | CFee
    | CFeeMax


conflictIds : Ids Conflicting
conflictIds =
    Ids.list
        (\id ->
            case id of
                CName ->
                    "name"

                COrgNo ->
                    "orgNo"

                CAddress ->
                    "address"

                CPostalCode ->
                    "postalCode"

                CCity ->
                    "city"

                CBank ->
                    "bankAccountNo"

                CIban ->
                    "iban"

                CTerms ->
                    "terms"

                CThreshold ->
                    "threshold"

                CFee ->
                    "fee"

                CFeeMax ->
                    "feeMax"
        )
        [ CName, COrgNo, CAddress, CPostalCode, CCity, CBank, CIban, CTerms, CThreshold, CFee, CFeeMax ]


type alias Model =
    { company : Remote Company
    , form : Form.State ()
    , latest : Maybe Company
    , conflict : ConflictResolver.State
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem Company)
    | Reload
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Company)
    | ConflictMsg ConflictResolver.Msg
    | Merged


init : String -> ( Model, Cmd Msg )
init seed =
    ( { company = Remote.refresh Remote.NotAsked
      , form = Form.init form
      , latest = Nothing
      , conflict = ConflictResolver.init "company-conflict"
      , keys = KlarApi.keys (seed ++ "-company")
      }
    , load
    )


load : Cmd Msg
load =
    Ui.get "/api/company" decoder Got


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        Got result ->
            let
                ( company, effect ) =
                    Ui.settle model.company result
            in
            ( { model
                | company = company
                , form =
                    case result of
                        Ok loaded ->
                            Form.markClean (fill loaded.values (Form.init form))

                        Err _ ->
                            model.form
              }
            , Cmd.none
            , effect
            )

        Reload ->
            ( { model | company = Remote.refresh model.company }, load, NoEffect )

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
                        Form.submit locale form model.form

                    version =
                        Remote.toMaybe model.company |> Maybe.map .version |> Maybe.withDefault 0

                    send r =
                        Ui.write locale { method = "PUT", url = "/api/company", body = Just (encode version r.values) } decoder (Saved r.ticket) model.keys

                    ( keys, sent ) =
                        Maybe.map send attempt.request |> Maybe.withDefault ( model.keys, Cmd.none )
                in
                ( { model | form = attempt.state, keys = keys, latest = Nothing, conflict = ConflictResolver.reset model.conflict }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sent ]
                , NoEffect
                )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> S.saved locale) |> Result.mapError KlarApi.submissionError)
                        form
                        model.form

                next =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok saved ->
                    ( { next | form = Form.markClean (fill saved.values state), company = Remote.Loaded saved }, Cmd.map FormMsg cmd, NoEffect )

                Err failure ->
                    ( { next
                        | latest =
                            if Remote.kind failure == Remote.conflict then
                                Remote.extension "current" decoder failure

                            else
                                Nothing
                      }
                    , Cmd.map FormMsg cmd
                    , Ui.unauthorized failure
                    )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    ConflictResolver.update inner model.conflict
            in
            ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, NoEffect )

        Merged ->
            case ( model.latest, Remote.toMaybe model.company ) of
                ( Just theirs, Just base ) ->
                    ( { model
                        | form = merge locale model base.values theirs.values
                        , company = Remote.Loaded theirs
                        , latest = Nothing
                        , conflict = ConflictResolver.reset model.conflict
                      }
                      -- the panel goes away with the button that was pressed
                    , Form.focus fields.name |> Cmd.map FormMsg
                    , NoEffect
                    )

                _ ->
                    ( model, Cmd.none, NoEffect )


{-| The three versions of every field. The text ones are compared as text, the days and the amount
as what they are.
-}
textVersions : Values -> Values -> List { id : Conflicting, label : Locale -> String, field : Form.Field String, base : String, theirs : String }
textVersions base theirs =
    let
        text =
            Maybe.withDefault ""
    in
    [ { id = CName, label = Lists.name, field = fields.name, base = base.name, theirs = theirs.name }
    , { id = CAddress, label = Words.address, field = fields.address, base = text base.address, theirs = text theirs.address }
    , { id = CPostalCode, label = S.postalCode, field = fields.postalCode, base = text base.postalCode, theirs = text theirs.postalCode }
    , { id = CCity, label = Words.city, field = fields.city, base = text base.city, theirs = text theirs.city }
    , { id = CBank, label = S.bankAccount, field = fields.bankAccountNo, base = base.bankAccountNo, theirs = theirs.bankAccountNo }
    , { id = CIban, label = S.iban, field = fields.iban, base = text base.iban, theirs = text theirs.iban }
    ]


type alias Versions a =
    { base : Maybe a, yours : Maybe a, theirs : Maybe a }


orgNoVersions : Model -> Values -> Values -> Versions String
orgNoVersions model base theirs =
    { base = Just base.orgNo, yours = Form.get fields.orgNo model.form, theirs = Just theirs.orgNo }


termsVersions : Model -> Values -> Values -> Versions Float
termsVersions model base theirs =
    { base = Just base.terms, yours = Form.get fields.terms model.form, theirs = Just theirs.terms }


moneyVersions : Form.Field (Maybe Money) -> (Values -> Money) -> Model -> Values -> Values -> Versions Money
moneyVersions field get model base theirs =
    { base = Just (get base), yours = Form.get field model.form, theirs = Just (get theirs) }


conflictFields : Locale -> Model -> Values -> Values -> List (ConflictResolver.Field Conflicting)
conflictFields locale model base theirs =
    List.map
        (\v -> ConflictResolver.field v.id (v.label locale) { base = Just v.base, yours = Just (Form.get v.field model.form), theirs = Just v.theirs })
        (textVersions base theirs)
        ++ [ ConflictResolver.field COrgNo (S.orgNo locale) (orgNoVersions model base theirs)
           , ConflictResolver.fieldWith String.fromFloat CTerms (S.terms locale) (termsVersions model base theirs)
           , ConflictResolver.fieldWith (Money.toString locale) CThreshold (S.threshold locale) (moneyVersions fields.threshold .threshold model base theirs)
           , ConflictResolver.fieldWith (Money.toString locale) CFee (S.reminderFee locale) (moneyVersions fields.fee .fee model base theirs)
           , ConflictResolver.fieldWith (Money.toString locale) CFeeMax (S.reminderFeeMax locale) (moneyVersions fields.feeMax .feeMax model base theirs)
           ]


{-| The form with the winner of every field.
-}
merge : Locale -> Model -> Values -> Values -> Form.State ()
merge locale model base theirs =
    let
        take toText id versions set state =
            case ConflictResolver.resolvedValue conflictIds toText id versions model.conflict of
                Just winner ->
                    set winner state

                Nothing ->
                    state
    in
    List.foldl
        (\v -> take identity v.id { base = Just v.base, yours = Just (Form.get v.field model.form), theirs = Just v.theirs } (Maybe.withDefault "" >> Form.set v.field))
        model.form
        (textVersions base theirs)
        |> take identity COrgNo (orgNoVersions model base theirs) (Form.set fields.orgNo)
        |> take String.fromFloat CTerms (termsVersions model base theirs) (Form.set fields.terms)
        |> take (Money.toString locale) CThreshold (moneyVersions fields.threshold .threshold model base theirs) (Form.set fields.threshold)
        |> take (Money.toString locale) CFee (moneyVersions fields.fee .fee model base theirs) (Form.set fields.fee)
        |> take (Money.toString locale) CFeeMax (moneyVersions fields.feeMax .feeMax model base theirs) (Form.set fields.feeMax)



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = S.company locale, subtitle = S.companyIntro locale, back = Nothing, actions = [], badges = [] }
        , Card.view [ Card.title (S.onInvoices locale), Card.headingLevel 2, Card.id "company-body" ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.company
                (\base ->
                    [ Ui.formFrame settings
                        { id = "company-form"
                        , form = form
                        , state = model.form
                        , toMsg = FormMsg
                        , onSave = Save
                        , saveLabel = Words.saveLabel locale
                        , cancel = Nothing
                        , body = body settings
                        }
                    , case model.latest of
                        Just theirs ->
                            viewConflict settings model base.values theirs.values

                        Nothing ->
                            Html.text ""
                    ]
                )
            )
        ]


viewConflict : Settings -> Model -> Values -> Values -> Html Msg
viewConflict settings model base theirs =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ Alert.view [ Alert.tone Theme.Warning, Alert.id "company-conflict-alert", Alert.title (S.companyConflict locale), Alert.settings settings ] (Words.conflictText locale)
        , ConflictResolver.view ConflictMsg
            [ ConflictResolver.onApply (\_ -> Merged), ConflictResolver.settings settings ]
            { label = S.companyConflict locale
            , ids = conflictIds
            , fields = Remote.Loaded (conflictFields locale model base theirs)
            }
            model.conflict
        ]


body : Settings -> Form.View Msg -> Fields -> List (Html Msg)
body settings bound f =
    let
        locale =
            Settings.locale settings

        text field =
            Form.textInput bound field [ TextInput.settings settings ]
    in
    [ FormLayout.grid 2
        [ text f.name
        , Form.maskedInput bound f.orgNo [ MaskedInput.settings settings ]
        , text f.address
        , text f.postalCode
        , text f.city
        , text f.bankAccountNo
        , text f.iban
        ]
    , FormLayout.section (S.termsSection locale)
        ""
        [ FormLayout.grid 2
            [ Form.numberInput bound f.terms [ NumberInput.settings settings ]
            , Form.moneyInput bound f.threshold [ MoneyInput.hint (S.thresholdHint locale), MoneyInput.settings settings ]
            , Form.moneyInput bound f.fee [ MoneyInput.hint (S.reminderFeeHint locale), MoneyInput.settings settings ]
            , Form.moneyInput bound f.feeMax [ MoneyInput.settings settings ]
            ]
        ]
    ]
