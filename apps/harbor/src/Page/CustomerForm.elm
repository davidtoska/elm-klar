module Page.CustomerForm exposing (Exit(..), Model, Msg, Site, Values, fill, form, init, isDirty, update, view)

{-| Screen 5, the customer form (H10): `#/{org}/customers/new` and `#/{org}/customers/{id}/edit`.
The pattern later forms copy: one `Form.Spec` declaration (masks for the organisation number
and the postcodes, money for the credit limit, the sites as `rows`), `fill` loads a record and
is checked by `Form.Check.roundTrip` (tests/CustomerFormTest.elm), a save is one command
(`create` or `edit`, the sites with it), so nothing is saved when a site is refused; a 422 lands on its field (`sites.0.postcode` included),
and a 409 keeps the edits and shows a `ConflictResolver` against the server's version. Main
holds the `LeaveGuard` and asks `isDirty` after every step.
-}

import Api exposing (Failure)
import Api.Records exposing (Detail, Outcome)
import Api.Sales as Sales exposing (Customer)
import Context exposing (Context)
import Copy.Sales as T
import Html exposing (Html)
import Json.Encode as E
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.MaskedInput as MaskedInput
import Klar.Money as Money exposing (Money)
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.TextInput as TextInput
import Route


type alias SiteFields =
    { name : Form.Field String
    , address : Form.Field String
    , postcode : Form.Field (Maybe String)
    , contact : Form.Field String
    , access : Form.Field String
    , id : Form.Field String
    }


type alias Site =
    { name : String
    , address : Maybe String
    , postcode : Maybe String
    , contact : Maybe String
    , access : String
    , id : Maybe String
    }


type alias Fields =
    { title : Form.Field String
    , orgNumber : Form.Field (Maybe String)
    , segment : Form.Field (Maybe String)
    , email : Form.Field String
    , paymentTerms : Form.Field (Maybe Float)
    , creditLimit : Form.Field (Maybe Money)
    , accountManager : Form.Field (Maybe String)
    , sites : Form.Field (Form.Rows SiteFields)
    }


type alias Values =
    { title : String
    , orgNumber : String
    , segment : Maybe String
    , email : Maybe String
    , paymentTerms : Maybe Float
    , creditLimit : Maybe Money
    , accountManager : Maybe String
    , sites : List Site
    }


labelled : (Locale -> String) -> Spec.Spec c o -> Spec.Spec c o
labelled text =
    Spec.label text


{-| The id is not drawn, so it stands last: a new row takes the focus to its first declared field.
-}
siteForm : Locale -> Form.Form () SiteFields Site
siteForm locale =
    Spec.define "site" SiteFields Site
        |> Spec.with (Spec.text "Site name" |> labelled T.siteName |> Spec.serverKey "name" |> Spec.required)
        |> Spec.with (Spec.text "Address" |> labelled T.address |> Spec.serverKey "address")
        |> Spec.with (Spec.masked MaskedInput.norwegianPostalCode "Postcode" |> labelled T.postcode |> Spec.serverKey "postcode")
        |> Spec.with (Spec.text "Site contact" |> labelled T.contact |> Spec.serverKey "contact")
        |> Spec.with (Spec.text "Access window" |> labelled T.access |> Spec.serverKey "access" |> Spec.initial (T.usualAccess locale) |> Spec.required)
        |> Spec.with (Spec.text "Id" |> Spec.serverKey "id")
        |> Spec.build


form : Locale -> Form.Form () Fields Values
form locale =
    Spec.define "customer" Fields Values
        |> Spec.with (Spec.text "Customer name" |> labelled T.name |> Spec.serverKey "title" |> Spec.required)
        |> Spec.with (Spec.masked MaskedInput.norwegianOrganisationNumber "Organisation number" |> labelled T.orgNumber |> Spec.serverKey "orgNumber" |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "Segment" |> labelled T.segment |> Spec.serverKey "segment")
        |> Spec.with (Spec.text "Contact email" |> labelled T.email |> Spec.serverKey "email")
        |> Spec.with (Spec.number "Payment terms" |> labelled T.paymentTerms |> Spec.serverKey "paymentTerms" |> Spec.whole |> Spec.range 0 120)
        |> Spec.with (Spec.money Money.nok "Credit limit" |> labelled T.creditLimit |> Spec.serverKey "creditLimit")
        |> Spec.with (Spec.choice Ids.string "Account manager" |> labelled T.manager |> Spec.serverKey "accountManager")
        |> Spec.with (Spec.rows { label = "Delivery sites", item = T.site } (siteForm locale) |> labelled T.sites |> Spec.serverKey "sites")
        |> Spec.build


fields : Fields
fields =
    Form.fields (form Locale.en)


{-| Loads values into a form state; `valuesOf` turns a stored customer into them.
-}
fill : Values -> Form.State () -> Form.State ()
fill values state =
    state
        |> Form.set fields.title values.title
        |> Form.set fields.orgNumber (Just values.orgNumber)
        |> Form.set fields.segment values.segment
        |> Form.set fields.email (Maybe.withDefault "" values.email)
        |> Form.set fields.paymentTerms values.paymentTerms
        |> Form.set fields.creditLimit values.creditLimit
        |> Form.set fields.accountManager values.accountManager
        |> Form.fillRows fields.sites fillSite values.sites


fillSite : Site -> SiteFields -> Form.State () -> Form.State ()
fillSite site row state =
    state
        |> Form.set row.id (Maybe.withDefault "" site.id)
        |> Form.set row.name site.name
        |> Form.set row.address (Maybe.withDefault "" site.address)
        |> Form.set row.postcode site.postcode
        |> Form.set row.contact (Maybe.withDefault "" site.contact)
        |> Form.set row.access site.access


valuesOf : Customer -> Values
valuesOf c =
    let
        text s =
            if s == "" then
                Nothing

            else
                Just s
    in
    { title = c.title
    , orgNumber = c.orgNumber
    , segment = text c.segment
    , email = text c.email
    , paymentTerms = Maybe.map toFloat c.paymentTerms
    , creditLimit = Money.fromMinor Money.nok c.creditLimit
    , accountManager = text c.accountManager
    , sites = List.map (\s -> { id = text s.id, name = s.name, address = text s.address, postcode = text s.postcode, contact = text s.contact, access = s.access }) c.sites
    }


type alias Model =
    { id : String
    , visit : Int
    , form : Form.State ()
    , base : Remote Customer
    , latest : Remote Customer
    , colleagues : Remote (List { id : String, label : String })
    , conflict : ConflictResolver.State
    , pending : Maybe { ticket : Submission.Ticket, values : Values }
    , sequence : Int
    , revision : Int
    }


type Msg
    = FormMsg Form.Msg
    | Loaded (Result Failure Detail)
    | Save
    | Saved (Result Failure Outcome)
    | GotColleagues (Result Failure (List { id : String, label : String }))
    | GotLatest (Result Failure Detail)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( FieldId, Maybe String ))


{-| What the page tells Main: the customer was saved (go to its page), or the session ended.
-}
type Exit
    = SavedCustomer String
    | Unauthenticated Failure


type FieldId
    = TitleField
    | OrgNumberField
    | SegmentField
    | EmailField
    | TermsField
    | LimitField
    | ManagerField


fieldIds : Ids.Ids FieldId
fieldIds =
    Ids.list fieldKey [ TitleField, OrgNumberField, SegmentField, EmailField, TermsField, LimitField, ManagerField ]


fieldKey : FieldId -> String
fieldKey id =
    case id of
        TitleField ->
            "title"

        OrgNumberField ->
            "orgNumber"

        SegmentField ->
            "segment"

        EmailField ->
            "email"

        TermsField ->
            "paymentTerms"

        LimitField ->
            "creditLimit"

        ManagerField ->
            "accountManager"


{-| `id` is "" for a new customer; an edit asks for the stored one first. `visit` is new for every
form, so that a second customer does not reuse the command ids of the first.
-}
init : (String -> String) -> Int -> String -> ( Model, Cmd Msg )
init scope visit id =
    ( { id = id
      , visit = visit
      , form = Form.init (form Locale.en)
      , base =
            if id == "" then
                Remote.NotAsked

            else
                Remote.Loading
      , latest = Remote.NotAsked
      , colleagues = Remote.Loading
      , conflict = ConflictResolver.init "customer-conflict"
      , pending = Nothing
      , sequence = 0
      , revision = 0
      }
    , Cmd.batch
        [ Sales.getColleagues scope GotColleagues
        , if id == "" then
            Cmd.none

          else
            Sales.getCustomer scope id Loaded
        ]
    )


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Maybe Exit )
update ctx scope msg model =
    case msg of
        FormMsg inner ->
            Form.update (form ctx.locale) inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, Nothing ))

        Loaded result ->
            case result of
                Ok detail ->
                    let
                        customer =
                            Sales.customerOf detail
                    in
                    ( { model | base = Remote.Loaded customer, revision = customer.revision, form = Form.markClean (fill (valuesOf customer) (Form.init (form ctx.locale))) }, Cmd.none, Nothing )

                Err failure ->
                    ( { model | base = Remote.Failed (Api.failureProblem failure) }, Cmd.none, unauthenticated failure )

        Save ->
            let
                attempt =
                    Form.submit ctx.locale (form ctx.locale) model.form
            in
            case attempt.request of
                Just request ->
                    ( { model | form = attempt.state, pending = Just request }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Sales.send scope
                            { key = commandKey ctx model
                            , id = model.id
                            , revision = model.revision
                            , action =
                                if model.id == "" then
                                    "create"

                                else
                                    "edit"
                            , fields = wireFields request.values
                            }
                            Saved
                        ]
                    , Nothing
                    )

                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

        GotColleagues result ->
            ( { model | colleagues = Remote.settle model.colleagues (Result.mapError Api.failureProblem result) }, Cmd.none, Nothing )

        Saved result ->
            case ( model.pending, result ) of
                ( Just _, Ok outcome ) ->
                    finish ctx { model | revision = outcome.revision, sequence = model.sequence + 1 } (Ok outcome) |> (\( m, cmd ) -> ( m, cmd, Just (SavedCustomer outcome.record) ))

                ( Just _, Err failure ) ->
                    let
                        ( next, cmd ) =
                            -- A lost answer keeps the command key, so Try again sends the same command.
                            finish ctx
                                (if failure.status == 0 then
                                    model

                                 else
                                    { model | sequence = model.sequence + 1 }
                                )
                                (Err failure)
                    in
                    if failure.status == 409 && model.id /= "" then
                        ( { next | latest = Remote.Loading }, Cmd.batch [ cmd, Sales.getCustomer scope model.id GotLatest ], Nothing )

                    else
                        ( next, cmd, unauthenticated failure )

                ( Nothing, _ ) ->
                    ( model, Cmd.none, Nothing )

        GotLatest result ->
            ( { model | latest = Remote.settle model.latest (Result.map Sales.customerOf result |> Result.mapError Api.failureProblem) }, Cmd.none, Nothing )

        ConflictMsg inner ->
            ConflictResolver.update inner model.conflict |> (\( c, cmd ) -> ( { model | conflict = c }, Cmd.map ConflictMsg cmd, Nothing ))

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model | form = List.foldl (applyChoice ctx.locale model theirs) model.form choices, base = Remote.Loaded theirs, revision = theirs.revision, latest = Remote.NotAsked, conflict = ConflictResolver.reset model.conflict }, Cmd.none, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )


commandKey : Context -> Model -> String
commandKey ctx model =
    String.join "-" [ ctx.keySeed, "customer", String.fromInt model.visit, model.id, String.fromInt model.sequence ]


finish : Context -> Model -> Result Failure Outcome -> ( Model, Cmd Msg )
finish ctx model result =
    case model.pending of
        Just request ->
            let
                ( state, cmd ) =
                    Form.finish request.ticket (result |> Result.map (\_ -> T.saved ctx.locale) |> Result.mapError (Api.toSubmission ctx.locale)) (form ctx.locale) model.form
            in
            ( { model
                | form =
                    case result of
                        Ok _ ->
                            Form.markClean state

                        Err _ ->
                            state
                , pending = Nothing
              }
            , Cmd.map FormMsg cmd
            )

        Nothing ->
            ( model, Cmd.none )


unauthenticated : Failure -> Maybe Exit
unauthenticated failure =
    if failure.status == 401 then
        Just (Unauthenticated failure)

    else
        Nothing


wireFields : Values -> List ( String, String )
wireFields values =
    [ ( "title", values.title )
    , ( "orgNumber", values.orgNumber )
    , ( "segment", Maybe.withDefault "" values.segment )
    , ( "email", Maybe.withDefault "" values.email )
    , ( "paymentTerms", values.paymentTerms |> Maybe.map (round >> String.fromInt) |> Maybe.withDefault "" )
    , ( "creditLimit", values.creditLimit |> Maybe.map (Money.toMinor >> String.fromInt) |> Maybe.withDefault "0" )
    , ( "accountManager", Maybe.withDefault "" values.accountManager )
    , ( "sites", E.encode 0 (E.list encodeSite values.sites) )
    ]


encodeSite : Site -> E.Value
encodeSite site =
    E.object
        [ ( "id", E.string (Maybe.withDefault "" site.id) )
        , ( "name", E.string site.name )
        , ( "address", E.string (Maybe.withDefault "" site.address) )
        , ( "postcode", E.string (Maybe.withDefault "" site.postcode) )
        , ( "contact", E.string (Maybe.withDefault "" site.contact) )
        , ( "access", E.string site.access )
        ]



-- The 409: base (what the form was loaded from), yours (the form), theirs (the server now).


versions : Model -> Customer -> (Customer -> a) -> a -> { base : Maybe a, yours : Maybe a, theirs : Maybe a }
versions model theirs read yours =
    { base = Remote.toMaybe model.base |> Maybe.map read, yours = Just yours, theirs = Just (read theirs) }


conflictFields : Locale -> Model -> Customer -> List (ConflictResolver.Field FieldId)
conflictFields locale model theirs =
    let
        get field =
            Form.get field model.form
    in
    [ ConflictResolver.field TitleField (T.name locale) (versions model theirs .title (get fields.title))
    , ConflictResolver.field OrgNumberField (T.orgNumber locale) (versions model theirs .orgNumber (get fields.orgNumber |> Maybe.withDefault ""))
    , ConflictResolver.field SegmentField (T.segment locale) (versions model theirs .segment (get fields.segment |> Maybe.withDefault ""))
    , ConflictResolver.field EmailField (T.email locale) (versions model theirs .email (get fields.email))
    , ConflictResolver.fieldWith String.fromInt TermsField (T.paymentTerms locale) (termsVersions model theirs)
    , ConflictResolver.fieldWith (minorText locale) LimitField (T.creditLimit locale) (limitVersions model theirs)
    , ConflictResolver.field ManagerField (T.manager locale) (versions model theirs (.accountManager >> colleagueName model) (get fields.accountManager |> Maybe.withDefault "" |> colleagueName model))
    ]


managerVersions : Model -> Customer -> { base : Maybe String, yours : Maybe String, theirs : Maybe String }
managerVersions model theirs =
    versions model theirs .accountManager (Form.get fields.accountManager model.form |> Maybe.withDefault "")


colleagueName : Model -> String -> String
colleagueName model id =
    Remote.toMaybe model.colleagues |> Maybe.withDefault [] |> List.filter (\c -> c.id == id) |> List.head |> Maybe.map .label |> Maybe.withDefault id


termsVersions : Model -> Customer -> { base : Maybe Int, yours : Maybe Int, theirs : Maybe Int }
termsVersions model theirs =
    { base = Remote.toMaybe model.base |> Maybe.andThen .paymentTerms, yours = Form.get fields.paymentTerms model.form |> Maybe.map round, theirs = theirs.paymentTerms }


limitVersions : Model -> Customer -> { base : Maybe Int, yours : Maybe Int, theirs : Maybe Int }
limitVersions model theirs =
    versions model theirs .creditLimit (Form.get fields.creditLimit model.form |> Maybe.map Money.toMinor |> Maybe.withDefault 0)


minorText : Locale -> Int -> String
minorText locale minor =
    Money.fromMinor Money.nok minor |> Maybe.map (Money.toString locale) |> Maybe.withDefault (String.fromInt minor)


applyChoice : Locale -> Model -> Customer -> ( FieldId, Maybe String ) -> Form.State () -> Form.State ()
applyChoice locale model theirs ( id, chosen ) state =
    let
        text =
            Maybe.withDefault "" chosen

        typed toText versionsOf =
            ConflictResolver.resolvedValue fieldIds toText id (versionsOf model theirs) model.conflict |> Maybe.andThen identity
    in
    case id of
        TitleField ->
            Form.set fields.title text state

        OrgNumberField ->
            Form.set fields.orgNumber chosen state

        SegmentField ->
            Form.set fields.segment chosen state

        EmailField ->
            Form.set fields.email text state

        TermsField ->
            Form.set fields.paymentTerms (typed String.fromInt termsVersions |> Maybe.map toFloat) state

        LimitField ->
            Form.set fields.creditLimit (typed (minorText locale) limitVersions |> Maybe.andThen (Money.fromMinor Money.nok)) state

        ManagerField ->
            Form.set fields.accountManager (typed (colleagueName model) managerVersions) state



-- View


view : Context -> (Msg -> msg) -> Model -> Html msg
view ctx toMsg model =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org

        back =
            if model.id == "" then
                Route.forKind org "customers"

            else
                Route.forRecord org "customers" model.id

        title =
            if model.id == "" then
                T.newCustomer locale

            else
                T.editCustomer locale
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = Route.href back, label = T.customers locale }
            ]
        , if model.latest == Remote.NotAsked then
            Html.text ""

          else
            Card.view [ Card.title (T.changedMeanwhile locale), Card.id "customer-conflict-card" ]
                [ ConflictResolver.view (ConflictMsg >> toMsg)
                    [ ConflictResolver.onApply (Merged >> toMsg), ConflictResolver.settings ctx.settings ]
                    { label = T.changedMeanwhile locale, ids = fieldIds, fields = Remote.map (conflictFields locale model) model.latest }
                    model.conflict
                ]
        , if model.id == "" then
            formView ctx toMsg back model

          else
            Layout.stack [] (RemoteView.view [ RemoteView.id "customer-form-load", RemoteView.settings ctx.settings ] model.base (\_ -> [ formView ctx toMsg back model ]))
        ]


formView : Context -> (Msg -> msg) -> Route.Route -> Model -> Html msg
formView ctx toMsg back model =
    let
        locale =
            ctx.locale

        v =
            Form.bind locale (FormMsg >> toMsg) (form locale) model.form

        segments =
            List.map (\s -> Select.option s (T.segmentName locale s)) [ "private", "public", "education", "health", "export" ]
    in
    FormLayout.view [ FormLayout.onSubmit (toMsg Save), FormLayout.settings ctx.settings ]
        [ Form.summary v
        , FormLayout.section (T.account locale)
            ""
            [ FormLayout.grid 2
                [ Form.textInput v fields.title []
                , Form.maskedInput v fields.orgNumber []
                , Form.select v fields.segment (Remote.Loaded segments) []
                , Form.textInput v fields.email []
                , Form.numberInput v fields.paymentTerms [ NumberInput.hint (T.paymentTermsHint locale) ]
                , Form.moneyInput v fields.creditLimit []
                , Form.select v fields.accountManager (Remote.map (List.map (\c -> Select.option c.id c.label)) model.colleagues) [ Select.valueText (colleagueName model) ]
                ]
            ]
        , FormLayout.section (T.sites locale)
            (T.accessHint locale)
            (List.indexedMap (siteView ctx v) (Form.rowFields fields.sites model.form)
                ++ [ Form.addRow v fields.sites [] (T.addSite locale) ]
            )
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry (toMsg Save), FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Button.view [ Button.primary, Button.id "customer-save", Button.submit, Button.settings ctx.settings ] (T.save locale)
            , Button.view [ Button.secondary, Button.href (Link.internal (Route.href back)), Button.settings ctx.settings ] (T.cancel locale)
            ]
        ]


siteView : Context -> Form.View msg -> Int -> SiteFields -> Html msg
siteView ctx v index row =
    Card.view [ Card.title (T.site ctx.locale ++ " " ++ String.fromInt (index + 1)) ]
        [ FormLayout.grid 2
            [ Form.textInput v row.name []
            , Form.textInput v row.address []
            , Form.maskedInput v row.postcode []
            , Form.textInput v row.contact []
            , Form.textInput v row.access [ TextInput.hint (T.accessHint ctx.locale) ]
            ]
        , Form.removeRow v fields.sites index [ Button.secondary ]
        ]
