module Page.TenantNew exposing (Model, Msg, enter, init, isDirty, kept, update, view)

{-| New tenant: a four-step wizard (recipe 5). The slug is checked against the server while it is
typed (`Form.awaiting` / `Form.answered`), the plan step shows each plan's price in the tenant's
currency, and one POST creates the tenant and its owner invitation. A 422 goes back to the step
that owns the field (`Form.rejected`). The button is busy while the request runs, one Idempotency-Key
belongs to one create, and once the answer is in a second press does nothing (B13's double-submit).
-}

import Api
import Api.Billing as Billing
import Api.TenantNew as New exposing (Created, NewTenant, Plan)
import Api.Tenants as Tenants
import Context exposing (Context, Out(..))
import Copy
import Copy.Invoices as InvoiceTexts
import Copy.TenantNew as Texts
import Dict
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.CopyField as CopyField
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.MaskedInput as MaskedInput
import Klar.Money as Money
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Stepper as Stepper
import Klar.Text as Text
import Klar.Theme as Theme
import Ports
import Route
import Transport
import Ui
import Url.Builder


type Step
    = Organisation
    | PlanStep
    | Owner
    | Review


type alias Fields =
    { name : Form.Field String
    , slug : Form.Field String
    , country : Form.Field (Maybe String)
    , orgNumber : Form.Field (Maybe String)
    , vatId : Form.Field String
    , addressLine : Form.Field String
    , postalCode : Form.Field String
    , postalCodeNo : Form.Field (Maybe String)
    , city : Form.Field String
    , industry : Form.Field String
    , currency : Form.Field (Maybe String)
    , planKey : Form.Field (Maybe String)
    , interval : Form.Field (Maybe String)
    , seats : Form.Field (Maybe Float)
    , trialDays : Form.Field (Maybe Float)
    , ownerName : Form.Field String
    , ownerEmail : Form.Field String
    }


type alias Values =
    { name : String
    , slug : String
    , country : String
    , orgNumber : Maybe String
    , vatId : Maybe String
    , addressLine : String
    , postalCode : Maybe String
    , postalCodeNo : Maybe String
    , city : String
    , industry : Maybe String
    , currency : Maybe String
    , planKey : String
    , interval : String
    , seats : Float
    , trialDays : Float
    , ownerName : String
    , ownerEmail : String
    }


isNorway : Fields -> Form.State Step -> Bool
isNorway h state =
    Form.get h.country state == Just "NO"


abroad : Fields -> Form.State Step -> Bool
abroad h state =
    not (isNorway h state)


currencies : List String
currencies =
    [ "EUR", "SEK", "DKK", "USD", "GBP" ]


wizard : Locale -> Form.Form Step Fields Values
wizard locale =
    Spec.define "new-tenant" Fields Values
        |> Spec.step Organisation Texts.stepOrganisation
        |> Spec.with (Spec.text (Texts.name locale) |> Spec.required |> Spec.serverKey "name")
        |> Spec.with (Spec.text (Texts.slug locale) |> Spec.required |> Spec.serverKey "slug")
        |> Spec.with (Spec.choice (Ids.list identity Tenants.countries) (Texts.country locale) |> Spec.required |> Spec.serverKey "country")
        |> Spec.with (Spec.masked MaskedInput.norwegianOrganisationNumber (Texts.orgNumber locale) |> Spec.serverKey "orgNumber")
        |> Spec.with (Spec.text (Texts.vatId locale) |> Spec.serverKey "vatId")
        |> Spec.with (Spec.text (Texts.street locale) |> Spec.required |> Spec.serverKey "addressLine")
        |> Spec.with (Spec.text (Texts.postalCode locale) |> Spec.serverKey "postalCode")
        |> Spec.with (Spec.masked MaskedInput.norwegianPostalCode (Texts.postalCode locale) |> Spec.serverKey "postalCodeNo")
        |> Spec.with (Spec.text (Texts.city locale) |> Spec.required |> Spec.serverKey "city")
        |> Spec.with (Spec.text (Texts.industry locale) |> Spec.serverKey "industry")
        |> Spec.step PlanStep Texts.stepPlan
        |> Spec.with (Spec.choice (Ids.list identity currencies) (Texts.currency locale) |> Spec.serverKey "currency")
        |> Spec.with (Spec.choice (Ids.list identity Tenants.plans) (Texts.plan locale) |> Spec.required |> Spec.serverKey "planKey")
        |> Spec.with (Spec.choice (Ids.list identity [ "month", "year" ]) (Texts.intervalName locale) |> Spec.required |> Spec.serverKey "interval")
        |> Spec.with (Spec.number (Texts.seats locale) |> Spec.whole |> Spec.range 1 100000 |> Spec.required |> Spec.serverKey "seats")
        |> Spec.with (Spec.number (Texts.trialDays locale) |> Spec.whole |> Spec.range 0 60 |> Spec.required |> Spec.serverKey "trialDays")
        |> Spec.step Owner Texts.stepOwner
        |> Spec.with (Spec.text (Texts.ownerName locale) |> Spec.required |> Spec.serverKey "ownerName")
        |> Spec.with (Spec.text (Texts.ownerEmail locale) |> Spec.required |> Spec.serverKey "ownerEmail")
        |> Spec.step Review Texts.stepReview
        |> Spec.shownWhen isNorway .orgNumber
        |> Spec.requiredWhen isNorway .orgNumber
        |> Spec.shownWhen isNorway .postalCodeNo
        |> Spec.requiredWhen isNorway .postalCodeNo
        |> Spec.shownWhen abroad .postalCode
        |> Spec.requiredWhen abroad .postalCode
        |> Spec.shownWhen abroad .vatId
        |> Spec.shownWhen abroad .currency
        |> Spec.requiredWhen abroad .currency
        |> Spec.build


handles : Locale -> Fields
handles locale =
    Form.fields (wizard locale)


start : Form.State Step
start =
    let
        f =
            handles Locale.default
    in
    Form.init (wizard Locale.default)
        |> Form.set f.currency (Just "EUR")
        |> Form.set f.interval (Just "month")
        |> Form.set f.seats (Just 5)
        |> Form.set f.trialDays (Just 14)
        |> Form.markClean


type alias Model =
    { form : Form.State Step
    , plans : Remote (List Plan)
    , submitting : Bool
    , created : Maybe Created
    , linkField : CopyField.State
    , estimate : Remote Billing.FirstInvoice
    , keys : KlarApi.Keys
    }


type Msg
    = FormMsg Form.Msg
    | Next
    | Previous
    | GotPlans (Result Remote.Problem (List Plan))
    | SlugAnswered String (Result Remote.Problem { available : Bool, suggestion : String })
    | Submitted (KlarApi.Reply Created)
    | RetryPlans
    | LinkMsg CopyField.Msg
    | GotEstimate (Result Remote.Problem Billing.FirstInvoice)


init : Model
init =
    { form = start
    , plans = Remote.NotAsked
    , submitting = False
    , created = Nothing
    , linkField = CopyField.init "new-tenant-link"
    , estimate = Remote.NotAsked
    , keys = KlarApi.keys ""
    }


{-| Unsaved work: Main's `LeaveGuard` asks before leaving a wizard with entries, until the
tenant is created.
-}
isDirty : Model -> Bool
isDirty model =
    model.created == Nothing && Form.isDirty model.form


{-| The draft of a session that ended. The answer to a "Create" on its way does not come back to it, so the
page stops waiting: the same write, with the same key, is sent when the person presses again.
-}
kept : Model -> Model
kept model =
    { model | submitting = False }


fetchPlans : Context -> Cmd Msg
fetchPlans context =
    Transport.send (Settings.locale context.settings) (KlarApi.get "/api/plans" New.plansDecoder) GotPlans


{-| A finished wizard starts again; one with entries is kept (the draft survives a sign-in).
-}
enter : Context -> Model -> ( Model, Cmd Msg, List Out )
enter context model =
    let
        base =
            if model.created /= Nothing then
                init

            else
                model
    in
    ( { base | plans = Remote.refresh base.plans }, fetchPlans context, [] )


askSlug : Context -> String -> Cmd Msg
askSlug context slug =
    Transport.send (Settings.locale context.settings)
        (KlarApi.get (Url.Builder.absolute [ "api", "tenants", "slug-available" ] [ Url.Builder.string "slug" slug ]) New.slugDecoder)
        (SlugAnswered slug)


{-| The first invoice of the organisation as it will be made: the server prices it with the same
function as the bill run, from the plan, the seats, the currency and the country.
-}
askEstimate : Context -> Fields -> Form.State Step -> Cmd Msg
askEstimate context f state =
    Transport.send (Settings.locale context.settings)
        (KlarApi.query "/api/tenants/estimate"
            (Encode.object
                [ ( "planKey", Encode.string (Maybe.withDefault "" (Form.get f.planKey state)) )
                , ( "seats", Encode.int (round (Maybe.withDefault 1 (Form.get f.seats state))) )
                , ( "currency", Encode.string (currencyOf f state) )
                , ( "country", Encode.string (Maybe.withDefault "NO" (Form.get f.country state)) )
                , ( "vatId", Encode.string (Form.get f.vatId state) )
                , ( "interval", Encode.string (Maybe.withDefault "month" (Form.get f.interval state)) )
                ]
            )
            Billing.estimateDecoder
        )
        GotEstimate


currencyOf : Fields -> Form.State Step -> String
currencyOf f state =
    if isNorway f state then
        "NOK"

    else
        Maybe.withDefault "EUR" (Form.get f.currency state)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        form =
            wizard locale

        f =
            handles locale
    in
    case msg of
        GotPlans result ->
            case result of
                Ok plans ->
                    ( { model | plans = Remote.Loaded plans }, Cmd.none, [] )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        ( { model | plans = Remote.settle model.plans (Err failure) }, Cmd.none, [] )

        RetryPlans ->
            ( { model | plans = Remote.refresh model.plans }, fetchPlans context, [] )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                slug =
                    String.toLower (String.trim (Form.get f.slug state))

                changed =
                    slug /= String.toLower (String.trim (Form.get f.slug model.form)) && String.length slug >= 3
            in
            if changed then
                ( { model | form = Form.awaiting f.slug state }
                , Cmd.batch [ Cmd.map FormMsg cmd, askSlug context slug ]
                , []
                )

            else
                ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        SlugAnswered slug result ->
            case result of
                Ok answer ->
                    if answer.available then
                        ( { model | form = Form.answered f.slug slug (Ok ()) model.form }, Cmd.none, [] )

                    else
                        ( { model | form = Form.answered f.slug slug (Err (Texts.slugTaken locale answer.suggestion)) model.form }, Cmd.none, [] )

                Err failure ->
                    -- The question could not be asked: the create asks the server again.
                    ( { model | form = Form.answered f.slug slug (Ok ()) model.form }
                    , Cmd.none
                    , if KlarApi.sessionEnded failure then
                        [ SessionEnded ]

                      else
                        []
                    )

        Previous ->
            let
                ( state, cmd ) =
                    Form.back form model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        Next ->
            if model.submitting || model.created /= Nothing then
                ( model, Cmd.none, [] )

            else
                let
                    next =
                        Form.advance form model.form
                in
                case next.submit of
                    Just values ->
                        let
                            ( keys, request ) =
                                create context model.keys (currencyOf f next.state) values
                        in
                        ( { model | form = next.state, submitting = True, keys = keys }
                        , Cmd.batch [ Cmd.map FormMsg next.cmd, Transport.send locale request Submitted ]
                        , []
                        )

                    Nothing ->
                        if Form.currentStep form next.state == Just Review && Form.currentStep form model.form /= Just Review then
                            ( { model | form = next.state, estimate = Remote.Loading }
                            , Cmd.batch [ Cmd.map FormMsg next.cmd, askEstimate context f next.state ]
                            , []
                            )

                        else
                            ( { model | form = next.state }, Cmd.map FormMsg next.cmd, [] )

        GotEstimate (Ok estimate) ->
            ( { model | estimate = Remote.Loaded estimate }, Cmd.none, [] )

        GotEstimate (Err failure) ->
            if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model | estimate = Remote.settle model.estimate (Err failure) }, Cmd.none, [] )

        LinkMsg inner ->
            let
                ( field, cmd ) =
                    CopyField.update Ports.copyToClipboard inner model.linkField
            in
            ( { model | linkField = field }, Cmd.map LinkMsg cmd, [] )

        Submitted reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | submitting = False, keys = keys }
            in
            case Api.secretLost (Texts.linkLost locale) result of
                Ok created ->
                    ( { settled | created = Just created, form = Form.markClean settled.form }
                    , Cmd.none
                    , [ Notify Theme.Success (Texts.createdTitle locale created.name) ]
                    )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else if Remote.kind failure == Remote.validation && not (Dict.isEmpty (KlarApi.fields failure)) then
                        let
                            ( state, cmd ) =
                                Form.rejected
                                    (Dict.toList (KlarApi.fields failure)
                                        |> List.map (\( field, message ) -> { field = shownField f settled.form field, label = "", message = message, step = Nothing })
                                    )
                                    form
                                    settled.form
                        in
                        ( { settled | form = state }, Cmd.map FormMsg cmd, [] )

                    else
                        ( settled, Cmd.none, [ Notify Theme.Danger (Api.message locale failure) ] )


{-| A Norwegian postal code has a field of its own (four digits, masked); the server knows one name.
-}
shownField : Fields -> Form.State Step -> String -> String
shownField f state field =
    if field == "postalCode" && isNorway f state then
        "postalCodeNo"

    else
        field


postalCodeOf : Maybe String -> Maybe String -> String
postalCodeOf norwegian other =
    Maybe.withDefault (Maybe.withDefault "" other) norwegian


create : Context -> KlarApi.Keys -> String -> Values -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply Created) )
create context keys currency v =
    Context.write context
        { method = "POST"
        , url = "/api/tenants"
        , body =
            Just
                (New.encode
                    { name = v.name
                    , slug = String.toLower (String.trim v.slug)
                    , country = v.country
                    , orgNumber = v.orgNumber
                    , vatId = v.vatId
                    , addressLine = v.addressLine
                    , postalCode = postalCodeOf v.postalCodeNo v.postalCode
                    , city = v.city
                    , industry = v.industry
                    , currency = currency
                    , planKey = v.planKey
                    , interval = v.interval
                    , seats = round v.seats
                    , trialDays = round v.trialDays
                    , ownerName = v.ownerName
                    , ownerEmail = v.ownerEmail
                    }
                )
        }
        New.createdDecoder
        keys


priceText : Locale -> String -> Plan -> Maybe String
priceText locale currency plan =
    plan.prices
        |> List.filter (\p -> p.currency == currency)
        |> List.head
        |> Maybe.andThen
            (\p ->
                Money.currency currency
                    |> Maybe.andThen (\c -> Money.fromMinor c p.monthlyMinor)
                    |> Maybe.map (Money.toString locale)
            )


planOptions : Locale -> String -> List Plan -> List (Select.Option String)
planOptions locale currency plans =
    List.map
        (\plan ->
            Select.option plan.key plan.name
                |> Select.withDescription (priceText locale currency plan |> Maybe.map (Texts.perMonth locale) |> Maybe.withDefault "")
        )
        plans


stepNumber : Maybe Step -> Int
stepNumber step =
    case step of
        Just Organisation ->
            1

        Just PlanStep ->
            2

        Just Owner ->
            3

        _ ->
            4


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Copy.newTenant locale, subtitle = Texts.intro locale, actions = [] }
    , body =
        case model.created of
            Just created ->
                createdView context model created

            Nothing ->
                formView context model
    }


createdView : Context -> Model -> Created -> Html Msg
createdView context model created =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ Alert.view [ Alert.tone Theme.Success, Alert.settings context.settings ] (Texts.createdTitle locale created.name)
        , Text.paragraph (Texts.createdText locale)
        , CopyField.view LinkMsg
            [ CopyField.label (Texts.linkLabel locale), CopyField.settings context.settings ]
            (context.origin ++ created.acceptLink)
            model.linkField
        , Layout.row [ Layout.gap 2 ]
            [ Button.view
                [ Button.primary
                , Button.id "new-tenant-open"
                , Button.href (Link.internal (Route.href (Route.Tenant created.id)))
                , Button.settings context.settings
                ]
                (Texts.openTenant locale)
            ]
        ]


formView : Context -> Model -> Html Msg
formView context model =
    let
        locale =
            Settings.locale context.settings

        form =
            wizard locale

        f =
            handles locale

        v =
            Form.bind locale FormMsg form model.form

        step =
            Form.currentStep form model.form

        currency =
            currencyOf f model.form

        countryOptions =
            Remote.Loaded (List.map (\code -> Select.option code (Copy.country locale code)) Tenants.countries)

        currencyOptions =
            Remote.Loaded (List.map (\code -> Select.option code code) currencies)

        planField =
            case model.plans of
                Remote.Loaded plans ->
                    [ Form.radio v f.planKey (planOptions locale currency plans) [] ]

                _ ->
                    [ Text.paragraph (Copy.retry locale) ]

        intervalOptions =
            [ Select.option "month" (Texts.intervalMonth locale), Select.option "year" (Texts.intervalYear locale) ]

        fieldsOf =
            case step of
                Just Organisation ->
                    [ FormLayout.grid 2
                        [ Form.textInput v f.name []
                        , Form.textInput v f.slug []
                        , Form.select v f.country countryOptions []
                        , Form.maskedInput v f.orgNumber []
                        , Form.textInput v f.vatId []
                        , Form.textInput v f.addressLine []
                        , Form.maskedInput v f.postalCodeNo []
                        , Form.textInput v f.postalCode []
                        , Form.textInput v f.city []
                        , Form.textInput v f.industry []
                        ]
                    ]

                Just PlanStep ->
                    [ Form.select v f.currency currencyOptions [] ]
                        ++ planField
                        ++ [ Form.radio v f.interval intervalOptions [ Radio.horizontal ]
                           , FormLayout.grid 2
                                [ Form.numberInput v f.seats []
                                , Form.numberInput v f.trialDays []
                                ]
                           ]

                Just Owner ->
                    [ FormLayout.grid 2
                        [ Form.textInput v f.ownerName []
                        , Form.textInput v f.ownerEmail []
                        ]
                    ]

                _ ->
                    reviewView context model

        last =
            step == Just Review
    in
    FormLayout.view [ FormLayout.id "new-tenant", FormLayout.onSubmit Next, FormLayout.settings context.settings ]
        [ Form.stepper v [ Stepper.ariaLabel (Texts.stepsLabel locale) ]
        , Text.caption (Texts.stepLabel locale (stepNumber step))
        , Form.summary v
        , Form.stepBody v fieldsOf
        , FormLayout.actions
            [ Button.view
                [ Button.secondary
                , Button.id "new-tenant-back"
                , Button.disabled (step == Just Organisation || model.submitting)
                , Button.onClick Previous
                , Button.settings context.settings
                ]
                (Texts.back locale)
            , Button.view
                [ Button.primary
                , Button.submit
                , Button.id "new-tenant-next"
                , Button.loading model.submitting
                , Button.settings context.settings
                ]
                (if last then
                    Texts.create locale

                 else
                    Texts.next locale
                )
            ]
        ]


reviewView : Context -> Model -> List (Html Msg)
reviewView context model =
    let
        locale =
            Settings.locale context.settings

        f =
            handles locale

        get field =
            Form.get field model.form

        text label value =
            DescriptionList.text label value

        currency =
            currencyOf f model.form

        planKey =
            Maybe.withDefault "" (get f.planKey)

        price =
            case model.plans of
                Remote.Loaded plans ->
                    plans
                        |> List.filter (\p -> p.key == planKey)
                        |> List.head
                        |> Maybe.andThen (priceText locale currency)
                        |> Maybe.withDefault ""

                _ ->
                    ""

        number field =
            Maybe.map (round >> String.fromInt) (get field) |> Maybe.withDefault ""
    in
    [ Text.paragraph (Texts.reviewIntro locale)
    , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings context.settings ]
        [ text (Texts.name locale) (get f.name)
        , text (Texts.slug locale) (get f.slug)
        , text (Texts.country locale) (Copy.country locale (Maybe.withDefault "" (get f.country)))
        , text (Texts.orgNumber locale) (Maybe.withDefault (get f.vatId) (get f.orgNumber))
        , text (Texts.street locale)
            (get f.addressLine
                ++ ", "
                ++ (if isNorway f model.form then
                        Maybe.withDefault "" (get f.postalCodeNo)

                    else
                        get f.postalCode
                   )
                ++ " "
                ++ get f.city
            )
        , text (Texts.plan locale) (Copy.planName locale planKey)
        , text (Texts.currency locale) currency
        , text (Texts.seats locale) (number f.seats)
        , text (Texts.trialDays locale) (number f.trialDays)
        , text (Texts.ownerName locale) (get f.ownerName)
        , text (Texts.ownerEmail locale) (get f.ownerEmail)
        ]
    , if String.isEmpty price then
        Html.text ""

      else
        Text.paragraph (Texts.planPriceNote locale price)
    , estimateView context model
    ]


estimateView : Context -> Model -> Html Msg
estimateView context model =
    let
        locale =
            Settings.locale context.settings

        money =
            Money.toString locale
    in
    case model.estimate of
        Remote.Loaded invoice ->
            Layout.stack [ Layout.gap 1 ]
                ([ Text.strong (InvoiceTexts.estimateTitle locale) ]
                    ++ List.map (\line -> Text.paragraph (line.description ++ ": " ++ money line.amount)) invoice.lines
                    ++ [ Text.paragraph (InvoiceTexts.vatLine locale invoice.vatRateBp (money invoice.vat))
                       , Text.strong (InvoiceTexts.totalLine locale (money invoice.total))
                       ]
                    ++ (if invoice.vatNote /= "" then
                            [ Text.caption invoice.vatNote ]

                        else
                            []
                       )
                )

        _ ->
            Html.text ""
