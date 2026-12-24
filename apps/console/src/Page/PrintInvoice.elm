module Page.PrintInvoice exposing (Model, Msg, enter, init, update, view)

{-| The printed invoice (screen 36), drawn without the shell: a document in the language the
invoice was written in (`nb` for a Norwegian buyer, `en` otherwise), not the viewer's. It reads
the organisation's route, so a member and a staff member see the same document. The Print button
asks the browser to print; `print.css` hides everything else.
-}

import Api
import Api.Billing as Billing exposing (Detail, Line)
import Context exposing (Context, Out(..))
import Copy.Invoices as Texts
import Html exposing (Html)
import Html.Attributes
import Klar.Button as Button
import Klar.Date exposing (Date)
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Page.NotFound
import Ports


type alias Model =
    { tenant : Int
    , id : Int
    , detail : Remote Detail
    , missing : Bool
    , lines : Table.State Int
    }


type Msg
    = Got Int (Result Api.Failure Detail)
    | Retry
    | PrintClicked
    | LinesMsg Table.Msg


init : Model
init =
    { tenant = 0, id = 0, detail = Remote.NotAsked, missing = False, lines = Table.init "print-lines" }


enter : Context -> Int -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenant id model =
    if model.id == id && model.tenant == tenant && model.detail /= Remote.NotAsked then
        ( model, Cmd.none, [] )

    else
        ( { init | tenant = tenant, id = id, detail = Remote.Loading }, fetch context tenant id, [] )


fetch : Context -> Int -> Int -> Cmd Msg
fetch context tenant id =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = Billing.detailPath (Just tenant) id
        , key = ""
        , body = Nothing
        , decoder = Billing.detailDecoder
        , toMsg = Got id
        }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        ( { model | detail = Remote.Loaded detail }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else if failure.status == 404 then
                            ( { model | missing = True }, Cmd.none, [] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | detail = Remote.Loading }, fetch context model.tenant model.id, [] )

        PrintClicked ->
            ( model, Ports.printPage (), [] )

        LinesMsg inner ->
            Table.update inner model.lines |> (\( table, cmd ) -> ( { model | lines = table }, Cmd.map LinesMsg cmd, [] ))


{-| The language of the document: the invoice's own.
-}
documentLocale : Detail -> Locale
documentLocale detail =
    if detail.language == "nb" then
        Locale.nb

    else
        Locale.en


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        -- the document has its own heading once it is here
        heading =
            case model.detail of
                Remote.Loaded _ ->
                    []

                _ ->
                    [ Text.title (Texts.title1 (Settings.locale context.settings)) ]
    in
    { header = Html.text ""
    , body =
        if model.missing then
            Page.NotFound.view context

        else
            Html.div [ Html.Attributes.id "print-invoice" ]
                (heading
                    ++ RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                        model.detail
                        (\detail -> [ document context model detail ])
                )
    }


document : Context -> Model -> Detail -> Html Msg
document context model detail =
    let
        locale =
            documentLocale detail

        invoice =
            detail.invoice

        money =
            Money.toString locale

        date : Date -> String
        date =
            Format.date locale

        buyer =
            detail.buyer

        buyerIds =
            (if buyer.orgNumber /= "" then
                [ Text.caption (Texts.orgNumberLine locale buyer.orgNumber) ]

             else
                []
            )
                ++ (if buyer.vatId /= "" then
                        [ Text.caption (Texts.vatIdLine locale buyer.vatId) ]

                    else
                        []
                   )
    in
    Layout.stack [ Layout.gap 4, Layout.maxWidth 900 ]
        [ Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.justifyBetween ]
            [ Text.title (Texts.documentTitle locale invoice.kind ++ " " ++ invoice.number)
            , Button.view
                [ Button.primary
                , Button.id "invoice-print-now"
                , Button.icon Icon.print
                , Button.onClick PrintClicked
                , Button.settings context.settings
                ]
                (Texts.print (Settings.locale context.settings))
            ]
        , Layout.grid [ Layout.columns 2, Layout.gap 4 ]
            [ Layout.stack [ Layout.gap 1 ]
                [ Text.caption (Texts.seller locale)
                , Text.strong detail.seller.name
                , Text.paragraph detail.seller.address
                , Text.caption detail.seller.orgNumber
                ]
            , Layout.stack [ Layout.gap 1 ]
                ([ Text.caption (Texts.buyer locale)
                 , Text.strong buyer.name
                 , Text.paragraph buyer.addressLine
                 , Text.paragraph (buyer.postalCode ++ " " ++ buyer.city)
                 ]
                    ++ buyerIds
                )
            ]
        , Layout.grid [ Layout.columns 4, Layout.gap 3 ]
            [ fact (Texts.colIssued locale) (date invoice.issuedOn)
            , fact (Texts.colDue locale) (date invoice.dueOn)
            , fact (Texts.period locale) (date invoice.periodStart ++ " - " ++ date invoice.periodEnd)
            , fact (Texts.reference locale) detail.paymentReference
            ]
        , Table.view LinesMsg
            [ Table.ariaLabel (Texts.linesTitle locale)
            , Table.settings (Settings.withLocale locale context.settings)
            , Table.unpaged
            , Table.columns (lineColumns locale)
            , Table.remote (Remote.Loaded detail.lines)
            , Table.rowId Ids.int .id
            ]
            model.lines
        , Layout.stack [ Layout.gap 1, Layout.alignEnd ]
            ([ Text.paragraph (Texts.netLine locale (money invoice.net))
             , Text.paragraph (Texts.vatLine locale detail.vatRateBp (money invoice.vat))
             ]
                ++ (if detail.vatNote /= "" then
                        [ Text.caption detail.vatNote ]

                    else
                        []
                   )
                ++ (if Money.isZero detail.balanceApplied then
                        []

                    else
                        [ Text.paragraph (Texts.balanceLine locale (money detail.balanceApplied)) ]
                   )
                ++ [ Text.strong (Texts.totalLine locale (money invoice.total)) ]
            )
        ]


fact : String -> String -> Html msg
fact label value =
    Layout.stack [ Layout.gap 0 ] [ Text.caption label, Text.strong value ]


lineColumns : Locale -> List (Table.Column Line Msg)
lineColumns locale =
    [ Table.text (Table.columnId "description") (Texts.colDescription locale) .description [ Table.minWidth 300, Table.unsortable ]
    , Table.int (Table.columnId "quantity") (Texts.colQuantity locale) .quantity [ Table.alignRight, Table.width 140, Table.unsortable ]
    , Table.money (Table.columnId "amount") (Texts.colAmount locale) .amount [ Table.width 160, Table.unsortable ]
    ]
