module Page.InvoiceEditor exposing
    ( Mode(..)
    , Model
    , Msg
    , init
    , isDirty
    , overlays
    , update
    , view
    )

{-| The invoice editor (screen 14): customer, dates, currency and rate, and the lines as
`Spec.rows`. A line may name a product (`Select.serverSearch`, recipe 13), which fills description,
unit, price and, with `ledger.read`, the account and VAT code (those columns exist only then).
A side card totals the invoice per VAT rate. A draft is saved with POST or PUT; the server's
`warnings` are shown as an Alert.
-}

import Api
import Api.Customers
import Api.Invoices
import Api.Products
import Copy
import Copy.InvoiceEditor as W
import Copy.Lists as Lists
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as Decode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ledger.InvoiceTotals as InvoiceTotals
import Page.InvoiceCustomer as InvoiceCustomer
import Page.InvoiceForm as F exposing (Fields, LineFields, fields, form, formIn)
import Page.InvoiceLines as InvoiceLines
import Page.InvoiceSide as InvoiceSide
import Route
import Ui exposing (Effect(..))
import Url


type Mode
    = New
    | Edit



-- MODEL


type alias Model =
    { mode : Mode
    , id : Maybe Int
    , form : Form.State ()
    , base : Maybe Api.Invoices.Invoice
    , loaded : Remote Api.Invoices.Invoice
    , customers : Dict String (Remote (List Api.Customers.Customer))
    , products : Dict String (Remote (List Api.Products.Product))
    , customer : Maybe Api.Customers.Customer
    , editor : Remote Api.Products.Editor
    , dueEdited : Bool
    , warnings : List String
    , conflict : Bool
    , current : Maybe Api.Invoices.Invoice
    , newCustomer : InvoiceCustomer.Model
    , typed : String
    , keys : Api.Keys
    }


type Msg
    = GotInvoice (Result Api.Failure Api.Invoices.Invoice)
    | GotCustomer (Result Api.Failure Api.Customers.Detail)
    | GotEditor (Result Api.Failure Api.Products.Editor)
    | FormMsg Form.Msg
    | FoundCustomers String (Result Api.Failure (List Api.Customers.Customer))
    | FoundProducts String (Result Api.Failure (List Api.Products.Product))
    | RetryCustomers String
    | RetryProducts String
    | GotRate String String (Result Api.Failure Int)
    | Save
    | Saved Submission.Ticket (Result Api.Failure Api.Invoices.Invoice)
    | Reload
    | NewCustomerMsg InvoiceCustomer.Msg


{-| `id` is the draft being edited. `query` is the address's query: `customer=<id>` starts a new
invoice for that customer and `copy=<id>` starts one from another invoice.
-}
init : String -> Settings -> Mode -> Maybe Int -> String -> ( Model, Cmd Msg )
init seed settings mode id query =
    let
        param name =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" (String.replace "?" "" part) of
                            [ key, value ] ->
                                if key == name then
                                    String.toInt value

                                else
                                    Nothing

                            _ ->
                                Nothing
                    )
                |> List.head

        today =
            Settings.today settings

        start =
            Form.init form
                |> (case today of
                        Just d ->
                            Form.set fields.issueDate (Just d) >> Form.set fields.dueDate (Just (Date.addDays 30 d))

                        Nothing ->
                            identity
                   )
                |> Form.markClean

        loadInvoice invoiceId =
            Ui.get ("/api/invoices/" ++ String.fromInt invoiceId) Api.Invoices.invoiceDecoder GotInvoice
    in
    ( { mode = mode
      , id = id
      , form = start
      , base = Nothing
      , loaded = Remote.NotAsked
      , customers = Dict.singleton "" Remote.Loading
      , products = Dict.singleton "" Remote.Loading
      , customer = Nothing
      , editor = Remote.Loading
      , dueEdited = mode == Edit
      , warnings = []
      , conflict = False
      , current = Nothing
      , newCustomer = InvoiceCustomer.init seed
      , typed = ""
      , keys = Api.initKeys seed
      }
    , Cmd.batch
        [ searchCustomers ""
        , searchProducts ""
        , Ui.get "/api/meta" Api.Products.editorDecoder GotEditor
        , case ( id, param "copy" ) of
            ( Just invoiceId, _ ) ->
                loadInvoice invoiceId

            ( Nothing, Just invoiceId ) ->
                loadInvoice invoiceId

            _ ->
                case param "customer" of
                    Just customerId ->
                        loadCustomer customerId

                    Nothing ->
                        Cmd.none
        ]
    )
        |> (\( model, cmd ) ->
                -- an edit or a copy waits for its invoice before it can be drawn
                if id /= Nothing || param "copy" /= Nothing then
                    ( { model | loaded = Remote.Loading }, cmd )

                else
                    ( model, cmd )
           )


loadCustomer : Int -> Cmd Msg
loadCustomer id =
    Ui.get ("/api/customers/" ++ String.fromInt id) Api.Customers.detailDecoder GotCustomer


searchCustomers : String -> Cmd Msg
searchCustomers text =
    Ui.get ("/api/customers?pageSize=25&q=" ++ Url.percentEncode text) (Decode.field "items" (Decode.list Api.Customers.customerDecoder)) (FoundCustomers text)


searchProducts : String -> Cmd Msg
searchProducts text =
    Ui.get ("/api/products?pageSize=25&active=true&q=" ++ Url.percentEncode text) Api.Products.productsDecoder (FoundProducts text)


{-| Unsaved typing, for the application's `LeaveGuard`.
-}
isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


customerLabel : Api.Customers.Customer -> String
customerLabel c =
    c.number ++ " " ++ c.name



-- UPDATE


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        GotInvoice result ->
            let
                ( loaded, effect ) =
                    Ui.settle model.loaded result
            in
            case result of
                Ok i ->
                    ( adopt settings i { model | loaded = loaded }
                    , loadCustomer i.row.customerId
                    , effect
                    )

                Err _ ->
                    ( { model | loaded = loaded }, Cmd.none, effect )

        GotCustomer result ->
            case result of
                Ok detail ->
                    ( chooseCustomer settings False detail.customer model, Cmd.none, NoEffect )

                Err failure ->
                    ( model, Cmd.none, Ui.unauthorized failure )

        GotEditor result ->
            let
                ( editor, effect ) =
                    Ui.settle model.editor result
            in
            ( { model | editor = editor }, Cmd.none, effect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update (formIn locale) inner model.form
            in
            afterForm settings state (Cmd.map FormMsg cmd) model

        FoundCustomers text result ->
            ( { model | customers = Dict.insert text (Remote.fromResult (Result.mapError Api.toProblem result)) model.customers }, Cmd.none, NoEffect )

        FoundProducts text result ->
            ( { model | products = Dict.insert text (Remote.fromResult (Result.mapError Api.toProblem result)) model.products }, Cmd.none, NoEffect )

        RetryCustomers text ->
            ( { model | customers = Dict.insert text Remote.Loading model.customers }, searchCustomers text, NoEffect )

        RetryProducts text ->
            ( { model | products = Dict.insert text Remote.Loading model.products }, searchProducts text, NoEffect )

        GotRate currency date result ->
            case result of
                Ok ppm ->
                    if Form.get fields.currency model.form == Just currency && Maybe.map Date.toIso (Form.get fields.issueDate model.form) == Just date then
                        ( { model | form = Form.set fields.rate (Just (toFloat ppm / 1000000)) model.form }, Cmd.none, NoEffect )

                    else
                        ( model, Cmd.none, NoEffect )

                Err failure ->
                    ( model, Cmd.none, Ui.unauthorized failure )

        NewCustomerMsg inner ->
            let
                ( dialog, cmd, outcome ) =
                    InvoiceCustomer.update settings inner model.newCustomer

                withDialog =
                    { model | newCustomer = dialog }
            in
            ( case outcome of
                InvoiceCustomer.Created c ->
                    { withDialog | customers = Dict.map (\_ hits -> Remote.map (\cs -> c :: cs) hits) withDialog.customers }
                        |> chooseCustomer settings (model.mode == New) c

                _ ->
                    withDialog
            , Cmd.map NewCustomerMsg cmd
            , if outcome == InvoiceCustomer.SignedOut then
                Unauthorized

              else
                NoEffect
            )

        Reload ->
            case ( model.current, model.id ) of
                ( Just i, _ ) ->
                    -- the 409 carried the draft as it is now: no second request
                    ( adopt settings i model, Cmd.none, NoEffect )

                ( Nothing, Just id ) ->
                    ( { model | loaded = Remote.refresh model.loaded, conflict = False }
                    , Ui.get ("/api/invoices/" ++ String.fromInt id) Api.Invoices.invoiceDecoder GotInvoice
                    , NoEffect
                    )

                _ ->
                    ( model, Cmd.none, NoEffect )

        Save ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, NoEffect )

            else
                let
                    attempt =
                        Form.submit locale (formIn locale) model.form

                    ( key, keys ) =
                        Api.takeKey model.keys

                    revision =
                        if model.mode == Edit then
                            model.base |> Maybe.map .revision |> Maybe.withDefault 0

                        else
                            0

                    send r =
                        Api.requestIn locale
                            { method =
                                if model.mode == New then
                                    "POST"

                                else
                                    "PUT"
                            , path =
                                case model.id of
                                    Just id ->
                                        "/api/invoices/" ++ String.fromInt id

                                    Nothing ->
                                        "/api/invoices"
                            , key = key
                            , body = Just (F.body revision r.values)
                            , decoder = Api.Invoices.invoiceDecoder
                            , toMsg = Saved r.ticket
                            }
                in
                ( { model | form = attempt.state, keys = keys, warnings = [] }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> W.savedDraft locale) |> Result.mapError Api.submissionError)
                        (formIn locale)
                        model.form

                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok saved ->
                    if List.isEmpty saved.warnings then
                        ( { model | form = Form.markClean state, keys = keys }
                        , Cmd.map FormMsg cmd
                        , GoTo (Route.href (Route.InvoiceDetail saved.row.id))
                        )

                    else
                        -- stay: the user reads the warnings, then opens the draft or corrects it
                        ( { model
                            | form = Form.markClean state
                            , keys = keys
                            , warnings = saved.warnings
                            , base = Just saved
                            , mode = Edit
                            , id = Just saved.row.id
                          }
                        , Cmd.map FormMsg cmd
                        , NoEffect
                        )

                Err failure ->
                    ( { model
                        | form = state
                        , keys = keys
                        , conflict = failure.status == 409
                        , current = Api.current Api.Invoices.invoiceDecoder failure
                      }
                    , Cmd.map FormMsg cmd
                    , Ui.unauthorized failure
                    )


{-| The draft as the server has it becomes the form's base and fills the form; the conflict is over.
-}
adopt : Settings -> Api.Invoices.Invoice -> Model -> Model
adopt settings i model =
    { model
        | base = Just i
        , conflict = False
        , current = Nothing
        , form = F.fillInvoice (model.mode == Edit) settings i model.form |> Form.markClean
    }


{-| What follows every step of the form: a product picked in a row fills the row, a customer
picked sets currency and due date, a new currency or date asks for the rate, and every search
text a field asks for and has no hits yet is searched.
-}
afterForm : Settings -> Form.State () -> Cmd Msg -> Model -> ( Model, Cmd Msg, Effect )
afterForm settings state formCmd model =
    let
        old =
            model.form

        locale =
            Settings.locale settings

        rows =
            Form.rowFields fields.lines state

        customerNow =
            Form.get fields.customer state

        customerChanged =
            customerNow /= Form.get fields.customer old && not creating

        issueChanged =
            Form.get fields.issueDate state /= Form.get fields.issueDate old

        dueChanged =
            Form.get fields.dueDate state /= Form.get fields.dueDate old

        currencyChanged =
            Form.get fields.currency state /= Form.get fields.currency old

        rate =
            F.currentRate state

        picked =
            rows
                |> List.filter (\r -> Form.get r.product state /= Form.get r.product old)

        fillPicked r st =
            case Form.get r.product st |> Maybe.andThen (findProduct model) of
                Just p ->
                    st
                        |> Form.set r.description (Locale.pick locale { nb = p.nameNb, en = p.name })
                        |> Form.set r.unit p.unit
                        |> Form.set r.unitPrice (Just (toFloat p.unitPrice / 100 / rate))
                        |> Form.set r.vatCode (Just (F.codeFor (isForeign model) p.vatCode))
                        |> Form.set r.account (Just p.accountId)

                Nothing ->
                    st

        afterProducts =
            List.foldl fillPicked state picked

        -- the Create row of the customer select: its value is -1; the dialog makes the customer
        creating =
            Form.get fields.customer state == Just -1

        -- KLAR GAP: the Create row gives the form only the value, and Form.query follows the box after a
        -- 300 ms pause and is empty once the row is chosen: the last text it held is the name
        typedName =
            case String.trim (Form.query fields.customer state) of
                "" ->
                    model.typed

                text ->
                    text

        ( opened, openCmd ) =
            if creating then
                InvoiceCustomer.open (Form.domId fields.customer) typedName model.newCustomer

            else
                ( model.newCustomer, Cmd.none )

        withCustomer =
            { model
                | newCustomer = opened
                , typed = typedName
                , form =
                    if creating then
                        Form.set fields.customer (Form.get fields.customer old) afterProducts

                    else
                        afterProducts
                , dueEdited = model.dueEdited || (dueChanged && not customerChanged && not issueChanged)
            }

        chosen =
            customerNow
                |> Maybe.andThen (\id -> findCustomer model id)

        stepped =
            case ( customerChanged, chosen ) of
                ( True, Just c ) ->
                    chooseCustomer settings (model.mode == New) c withCustomer
                        |> (\m -> { m | form = F.retag (\id -> findProduct m id |> Maybe.map .vatCode) c rows m.form })

                _ ->
                    if issueChanged && not withCustomer.dueEdited then
                        { withCustomer | form = F.setDue withCustomer.customer withCustomer.form }

                    else
                        withCustomer

        customerQuery =
            Form.query fields.customer state

        wantedCustomers =
            if Dict.member customerQuery stepped.customers then
                []

            else
                [ customerQuery ]

        wantedProducts =
            rows
                |> List.map (\r -> Form.query r.product state)
                |> List.filter (\text -> not (Dict.member text stepped.products))
                |> F.unique

        rateCmd =
            if currencyChanged || issueChanged || (customerChanged && chosen /= Nothing) then
                fetchRate stepped.form

            else
                Cmd.none
    in
    ( { stepped
        | customers = List.foldl (\t -> Dict.insert t Remote.Loading) stepped.customers wantedCustomers
        , products = List.foldl (\t -> Dict.insert t Remote.Loading) stepped.products wantedProducts
      }
    , Cmd.batch
        [ formCmd
        , Cmd.map NewCustomerMsg openCmd
        , Cmd.batch (List.map searchCustomers wantedCustomers)
        , Cmd.batch (List.map searchProducts wantedProducts)
        , rateCmd
        ]
    , NoEffect
    )


fetchRate : Form.State () -> Cmd Msg
fetchRate state =
    case ( Form.get fields.currency state, Form.get fields.issueDate state ) of
        ( Just currency, Just date ) ->
            if currency == "NOK" then
                Cmd.none

            else
                Ui.get ("/api/rates/on?currency=" ++ currency ++ "&date=" ++ Date.toIso date)
                    (Decode.field "ratePpm" Decode.int)
                    (GotRate currency (Date.toIso date))

        _ ->
            Cmd.none


findProduct : Model -> Int -> Maybe Api.Products.Product
findProduct model id =
    Dict.values model.products
        |> List.filterMap Remote.toMaybe
        |> List.concat
        |> List.filter (\p -> p.id == id)
        |> List.head


findCustomer : Model -> Int -> Maybe Api.Customers.Customer
findCustomer model id =
    Dict.values model.customers
        |> List.filterMap Remote.toMaybe
        |> List.concat
        |> List.filter (\c -> c.id == id)
        |> List.head


{-| A customer is chosen: keep it for the VAT default and the totals, take its currency on a
new invoice, and move the due date to its terms until the user has typed one.
-}
chooseCustomer : Settings -> Bool -> Api.Customers.Customer -> Model -> Model
chooseCustomer _ takeCurrency c model =
    let
        withCurrency state =
            if takeCurrency && Form.get fields.currency state /= Just c.currency then
                Form.set fields.currency (Just c.currency) state

            else
                state

        withCustomer =
            Form.setOption fields.customer (Select.option c.id (customerLabel c)) model.form
                |> withCurrency
    in
    { model
        | customer = Just c
        , form =
            if model.dueEdited then
                withCustomer

            else
                F.setDue (Just c) withCustomer
    }



-- VIEW


isForeign : Model -> Bool
isForeign model =
    model.customer |> Maybe.map (\c -> c.country /= "NO" && c.country /= "") |> Maybe.withDefault False


view : Settings -> List String -> Model -> Html Msg
view settings allowed model =
    let
        locale =
            Settings.locale settings

        title =
            if model.mode == New then
                Copy.newInvoice locale

            else
                Copy.editInvoice locale

        cancel =
            case model.id of
                Just id ->
                    Route.href (Route.InvoiceDetail id)

                Nothing ->
                    Route.href Route.Invoices

        mayCode =
            List.member "ledger.read" allowed

        frame _ =
            [ Ui.formFrame settings
                { id = "invoice-form"
                , form = formIn locale
                , state = model.form
                , toMsg = FormMsg
                , onSave = Save
                , saveLabel = W.saveDraft locale
                , cancel = Just cancel
                , labels =
                    [ ( Form.domId fields.customer, W.customer locale )
                    , ( Form.domId fields.issueDate, W.issueDate locale )
                    , ( Form.domId fields.dueDate, W.dueDate locale )
                    , ( Form.domId fields.currency, Lists.currency locale )
                    , ( Form.domId fields.rate, W.rate locale )
                    , ( Form.domId fields.note, W.note locale )
                    ]
                , body = sections settings mayCode (List.member "customer.manage" allowed) model
                }
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = title, subtitle = "", back = Just ( cancel, Copy.invoices locale ), actions = [], badges = [] }
        , InvoiceSide.warnings settings model.id model.warnings
        , InvoiceSide.conflict settings Reload model.conflict
        , Layout.grid [ Layout.columns 4, Layout.minColumn 300, Layout.gap 4 ]
            [ Layout.stack [ Layout.columnSpan 3 ]
                [ Card.view [ Card.title title, Card.headingLevel 2, Card.id "invoice-editor-body" ]
                    (if model.loaded == Remote.NotAsked then
                        frame ()

                     else
                        RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                            model.loaded
                            frame
                    )
                ]
            , InvoiceSide.view settings (Form.get fields.currency model.form |> Maybe.withDefault "NOK") (F.currentRate model.form) (InvoiceTotals.totals (InvoiceSide.totalLines { mayCode = mayCode, foreign = isForeign model, vatCodes = Remote.toMaybe model.editor |> Maybe.map .vatCodes |> Maybe.withDefault [], productBp = \id -> findProduct model id |> Maybe.map .vatBp } (Form.rowFields fields.lines model.form) model.form))
            ]
        ]


sections : Settings -> Bool -> Bool -> Model -> Form.View Msg -> Fields -> List (Html Msg)
sections settings mayCode mayCreate model bound f =
    let
        locale =
            Settings.locale settings

        customerText =
            Form.query f.customer model.form

        customerHits =
            Dict.get customerText model.customers |> Maybe.withDefault Remote.Loading

        currencyOptions =
            Remote.Loaded (List.map (\c -> Select.option c c) Api.currencies)

        foreign =
            isForeign model

        rows =
            Form.rowFields f.lines model.form
    in
    [ FormLayout.section (W.customer locale)
        ""
        [ FormLayout.grid 2
            [ Form.select bound
                f.customer
                (Remote.map (List.map (\c -> Select.option c.id (customerLabel c))) customerHits)
                ([ Select.serverSearch
                 , Select.onRetry (RetryCustomers customerText)
                 , Select.label (W.customer locale)
                 , Select.searchPlaceholder (W.customerSearch locale)
                 , Select.settings settings
                 ]
                    ++ (if mayCreate then
                            [ Select.creatable (\_ -> "-1") ]

                        else
                            []
                       )
                )
            , Form.select bound f.currency currencyOptions [ Select.label (Lists.currency locale), Select.settings settings ]
            , Form.datePicker bound f.issueDate [ DatePicker.label (W.issueDate locale), DatePicker.settings settings ]
            , Form.datePicker bound f.dueDate [ DatePicker.label (W.dueDate locale), DatePicker.settings settings ]
            , Form.numberInput bound
                f.rate
                [ NumberInput.label (W.rate locale)
                , NumberInput.hint (W.rateHint locale (Form.get f.currency model.form |> Maybe.withDefault "NOK"))
                , NumberInput.decimals 6
                , NumberInput.min 0
                , NumberInput.settings settings
                ]
            , Form.textInput bound f.note [ TextInput.label (W.note locale), TextInput.settings settings ]
            ]
        ]
    , FormLayout.section (W.lines locale)
        (if foreign then
            W.exportHint locale

         else
            ""
        )
        (List.indexedMap (viewLine settings mayCode model bound f) rows
            ++ [ Form.addRow bound f.lines [ Button.secondary ] (W.addLine locale) ]
        )
    ]


viewLine : Settings -> Bool -> Model -> Form.View Msg -> Fields -> Int -> LineFields -> Html Msg
viewLine settings mayCode model bound f index r =
    let
        text =
            Form.query r.product model.form
    in
    InvoiceLines.view settings
        mayCode
        { text = text
        , hits = Dict.get text model.products |> Maybe.withDefault Remote.Loading
        , editor = Remote.toMaybe model.editor
        , retry = RetryProducts text
        }
        bound
        f
        index
        r


{-| The new-customer dialog.
-}
overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    [ Overlay.map NewCustomerMsg (InvoiceCustomer.overlay settings model.newCustomer) ]
