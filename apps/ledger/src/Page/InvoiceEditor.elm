module Page.InvoiceEditor exposing
    ( Mode(..)
    , Model
    , Msg
    , init
    , isDirty
    , update
    , view
    )

{-| The invoice editor (screen 14): customer, dates, currency and rate, and the lines as
`Spec.rows`. A line may name a product (`Select.serverSearch`, hits kept by search text, recipe 13),
which fills description, unit, price and, for a user who may read the ledger, the account and
VAT code. The account and VAT columns exist only with `ledger.read`. A side card totals the
invoice per VAT rate with the VAT code of every line. A draft is saved with POST or PUT; the
server answers `warnings` (a code with a rate for a customer outside Norway), shown as an Alert.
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
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Page.InvoiceForm as F exposing (Fields, LineFields, fields, form)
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



-- LOADING AN INVOICE INTO THE FORM


customerLabel : Api.Customers.Customer -> String
customerLabel c =
    c.number ++ " " ++ c.name


productLabel : Locale.Locale -> Api.Products.Product -> String
productLabel locale p =
    p.sku ++ " " ++ Locale.pick locale { nb = p.nameNb, en = p.name }


fillInvoice : Bool -> Settings -> Api.Invoices.Invoice -> Form.State () -> Form.State ()
fillInvoice keepDates settings i state =
    let
        today =
            Settings.today settings

        issue =
            if keepDates then
                Date.fromIso i.row.issueDate

            else
                today

        due =
            if keepDates then
                Date.fromIso i.row.dueDate

            else
                today |> Maybe.map (Date.addDays 30)

        fillLine l row =
            Form.set row.description l.description
                >> Form.set row.quantity (Just (toFloat l.quantity))
                >> Form.set row.unit l.unit
                >> Form.set row.unitPrice (Just (toFloat (Money.toMinor l.unitPrice) / 100))
                >> Form.set row.discount (Just (toFloat l.discountBp / 100))
                >> Form.set row.vatCode (Just l.vatCode)
                >> Form.set row.account l.accountId
                >> Form.set row.product l.productId
    in
    state
        |> Form.setOption fields.customer (Select.option i.row.customerId i.row.customerName)
        |> Form.set fields.issueDate issue
        |> Form.set fields.dueDate due
        |> Form.set fields.currency (Just i.row.currency)
        |> Form.set fields.rate
            (if i.row.currency == "NOK" then
                Nothing

             else
                Just (toFloat i.ratePpm / 1000000)
            )
        |> Form.set fields.note i.note
        |> Form.fillRows fields.lines fillLine i.lines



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
                    ( { model
                        | loaded = loaded
                        , base = Just i
                        , conflict = False
                        , form = fillInvoice (model.mode == Edit) settings i model.form |> Form.markClean
                      }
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
                    ( model, Cmd.none, unauthorized failure )

        GotEditor result ->
            let
                ( editor, effect ) =
                    Ui.settle model.editor result
            in
            ( { model | editor = editor }, Cmd.none, effect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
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
                    ( model, Cmd.none, unauthorized failure )

        Reload ->
            case ( model.id, model.base ) of
                ( Just id, _ ) ->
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
                        Form.submit locale form model.form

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
                        form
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
                    ( { model | form = state, keys = keys, conflict = failure.status == 409 }
                    , Cmd.map FormMsg cmd
                    , unauthorized failure
                    )


unauthorized : Api.Failure -> Effect
unauthorized failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect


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
            customerNow /= Form.get fields.customer old

        issueChanged =
            Form.get fields.issueDate state /= Form.get fields.issueDate old

        dueChanged =
            Form.get fields.dueDate state /= Form.get fields.dueDate old

        currencyChanged =
            Form.get fields.currency state /= Form.get fields.currency old

        rate =
            currentRate state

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
                        |> Form.set r.vatCode (Just p.vatCode)
                        |> Form.set r.account (Just p.accountId)

                Nothing ->
                    st

        afterProducts =
            List.foldl fillPicked state picked

        withCustomer =
            { model | form = afterProducts, dueEdited = model.dueEdited || (dueChanged && not customerChanged && not issueChanged) }

        chosen =
            customerNow
                |> Maybe.andThen (\id -> findCustomer model id)

        stepped =
            case ( customerChanged, chosen ) of
                ( True, Just c ) ->
                    chooseCustomer settings (model.mode == New) c withCustomer

                _ ->
                    if issueChanged && not withCustomer.dueEdited then
                        { withCustomer | form = setDue withCustomer.customer withCustomer.form }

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
                |> unique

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
        , Cmd.batch (List.map searchCustomers wantedCustomers)
        , Cmd.batch (List.map searchProducts wantedProducts)
        , rateCmd
        ]
    , NoEffect
    )


unique : List String -> List String
unique items =
    List.foldr
        (\x acc ->
            if List.member x acc then
                acc

            else
                x :: acc
        )
        []
        items


currentRate : Form.State () -> Float
currentRate state =
    case ( Form.get fields.currency state, Form.get fields.rate state ) of
        ( Just "NOK", _ ) ->
            1

        ( _, Just r ) ->
            if r > 0 then
                r

            else
                1

        _ ->
            1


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


setDue : Maybe Api.Customers.Customer -> Form.State () -> Form.State ()
setDue customer state =
    case ( customer, Form.get fields.issueDate state ) of
        ( Just c, Just issue ) ->
            Form.set fields.dueDate (Just (Date.addDays c.paymentDays issue)) state

        _ ->
            state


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
                setDue (Just c) withCustomer
    }



-- TOTALS


type alias Totals =
    { net : Int
    , groups : List ( Int, Int, Int )
    , vat : Int
    }


{-| Net per line, VAT per rate group on the group's net (the server's rule), all in minor units
of the invoice currency. A line's rate is its VAT code's when the user may choose one, 0 for a
customer outside Norway, else the product's.
-}
totalsOf : Bool -> Model -> Totals
totalsOf mayCode model =
    let
        state =
            model.form

        foreign =
            model.customer |> Maybe.map (\c -> c.country /= "NO" && c.country /= "") |> Maybe.withDefault False

        codeRate code =
            Remote.toMaybe model.editor
                |> Maybe.andThen (\e -> e.vatCodes |> List.filter (\v -> v.code == code) |> List.head)
                |> Maybe.map .rateBp

        rateOf r =
            case ( mayCode, Form.get r.vatCode state |> Maybe.andThen codeRate ) of
                ( True, Just bp ) ->
                    bp

                _ ->
                    if foreign then
                        0

                    else
                        Form.get r.product state
                            |> Maybe.andThen (findProduct model)
                            |> Maybe.map .vatBp
                            |> Maybe.withDefault 2500

        netOf r =
            let
                q =
                    Form.get r.quantity state |> Maybe.withDefault 0

                p =
                    Form.get r.unitPrice state |> Maybe.withDefault 0

                d =
                    Form.get r.discount state |> Maybe.withDefault 0
            in
            round (q * p * 100 * (100 - d) / 100)

        perLine =
            Form.rowFields fields.lines state |> List.map (\r -> ( rateOf r, netOf r ))

        groups =
            List.foldl (\( bp, n ) -> Dict.update bp (\cur -> Just (Maybe.withDefault 0 cur + n))) Dict.empty perLine
                |> Dict.toList
                |> List.map (\( bp, n ) -> ( bp, n, (n * bp + 5000) // 10000 ))
    in
    { net = List.sum (List.map Tuple.second perLine)
    , groups = groups
    , vat = List.sum (List.map (\( _, _, v ) -> v) groups)
    }


amountText : Settings -> String -> Int -> String
amountText settings currency minor =
    Money.currency currency
        |> Maybe.andThen (\c -> Money.fromMinor c minor)
        |> Maybe.map (Ui.money settings)
        |> Maybe.withDefault (String.fromInt minor)


percentText : Int -> String
percentText bp =
    String.fromFloat (toFloat bp / 100) ++ " %"



-- VIEW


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
                , form = form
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
                , body = sections settings mayCode model
                }
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = title, subtitle = "", back = Just ( cancel, Copy.invoices locale ), actions = [], badges = [] }
        , viewWarnings settings model
        , viewConflict settings model
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignStart ]
            [ Card.view [ Card.title title, Card.headingLevel 2, Card.id "invoice-editor-body" ]
                (if model.loaded == Remote.NotAsked then
                    frame ()

                 else
                    RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                        model.loaded
                        frame
                )
            , viewTotals settings mayCode model
            ]
        ]


viewWarnings : Settings -> Model -> Html Msg
viewWarnings settings model =
    let
        locale =
            Settings.locale settings
    in
    if List.isEmpty model.warnings then
        Html.text ""

    else
        Alert.view [ Alert.tone Theme.Warning, Alert.title (W.warningsTitle locale), Alert.settings settings ]
            (String.join " " model.warnings
                ++ (case model.id of
                        Just id ->
                            " " ++ (Route.href (Route.InvoiceDetail id) |> (\_ -> W.openDraft locale))

                        Nothing ->
                            ""
                   )
            )


viewConflict : Settings -> Model -> Html Msg
viewConflict settings model =
    let
        locale =
            Settings.locale settings
    in
    if model.conflict then
        Layout.stack [ Layout.gap 2 ]
            [ Alert.view [ Alert.tone Theme.Warning, Alert.title (W.conflictTitle locale), Alert.settings settings ] (W.conflictText locale)
            , Button.view [ Button.secondary, Button.onClick Reload, Button.id "invoice-reload", Button.settings settings ] (W.reloadLatest locale)
            ]

    else
        Html.text ""


sections : Settings -> Bool -> Model -> Form.View Msg -> Fields -> List (Html Msg)
sections settings mayCode model bound f =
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
            model.customer |> Maybe.map (\c -> c.country /= "NO" && c.country /= "") |> Maybe.withDefault False

        rows =
            Form.rowFields f.lines model.form
    in
    [ FormLayout.section (W.customer locale)
        ""
        [ FormLayout.grid 2
            [ Form.select bound
                f.customer
                (Remote.map (List.map (\c -> Select.option c.id (customerLabel c))) customerHits)
                [ Select.serverSearch
                , Select.onRetry (RetryCustomers customerText)
                , Select.label (W.customer locale)
                , Select.searchPlaceholder (W.customerSearch locale)
                , Select.settings settings
                ]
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
        locale =
            Settings.locale settings

        text =
            Form.query r.product model.form

        hits =
            Dict.get text model.products |> Maybe.withDefault Remote.Loading

        editor =
            Remote.toMaybe model.editor

        accountOptions =
            editor
                |> Maybe.map (\e -> List.map (\a -> Select.option a.id (a.code ++ " " ++ Locale.pick locale { nb = a.nameNb, en = a.name })) e.accounts)
                |> Maybe.withDefault []

        vatOptions =
            editor
                |> Maybe.map (\e -> List.map (\v -> Select.option v.code (v.code ++ " " ++ Locale.pick locale { nb = v.nameNb, en = v.name })) e.vatCodes)
                |> Maybe.withDefault []
    in
    Layout.stack [ Layout.gap 2 ]
        [ FormLayout.grid 4
            ([ Form.select bound
                r.product
                (Remote.map (List.map (\p -> Select.option p.id (productLabel locale p))) hits)
                [ Select.serverSearch
                , Select.onRetry (RetryProducts text)
                , Select.clearable
                , Select.label (W.product locale)
                , Select.searchPlaceholder (W.productSearch locale)
                , Select.settings settings
                ]
             , Form.textInput bound r.description [ TextInput.label (W.description locale), TextInput.settings settings ]
             , Form.numberInput bound r.quantity [ NumberInput.label (W.quantity locale), NumberInput.decimals 0, NumberInput.min 1, NumberInput.settings settings ]
             , Form.textInput bound r.unit [ TextInput.label (W.unit locale), TextInput.settings settings ]
             , Form.numberInput bound r.unitPrice [ NumberInput.label (W.unitPrice locale), NumberInput.decimals 2, NumberInput.min 0, NumberInput.settings settings ]
             , Form.numberInput bound r.discount [ NumberInput.label (W.discount locale), NumberInput.decimals 2, NumberInput.min 0, NumberInput.settings settings ]
             ]
                ++ (if mayCode then
                        [ Form.select bound r.vatCode (Remote.Loaded vatOptions) [ Select.label (W.vatCode locale), Select.clearable, Select.settings settings ]
                        , Form.select bound r.account (Remote.Loaded accountOptions) [ Select.label (W.account locale), Select.clearable, Select.settings settings ]
                        ]

                    else
                        []
                   )
            )
        , Form.removeRow bound f.lines index []
        ]


viewTotals : Settings -> Bool -> Model -> Html Msg
viewTotals settings mayCode model =
    let
        locale =
            Settings.locale settings

        currency =
            Form.get fields.currency model.form |> Maybe.withDefault "NOK"

        t =
            totalsOf mayCode model

        rate =
            currentRate model.form

        gross =
            t.net + t.vat

        money =
            amountText settings currency
    in
    Card.view [ Card.title (W.totals locale), Card.headingLevel 2, Card.id "invoice-totals" ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings settings ]
            ([ DescriptionList.text (W.net locale) (money t.net) ]
                ++ List.map (\( bp, _, vat ) -> DescriptionList.text (W.vatAt locale (percentText bp)) (money vat)) t.groups
                ++ [ DescriptionList.text (W.grandTotal locale) (money gross) ]
                ++ (if currency /= "NOK" then
                        [ DescriptionList.text (W.totalNok locale) (amountText settings "NOK" (round (toFloat gross * rate))) ]

                    else
                        []
                   )
            )
        ]
