module Page.Customer exposing (Mode(..), Model, Msg, init, update, view)

{-| A customer: detail with its invoices, and the create/edit form with the server's
field errors and the 409 of a changed revision.
-}

import Api
import Api.Customers
import Api.Invoices
import Api.Json
import Copy.Customers as Words
import Copy.Legacy exposing (Key(..), statusBadge, t)
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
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
    = Detail
    | Edit
    | New


type alias Fields =
    { name : Form.Field String
    , email : Form.Field String
    , country : Form.Field String
    , currency : Form.Field (Maybe String)
    , vatNo : Form.Field String
    , paymentDays : Form.Field (Maybe Float)
    , active : Form.Field Bool
    , orgNo : Form.Field String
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
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 100 ])
        |> Spec.with (Spec.text "Email" |> Spec.rules [ Validate.email ])
        |> Spec.with (Spec.text "Country" |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 2 ])
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.required)
        |> Spec.with (Spec.text "VAT number" |> Spec.serverKey "vatNo" |> Spec.rules [ Validate.maxLength 20 ])
        |> Spec.with (Spec.number "Payment days" |> Spec.required |> Spec.whole |> Spec.range 0 120 |> Spec.serverKey "paymentDays")
        |> Spec.with (Spec.toggle "Active")
        |> Spec.with (Spec.text "Organisation number" |> Spec.serverKey "orgNo" |> Spec.rules [ Validate.maxLength 20 ])
        |> Spec.with (Spec.text "Address" |> Spec.rules [ Validate.maxLength 120 ])
        |> Spec.with (Spec.text "Postal code" |> Spec.serverKey "postalCode" |> Spec.rules [ Validate.maxLength 12 ])
        |> Spec.with (Spec.text "City" |> Spec.rules [ Validate.maxLength 60 ])
        |> Spec.with (Spec.text "Contact person" |> Spec.serverKey "contactName" |> Spec.rules [ Validate.maxLength 100 ])
        |> Spec.with (Spec.text "Phone" |> Spec.rules [ Validate.maxLength 40 ])
        |> Spec.with (Spec.choice Ids.string "Language" |> Spec.required)
        |> Spec.with (Spec.number "Credit limit" |> Spec.serverKey "creditLimit")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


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
    , customer : Remote Api.Customers.Customer
    , invoices : Remote ( List Api.Invoices.InvoiceRow, Int )
    , form : Form.State ()
    , base : Maybe Api.Customers.Customer
    , latest : Remote Api.Customers.Customer
    , conflict : ConflictResolver.State
    , keys : Api.Keys
    }


type Msg
    = GotCustomer (Result Api.Failure Api.Customers.Customer)
    | GotInvoices (Result Api.Failure ( List Api.Invoices.InvoiceRow, Int ))
    | Reload
    | ReloadInvoices
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Api.Customers.Customer)
    | GotLatest (Result Api.Failure Api.Customers.Customer)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( ConflictField, Maybe String ))
    | ReloadLatest
    | NoOp


blank : Form.State ()
blank =
    Form.init form
        |> Form.set fields.country "NO"
        |> Form.set fields.currency (Just "NOK")
        |> Form.set fields.paymentDays (Just 30)
        |> Form.set fields.active True
        |> Form.set fields.language (Just "nb")
        |> Form.markClean


init : String -> Mode -> Maybe Int -> ( Model, Cmd Msg )
init seed mode id =
    ( { mode = mode
      , id = id
      , customer = Remote.NotAsked |> Remote.refresh
      , invoices = Remote.NotAsked |> Remote.refresh
      , form = blank
      , base = Nothing
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "customer-conflict"
      , keys = Api.initKeys seed
      }
    , Cmd.batch
        [ case id of
            Just customerId ->
                Cmd.batch [ loadCustomer customerId, loadInvoices customerId ]

            Nothing ->
                Cmd.none
        ]
    )


loadCustomer : Int -> Cmd Msg
loadCustomer id =
    Ui.get ("/api/customers/" ++ String.fromInt id) Api.Customers.customerDecoder GotCustomer


loadInvoices : Int -> Cmd Msg
loadInvoices id =
    Ui.get ("/api/invoices?pageSize=50&customerId=" ++ String.fromInt id) (Api.Json.itemsDecoder Api.Invoices.invoiceRowDecoder) GotInvoices


toForm : Api.Customers.Customer -> Form.State ()
toForm customer =
    Form.init form
        |> Form.set fields.name customer.name
        |> Form.set fields.email customer.email
        |> Form.set fields.country customer.country
        |> Form.set fields.currency (Just customer.currency)
        |> Form.set fields.vatNo customer.vatNo
        |> Form.set fields.paymentDays (Just (toFloat customer.paymentDays))
        |> Form.set fields.active customer.active
        |> Form.set fields.orgNo customer.orgNo
        |> Form.set fields.address customer.address
        |> Form.set fields.postalCode customer.postalCode
        |> Form.set fields.city customer.city
        |> Form.set fields.contactName customer.contactName
        |> Form.set fields.phone customer.phone
        |> Form.set fields.language (Just customer.language)
        |> Form.set fields.creditLimit
            (if customer.creditLimit == 0 then
                Nothing

             else
                Just (toFloat customer.creditLimit / 100)
            )
        |> Form.markClean


encode : Int -> Values -> Encode.Value
encode revision values =
    Encode.object
        [ ( "name", Encode.string values.name )
        , ( "email", Encode.string (Maybe.withDefault "" values.email) )
        , ( "country", Encode.string values.country )
        , ( "currency", Encode.string values.currency )
        , ( "vatNo", Encode.string (Maybe.withDefault "" values.vatNo) )
        , ( "paymentDays", Encode.int (round values.paymentDays) )
        , ( "active", Encode.bool values.active )
        , ( "orgNo", Encode.string (Maybe.withDefault "" values.orgNo) )
        , ( "address", Encode.string (Maybe.withDefault "" values.address) )
        , ( "postalCode", Encode.string (Maybe.withDefault "" values.postalCode) )
        , ( "city", Encode.string (Maybe.withDefault "" values.city) )
        , ( "contactName", Encode.string (Maybe.withDefault "" values.contactName) )
        , ( "phone", Encode.string (Maybe.withDefault "" values.phone) )
        , ( "language", Encode.string values.language )
        , ( "creditLimit", Encode.int (round (Maybe.withDefault 0 values.creditLimit * 100)) )
        , ( "version", Encode.int revision )
        ]


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        GotCustomer result ->
            let
                ( customer, effect ) =
                    Ui.settle model.customer result
            in
            ( case result of
                Ok loaded ->
                    { model
                        | customer = customer
                        , base = Just loaded
                        , form =
                            if model.mode == Edit then
                                toForm loaded

                            else
                                model.form
                    }

                Err _ ->
                    { model | customer = customer }
            , Cmd.none
            , effect
            )

        GotInvoices result ->
            let
                ( invoices, effect ) =
                    Ui.settle model.invoices result
            in
            ( { model | invoices = invoices }, Cmd.none, effect )

        Reload ->
            case model.id of
                Just id ->
                    ( { model | customer = Remote.refresh model.customer }
                    , Cmd.batch [ loadCustomer id, Klar.focus "customer-body" NoOp ]
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        ReloadInvoices ->
            case model.id of
                Just id ->
                    ( { model | invoices = Remote.refresh model.invoices }
                    , Cmd.batch [ loadInvoices id, Klar.focus "customer-invoices" NoOp ]
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale settings) form model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                revision =
                    model.base |> Maybe.map .revision |> Maybe.withDefault 0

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
                        , body = Just (encode revision r.values)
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
                        (result |> Result.map (\_ -> t settings TextSaved) |> Result.mapError Api.submissionError)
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
                        ( model, Cmd.none, Unauthorized )

                    else if failure.status == 409 then
                        ( { model | form = state, keys = keys, latest = Remote.refresh model.latest }
                        , Cmd.batch
                            [ Cmd.map FormMsg cmd
                            , case model.id of
                                Just id ->
                                    Ui.get ("/api/customers/" ++ String.fromInt id) Api.Customers.customerDecoder GotLatest

                                Nothing ->
                                    Cmd.none
                            ]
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
            case model.id of
                Just id ->
                    ( { model | latest = Remote.refresh model.latest }
                    , Ui.get ("/api/customers/" ++ String.fromInt id) Api.Customers.customerDecoder GotLatest
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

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
        one id label mine base their =
            ConflictResolver.field id label { base = Maybe.map base model.base, yours = mine, theirs = Just (their theirs) }
    in
    [ one CName (t settings ColName) (Just (Form.get fields.name model.form)) .name .name
    , one CEmail (t settings Email) (Just (Form.get fields.email model.form)) .email .email
    , one CCountry (t settings ColCountry) (Just (Form.get fields.country model.form)) .country .country
    , one CCurrency (t settings ColCurrency) (Form.get fields.currency model.form) .currency .currency
    ]



-- VIEW


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    case model.mode of
        Detail ->
            viewDetail settings permissions model

        _ ->
            viewForm settings model


viewDetail : Settings -> List String -> Model -> Html Msg
viewDetail settings permissions model =
    let
        title =
            Remote.toMaybe model.customer
                |> Maybe.map (\c -> c.number ++ " " ++ c.name)
                |> Maybe.withDefault (t settings PageCustomer)
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = title
            , subtitle = ""
            , back = Just ( Route.href Route.Customers, t settings PageCustomers )
            , actions =
                case ( model.id, Ui.roleOf permissions "customer.manage" ) of
                    ( Just id, True ) ->
                        [ Button.view
                            [ Button.secondary
                            , Button.icon Icon.edit
                            , Button.href (Link.internal (Route.href (Route.CustomerEdit id)))
                            , Button.settings settings
                            ]
                            (t settings ActionEdit)
                        ]

                    _ ->
                        []
            , badges = []
            }
        , Card.view [ Card.title (t settings Details), Card.headingLevel 2, Card.id "customer-body" ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (t settings TextLoading), RemoteView.settings settings ]
                model.customer
                (\c -> [ customerList settings c ])
            )
        , Card.view [ Card.title (t settings PageInvoices), Card.headingLevel 2, Card.id "customer-invoices" ]
            (RemoteView.view
                [ RemoteView.onRetry ReloadInvoices
                , RemoteView.loadingLabel (t settings TextLoading)
                , RemoteView.emptyState [ EmptyState.title (t settings NoInvoices) ]
                , RemoteView.settings settings
                ]
                model.invoices
                (\( rows, total ) ->
                    if List.isEmpty rows then
                        []

                    else
                        [ ListItem.list [ ListItem.ariaLabel (t settings PageInvoices) ]
                            (List.map (invoiceItem settings) rows)
                        , if total > List.length rows then
                            Html.text (String.fromInt (List.length rows) ++ " / " ++ String.fromInt total)

                          else
                            Html.text ""
                        ]
                )
            )
        ]


invoiceItem : Settings -> Api.Invoices.InvoiceRow -> Html Msg
invoiceItem settings row =
    ListItem.view
        [ ListItem.href (Route.href (Route.InvoiceDetail row.id))
        , ListItem.secondary (t settings ColDue ++ " " ++ Ui.date settings row.dueDate)
        , ListItem.meta (Ui.money settings row.gross)
        , ListItem.trailing [ statusBadge settings row.status ]
        ]
        (if String.isEmpty row.number then
            t settings StatusDraft

         else
            row.number
        )


customerList : Settings -> Api.Customers.Customer -> Html Msg
customerList settings c =
    let
        locale =
            Settings.locale settings

        nonEmpty text =
            if String.isEmpty text then
                Nothing

            else
                Just text
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
        [ DescriptionList.text (t settings ColNumber) c.number
        , DescriptionList.text (t settings ColName) c.name
        , DescriptionList.maybe (t settings Email)
            (if String.isEmpty c.email then
                Nothing

             else
                Just c.email
            )
        , DescriptionList.text (t settings ColCountry) c.country
        , DescriptionList.text (t settings ColCurrency) c.currency
        , DescriptionList.maybe (t settings ColVatNo)
            (if String.isEmpty c.vatNo then
                Nothing

             else
                Just c.vatNo
            )
        , DescriptionList.text (t settings ColPaymentDays) (String.fromInt c.paymentDays)
        , DescriptionList.text (t settings ColActive)
            (if c.active then
                t settings Yes

             else
                t settings No
            )
        , DescriptionList.maybe (Words.orgNo locale) (nonEmpty c.orgNo)
        , DescriptionList.maybe (Words.contactName locale) (nonEmpty c.contactName)
        , DescriptionList.maybe (Words.phone locale) (nonEmpty c.phone)
        , DescriptionList.maybe (Words.address locale) (nonEmpty (String.join ", " (List.filter (not << String.isEmpty) [ c.address, c.postalCode ++ " " ++ c.city |> String.trim ])))
        , DescriptionList.text (Words.language locale)
            (if c.language == "nb" then
                Words.languageNb locale

             else
                Words.languageEn locale
            )
        , DescriptionList.text (t settings ColOutstanding) (Ui.money settings c.outstanding)
        , DescriptionList.text (Words.overdueAmount locale) (Ui.money settings c.overdue)
        , DescriptionList.maybe (Words.lastInvoice locale) (nonEmpty c.lastInvoice |> Maybe.map (Ui.date settings))
        , DescriptionList.text (t settings PageInvoices) (String.fromInt c.invoices)
        ]


viewForm : Settings -> Model -> Html Msg
viewForm settings model =
    let
        locale =
            Settings.locale settings

        title =
            if model.mode == New then
                t settings NewCustomer

            else
                t settings EditCustomer

        cancel =
            case model.id of
                Just id ->
                    Route.href (Route.CustomerDetail id)

                Nothing ->
                    Route.href Route.Customers

        body =
            [ Ui.formFrame settings
                { id = "customer-form"
                , form = form
                , state = model.form
                , toMsg = FormMsg
                , onSave = Save
                , saveLabel = t settings ActionSave
                , cancel = Just cancel
                , labels =
                    [ ( Form.domId fields.name, t settings ColName )
                    , ( Form.domId fields.email, t settings Email )
                    , ( Form.domId fields.country, t settings ColCountry )
                    , ( Form.domId fields.currency, t settings ColCurrency )
                    , ( Form.domId fields.vatNo, t settings ColVatNo )
                    , ( Form.domId fields.paymentDays, t settings ColPaymentDays )
                    , ( Form.domId fields.orgNo, Words.orgNo locale )
                    , ( Form.domId fields.address, Words.address locale )
                    , ( Form.domId fields.postalCode, Words.postalCode locale )
                    , ( Form.domId fields.city, Words.city locale )
                    , ( Form.domId fields.contactName, Words.contactName locale )
                    , ( Form.domId fields.phone, Words.phone locale )
                    , ( Form.domId fields.language, Words.language locale )
                    , ( Form.domId fields.creditLimit, Words.creditLimit locale )
                    ]
                , body =
                    \bound f ->
                        [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                            [ Form.textInput bound f.name [ TextInput.label (t settings ColName), TextInput.autofocus, TextInput.settings settings ]
                            , Form.textInput bound f.email [ TextInput.label (t settings Email), TextInput.email, TextInput.settings settings ]
                            , Form.textInput bound f.country [ TextInput.label (t settings ColCountry), TextInput.hint (t settings CountryHint), TextInput.maxLength 2, TextInput.settings settings ]
                            , Form.select bound
                                f.currency
                                (Remote.Loaded (List.map (\c -> Select.option c c) Api.currencies))
                                [ Select.label (t settings ColCurrency), Select.settings settings ]
                            , Form.textInput bound f.vatNo [ TextInput.label (t settings ColVatNo), TextInput.settings settings ]
                            , Form.numberInput bound f.paymentDays [ NumberInput.label (t settings ColPaymentDays), NumberInput.decimals 0, NumberInput.settings settings ]
                            , Form.switch bound f.active [ Switch.label (t settings ColActive), Switch.settings settings ]
                            , Form.textInput bound f.orgNo [ TextInput.label (Words.orgNo locale), TextInput.settings settings ]
                            , Form.select bound
                                f.language
                                (Remote.Loaded [ Select.option "nb" (Words.languageNb locale), Select.option "en" (Words.languageEn locale) ])
                                [ Select.label (Words.language locale), Select.settings settings ]
                            , Form.textInput bound f.contactName [ TextInput.label (Words.contactName locale), TextInput.settings settings ]
                            , Form.textInput bound f.phone [ TextInput.label (Words.phone locale), TextInput.settings settings ]
                            , Form.textInput bound f.address [ TextInput.label (Words.address locale), TextInput.settings settings ]
                            , Form.textInput bound f.postalCode [ TextInput.label (Words.postalCode locale), TextInput.settings settings ]
                            , Form.textInput bound f.city [ TextInput.label (Words.city locale), TextInput.settings settings ]
                            , Form.numberInput bound f.creditLimit [ NumberInput.label (Words.creditLimit locale), NumberInput.decimals 2, NumberInput.settings settings ]
                            ]
                        ]
                }
            , viewConflict settings model
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = title, subtitle = "", back = Just ( cancel, t settings Back ), actions = [], badges = [] }
        , Card.view [ Card.title title, Card.headingLevel 2, Card.id "customer-body" ]
            (if model.mode == New then
                body

             else
                RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (t settings TextLoading), RemoteView.settings settings ]
                    model.customer
                    (\_ -> body)
            )
        ]


viewConflict : Settings -> Model -> Html Msg
viewConflict settings model =
    case model.latest of
        Remote.NotAsked ->
            Html.text ""

        _ ->
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.title (t settings ConflictTitle), Alert.settings settings ] (t settings ConflictText)
                , ConflictResolver.view ConflictMsg
                    [ ConflictResolver.onApply Merged, ConflictResolver.onRetry ReloadLatest, ConflictResolver.settings settings ]
                    { label = t settings ConflictTitle
                    , ids = conflictIds
                    , fields = Remote.map (conflictFields settings model) model.latest
                    }
                    model.conflict
                ]
