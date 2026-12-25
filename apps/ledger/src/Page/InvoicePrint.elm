module Page.InvoicePrint exposing (Model, Msg, init, update, view)

{-| The printed invoice (`/print/invoice/:id`, COMMON 1.19): no shell, light mode, and the language
of the customer, not of the person who prints it. It draws only the document: seller and buyer,
number, dates, KID and bank account, the lines, the VAT per rate and the total. The Print button
asks Main to call `window.print()` through the `printPage` port; it is left out of the printed page.
-}

import Api
import Api.Customers
import Api.Invoices
import Copy.Invoice as C
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Ui exposing (Effect(..))


type alias Model =
    { invoice : Remote Api.Invoices.Invoice
    , customer : Remote Api.Customers.Detail
    , company : Remote Api.Invoices.Company
    , id : Int
    }


type Msg
    = GotInvoice (Result Api.Failure Api.Invoices.Invoice)
    | GotCustomer (Result Api.Failure Api.Customers.Detail)
    | GotCompany (Result Api.Failure Api.Invoices.Company)
    | PrintClicked
    | Reload


init : Int -> ( Model, Cmd Msg )
init id =
    ( { invoice = Remote.NotAsked |> Remote.refresh, customer = Remote.NotAsked |> Remote.refresh, company = Remote.NotAsked |> Remote.refresh, id = id }
    , Cmd.batch
        [ Ui.get ("/api/invoices/" ++ String.fromInt id) Api.Invoices.invoiceDecoder GotInvoice
        , Ui.get "/api/company" Api.Invoices.companyDecoder GotCompany
        ]
    )


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        GotInvoice result ->
            let
                ( invoice, effect ) =
                    Ui.settle model.invoice result

                next =
                    { model | invoice = invoice }
            in
            case result of
                Ok i ->
                    ( next
                    , Ui.get ("/api/customers/" ++ String.fromInt i.row.customerId) Api.Customers.detailDecoder GotCustomer
                    , effect
                    )

                Err _ ->
                    ( next, Cmd.none, effect )

        GotCustomer result ->
            let
                ( customer, effect ) =
                    Ui.settle model.customer result
            in
            ( { model | customer = customer }, Cmd.none, effect )

        GotCompany result ->
            let
                ( company, effect ) =
                    Ui.settle model.company result
            in
            ( { model | company = company }, Cmd.none, effect )

        PrintClicked ->
            ( model, Cmd.none, PrintDocument )

        Reload ->
            init model.id |> (\( fresh, cmd ) -> ( fresh, cmd, NoEffect ))


{-| The settings of the document: light, in the customer's language when it is known.
-}
documentSettings : Settings -> Model -> Settings
documentSettings settings model =
    let
        language =
            Remote.toMaybe model.customer
                |> Maybe.andThen (\d -> Locale.fromCode d.customer.language)
                |> Maybe.withDefault (Settings.locale settings)
    in
    settings |> Settings.withMode Theme.Light |> Settings.withLocale language


view : Settings -> Model -> Html Msg
view settings model =
    let
        doc =
            documentSettings settings model

        locale =
            Settings.locale doc

        combined =
            Remote.map3 (\i c co -> ( i, c.customer, co ))
                model.invoice
                model.customer
                model.company
    in
    Html.div [ Attributes.class "print-page" ]
        [ Html.div [ Attributes.class "print-hide" ]
            [ Layout.row [ Layout.gap 3, Layout.padding 3 ]
                [ Button.view
                    [ Button.primary
                    , Button.icon Icon.receipt
                    , Button.id "print-now"
                    , Button.onClick PrintClicked
                    , Button.settings settings
                    ]
                    (C.printNow (Settings.locale settings))
                ]
            ]
        , Html.main_ [ Attributes.class "print-doc" ]
            (RemoteView.view
                [ RemoteView.onRetry Reload
                , RemoteView.loadingLabel (C.loading locale)
                , RemoteView.settings doc
                ]
                combined
                (\( i, customer, company ) -> [ document doc i customer company ])
            )
        ]


document : Settings -> Api.Invoices.Invoice -> Api.Customers.Customer -> Api.Invoices.Company -> Html Msg
document settings i customer company =
    let
        locale =
            Settings.locale settings

        row =
            i.row

        isCredit =
            row.kind == "credit_note"

        docTitle =
            if isCredit then
                C.creditNoteDoc locale

            else
                C.invoiceDoc locale

        money value =
            Ui.money settings value

        amount value =
            Ui.amount settings value
    in
    Html.article [ Attributes.class "print-article" ]
        [ Layout.row [ Layout.gap 6, Layout.wrap, Layout.justifyBetween ]
            [ Layout.stack [ Layout.gap 1 ]
                [ Text.heading company.name
                , Text.paragraph (company.address ++ ", " ++ company.postalCode ++ " " ++ company.city)
                , Text.muted (C.orgNr locale company.orgNo company.vatRegistered ++ " - " ++ C.foretaksregisteret locale)
                ]
            , Layout.stack [ Layout.gap 1 ]
                [ Text.title docTitle
                , if isCredit then
                    Text.muted (C.creditNoteOf locale i.creditOfNumber)

                  else
                    Html.text ""
                ]
            ]
        , Layout.grid [ Layout.columns 2, Layout.gap 6 ]
            [ Layout.stack [ Layout.gap 1 ]
                [ Text.headingAt 2 (C.billTo locale)
                , Text.paragraph customer.name
                , Text.paragraph customer.address
                , Text.paragraph (customer.postalCode ++ " " ++ customer.city ++ " " ++ customer.country)
                ]
            , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings settings ]
                [ DescriptionList.text (C.invoiceNumber locale) row.number
                , DescriptionList.text (C.customerNumber locale) customer.number
                , DescriptionList.text (C.invoiceDate locale) (Ui.date settings row.issueDate)
                , DescriptionList.text (C.dueDate locale) (Ui.date settings row.dueDate)
                , DescriptionList.maybe (C.kid locale)
                    (if String.isEmpty i.kid || isCredit then
                        Nothing

                     else
                        Just i.kid
                    )
                , DescriptionList.text (C.currency locale) row.currency
                ]
            ]
        , Html.table [ Attributes.class "print-lines" ]
            [ Html.caption [ Attributes.class "print-caption" ] [ Html.text (C.lines locale) ]
            , Html.thead []
                [ Html.tr []
                    [ Html.th [ Attributes.scope "col" ] [ Html.text (C.description locale) ]
                    , Html.th [ Attributes.scope "col", Attributes.class "num" ] [ Html.text (C.quantity locale) ]
                    , Html.th [ Attributes.scope "col", Attributes.class "num" ] [ Html.text (C.unitPrice locale) ]
                    , Html.th [ Attributes.scope "col", Attributes.class "num" ] [ Html.text (C.vatCode locale) ]
                    , Html.th [ Attributes.scope "col", Attributes.class "num" ] [ Html.text (C.net locale) ]
                    ]
                ]
            , Html.tbody []
                (List.map
                    (\l ->
                        Html.tr [ Attributes.class "print-row" ]
                            [ Html.td [] [ Html.text l.description ]
                            , Html.td [ Attributes.class "num" ] [ Html.text (String.fromInt l.quantity) ]
                            , Html.td [ Attributes.class "num" ] [ Html.text (amount l.unitPrice) ]
                            , Html.td [ Attributes.class "num" ] [ Html.text (l.vatCode ++ " " ++ String.fromInt (l.vatBp // 100) ++ " %") ]
                            , Html.td [ Attributes.class "num" ] [ Html.text (amount l.net) ]
                            ]
                    )
                    i.lines
                )
            ]
        , Layout.grid [ Layout.columns 2, Layout.gap 6 ]
            [ Layout.stack [ Layout.gap 1 ]
                [ Html.table [ Attributes.class "print-lines" ]
                    [ Html.caption [ Attributes.class "print-caption" ] [ Html.text (C.vatSummary locale) ]
                    , Html.thead []
                        [ Html.tr []
                            [ Html.th [ Attributes.scope "col" ] [ Html.text (C.vatCode locale) ]
                            , Html.th [ Attributes.scope "col", Attributes.class "num" ] [ Html.text (C.basis locale) ]
                            , Html.th [ Attributes.scope "col", Attributes.class "num" ] [ Html.text (C.vat locale) ]
                            ]
                        ]
                    , Html.tbody []
                        (List.map
                            (\g ->
                                Html.tr [ Attributes.class "print-row" ]
                                    [ Html.td [] [ Html.text (g.code ++ " (" ++ String.fromInt (g.rateBp // 100) ++ " %)") ]
                                    , Html.td [ Attributes.class "num" ] [ Html.text (amount g.base) ]
                                    , Html.td [ Attributes.class "num" ] [ Html.text (amount g.tax) ]
                                    ]
                            )
                            (vatGroups i)
                        )
                    ]
                , if not (List.isEmpty i.lines) && List.all (\l -> l.vatCode == "52") i.lines then
                    Text.muted (C.exportZeroRated locale)

                  else
                    Html.text ""
                ]
            , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings settings ]
                [ DescriptionList.text (C.net locale) (money row.net)
                , DescriptionList.text (C.vat locale) (money row.vat)
                , DescriptionList.text (C.total locale) (money row.gross)
                ]
            ]
        , Layout.stack [ Layout.gap 1 ]
            [ Text.paragraph (C.bankAccount locale ++ ": " ++ company.bankAccountNo ++ " - " ++ C.iban locale ++ " " ++ company.iban)
            , if isCredit then
                Html.text ""

              else
                Text.muted (C.paymentTerms locale (Maybe.map2 Date.diffDays (Date.fromIso row.issueDate) (Date.fromIso row.dueDate)))
            ]
        ]


{-| Basis and tax per VAT code: the lines grouped by code, in the order the codes first appear.
-}
vatGroups : Api.Invoices.Invoice -> List { code : String, rateBp : Int, base : Money.Money, tax : Money.Money }
vatGroups i =
    let
        add l groups =
            case List.partition (\g -> g.code == l.vatCode) groups of
                ( [ g ], rest ) ->
                    rest ++ [ { g | base = plus g.base l.net, tax = plus g.tax l.vat } ]

                _ ->
                    groups ++ [ { code = l.vatCode, rateBp = l.vatBp, base = l.net, tax = l.vat } ]

        plus a b =
            Money.add a b |> Result.withDefault a
    in
    List.foldl add [] i.lines
