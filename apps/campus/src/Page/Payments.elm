module Page.Payments exposing (Model, Msg, enter, init, update, view)

{-| The payments received (S30), newest first, over every invoice. A payment is recorded and reversed on
its invoice.
-}

import Api
import Api.Fees as Data exposing (Payment)
import Context exposing (Context)
import Copy.Fees as Words
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int Payment, asked : Bool }


type Msg
    = ListMsg (ServerList.Msg Payment)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Payment))


init : Model
init =
    { list = (ServerList.init "payments" []).state, asked = False }


enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow context
        model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh model.list

         else
            step
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow context model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )


follow : Context -> Model -> ServerList.Step Int Payment -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "payments"
                , route = Route.Payments
                , params = []
                , decoder = Data.paymentDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame
        { title = text locale "Betalinger" "Payments"
        , intro = text locale "Alt som er mottatt. En betaling føres og tilbakeføres på fakturaen." "Everything received. A payment is recorded and reversed on its invoice."
        , actions = []
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (text locale "Betalinger" "Payments")
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "receivedOn") (text locale "Mottatt" "Received") (.receivedOn >> Ui.date settings) [ Table.width 130 ]
                , Table.text (Table.columnId "number") (text locale "Faktura" "Invoice") .number [ Table.width 150, Table.cell (\p -> ListKit.link settings (Route.InvoiceDetail p.invoiceId) p.number) ]
                , Table.text (Table.columnId "student") (text locale "Elev" "Student") .student [ Table.minWidth 170 ]
                , Table.money (Table.columnId "amount") (text locale "Beløp" "Amount") .amount [ Table.width 130 ]
                , Table.text (Table.columnId "method") (text locale "Måte" "Method") (.method >> Words.method locale) [ Table.width 110, Table.unsortable ]
                , Table.text (Table.columnId "reference") (text locale "Referanse" "Reference") .reference [ Table.width 120, Table.unsortable ]
                , Table.badge (Table.columnId "state")
                    "Status"
                    (\p ->
                        if p.reversed then
                            ( Theme.Warning, text locale "Tilbakeført" "Reversed" )

                        else
                            ( Theme.Success, text locale "Mottatt" "Received" )
                    )
                    [ Table.width 130, Table.unsortable ]
                ]
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (text locale "Søk etter faktura, KID, elev eller referanse" "Search by invoice, KID, student or reference")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "receivedOn", "number", "student", "amount" ])
            , Table.emptyState [ EmptyState.title (text locale "Ingen betalinger passer" "No payments match") ]
            ]
            model.list
        )
