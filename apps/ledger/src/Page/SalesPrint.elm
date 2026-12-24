module Page.SalesPrint exposing (Model, Msg, reminder, statement, update, view)

{-| The two letters to a customer (S29): a reminder (`/print/reminder/:id`) and the statement of
account (`/print/statement/:customerId?from=&to=`). Like the printed invoice they have no shell,
are always light and speak the language of the customer.
-}

import Api
import Api.Customers
import Api.Invoices
import Api.Reminders exposing (Letter)
import Copy.Invoice as C
import Copy.Reminders as R
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Button as Button
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Page.StatementKit as Kit
import Ui exposing (Effect(..))


type Model
    = Reminder Int (Remote Letter)
    | Statement { id : Int, query : String, customer : Remote Api.Customers.Detail, company : Remote Api.Invoices.Company, statement : Remote Api.Customers.Statement }


type Msg
    = GotLetter (Result Api.Failure Letter)
    | GotCustomer (Result Api.Failure Api.Customers.Detail)
    | GotCompany (Result Api.Failure Api.Invoices.Company)
    | GotStatement (Result Api.Failure Api.Customers.Statement)
    | PrintClicked
    | Reload


loading : Remote a
loading =
    Remote.refresh Remote.NotAsked


reminder : Int -> ( Model, Cmd Msg )
reminder id =
    ( Reminder id loading, Ui.get ("/api/reminders/" ++ String.fromInt id) Api.Reminders.letterDecoder GotLetter )


statement : Int -> String -> ( Model, Cmd Msg )
statement id query =
    let
        range =
            Kit.fromQuery query

        customer =
            "/api/customers/" ++ String.fromInt id
    in
    ( Statement { id = id, query = query, customer = loading, company = loading, statement = loading }
    , Cmd.batch
        [ Ui.get customer Api.Customers.detailDecoder GotCustomer
        , Ui.get "/api/company" Api.Invoices.companyDecoder GotCompany
        , Ui.get (customer ++ "/statement" ++ Kit.query [ ( "from", range.from ), ( "to", range.to ) ]) Api.Customers.statementDecoder GotStatement
        ]
    )


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case ( msg, model ) of
        ( PrintClicked, _ ) ->
            ( model, Cmd.none, PrintDocument )

        ( Reload, Reminder id _ ) ->
            reminder id |> (\( fresh, cmd ) -> ( fresh, cmd, NoEffect ))

        ( Reload, Statement s ) ->
            statement s.id s.query |> (\( fresh, cmd ) -> ( fresh, cmd, NoEffect ))

        ( GotLetter result, Reminder id letter ) ->
            Ui.settle letter result |> (\( next, effect ) -> ( Reminder id next, Cmd.none, effect ))

        ( GotCustomer result, Statement s ) ->
            Ui.settle s.customer result |> (\( next, effect ) -> ( Statement { s | customer = next }, Cmd.none, effect ))

        ( GotCompany result, Statement s ) ->
            Ui.settle s.company result |> (\( next, effect ) -> ( Statement { s | company = next }, Cmd.none, effect ))

        ( GotStatement result, Statement s ) ->
            Ui.settle s.statement result |> (\( next, effect ) -> ( Statement { s | statement = next }, Cmd.none, effect ))

        _ ->
            ( model, Cmd.none, NoEffect )



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        document customer =
            settings
                |> Settings.withMode Theme.Light
                |> Settings.withLocale (customer |> Maybe.andThen (.language >> Locale.fromCode) |> Maybe.withDefault (Settings.locale settings))

        frame doc remote draw =
            Html.div [ Attributes.class "print-page" ]
                [ Html.div [ Attributes.class "print-hide" ]
                    [ Layout.row [ Layout.gap 3, Layout.padding 3 ]
                        [ Button.view [ Button.primary, Button.icon Icon.receipt, Button.id "print-now", Button.onClick PrintClicked, Button.settings settings ]
                            (C.printNow (Settings.locale settings))
                        ]
                    ]
                , Html.main_ [ Attributes.class "print-doc" ]
                    (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (C.loading (Settings.locale doc)), RemoteView.settings doc ]
                        remote
                        (\value -> [ draw doc value ])
                    )
                ]
    in
    case model of
        Reminder _ letter ->
            frame (document (Remote.toMaybe letter |> Maybe.map .customer)) letter viewLetter

        Statement s ->
            frame (document (Remote.toMaybe s.customer |> Maybe.map .customer))
                (Remote.map3 (\d company items -> ( d.customer, company, items )) s.customer s.company s.statement)
                viewStatement


{-| Seller, title and buyer: the head both letters share.
-}
head : Settings -> String -> Api.Invoices.Company -> Api.Customers.Customer -> List (DescriptionList.Item msg) -> List (Html msg)
head settings title company customer facts =
    let
        locale =
            Settings.locale settings
    in
    [ Layout.row [ Layout.gap 6, Layout.wrap, Layout.justifyBetween ]
        [ Layout.stack [ Layout.gap 1 ]
            [ Text.heading company.name
            , Text.paragraph (company.address ++ ", " ++ company.postalCode ++ " " ++ company.city)
            , Text.muted (C.orgNr locale company.orgNo company.vatRegistered ++ " - " ++ C.foretaksregisteret locale)
            ]
        , Text.title title
        ]
    , Layout.grid [ Layout.columns 2, Layout.gap 6 ]
        [ Layout.stack [ Layout.gap 1 ]
            [ Text.headingAt 2 (C.billTo locale)
            , Text.paragraph customer.name
            , Text.paragraph customer.address
            , Text.paragraph (customer.postalCode ++ " " ++ customer.city ++ " " ++ customer.country)
            ]
        , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings settings ]
            (DescriptionList.text (C.customerNumber locale) customer.number :: facts)
        ]
    ]


article : List (Html msg) -> Html msg
article parts =
    Html.article [ Attributes.class "print-article" ] [ Layout.stack [ Layout.gap 6 ] parts ]


viewLetter : Settings -> Letter -> Html msg
viewLetter settings letter =
    let
        locale =
            Settings.locale settings

        row =
            letter.invoice.row

        date =
            Ui.date settings

        nonZero label value =
            if Money.isZero value then
                []

            else
                [ DescriptionList.text label (Ui.money settings value) ]
    in
    article
        (head settings
            (R.levelName locale letter.reminder.level)
            letter.company
            letter.customer
            [ DescriptionList.text (R.date locale) (date letter.reminder.sentAt)
            , DescriptionList.text (C.invoiceNumber locale) row.number
            , DescriptionList.text (C.dueDate locale) (date row.dueDate)
            , DescriptionList.text (C.kid locale) letter.invoice.kid
            ]
            ++ [ Text.paragraph (R.letterText locale letter.reminder.level (date letter.reminder.newDueDate))
               , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings settings ]
                    (List.concat
                        [ [ DescriptionList.text (R.originalAmount locale) (Ui.money settings row.gross) ]
                        , nonZero (R.credited locale) row.credited
                        , nonZero (R.alreadyPaid locale) row.paid
                        , nonZero (R.fees locale) row.fees
                        , [ DescriptionList.text (R.toPay locale) (Ui.money settings row.outstanding)
                          , DescriptionList.text (R.newDueDate locale) (date letter.reminder.newDueDate)
                          ]
                        ]
                    )
               , bankLine settings letter.company
               ]
        )


bankLine : Settings -> Api.Invoices.Company -> Html msg
bankLine settings company =
    let
        locale =
            Settings.locale settings
    in
    Text.paragraph (C.bankAccount locale ++ ": " ++ company.bankAccountNo ++ " - " ++ C.iban locale ++ " " ++ company.iban)


viewStatement : Settings -> ( Api.Customers.Customer, Api.Invoices.Company, Api.Customers.Statement ) -> Html msg
viewStatement settings ( customer, company, items ) =
    let
        locale =
            Settings.locale settings

        date =
            Ui.date settings

        header label =
            Html.th [ Attributes.scope "col" ] [ Html.text label ]

        headerNum label =
            Html.th [ Attributes.scope "col", Attributes.class "num" ] [ Html.text label ]

        money : Money -> Html msg
        money value =
            Html.td [ Attributes.class "num" ] [ Html.text (Ui.amount settings value) ]
    in
    article
        (head settings
            (R.statement locale)
            company
            customer
            [ DescriptionList.text (R.date locale) (Settings.today settings |> Maybe.map (Date.toIso >> date) |> Maybe.withDefault "")
            , DescriptionList.text (R.balance locale) (Ui.money settings items.balance)
            ]
            ++ [ if List.isEmpty items.items then
                    Text.paragraph (R.noOpenItems locale)

                 else
                    Html.table [ Attributes.class "print-lines" ]
                        [ Html.caption [ Attributes.class "print-caption" ] [ Html.text (R.statement locale) ]
                        , Html.thead []
                            [ Html.tr []
                                [ header (C.invoiceNumber locale)
                                , header (C.invoiceDate locale)
                                , header (C.dueDate locale)
                                , headerNum (R.openItem locale)
                                , headerNum (R.inNok locale)
                                , headerNum (R.balance locale)
                                ]
                            ]
                        , Html.tbody []
                            (List.map
                                (\i ->
                                    Html.tr [ Attributes.class "print-row" ]
                                        [ Html.td [] [ Html.text i.number ]
                                        , Html.td [] [ Html.text (date i.issueDate) ]
                                        , Html.td [] [ Html.text (date i.dueDate) ]
                                        , Html.td [ Attributes.class "num" ] [ Html.text (Ui.money settings i.outstanding) ]
                                        , money i.base
                                        , money i.running
                                        ]
                                )
                                items.items
                            )
                        ]
               , bankLine settings company
               ]
        )
