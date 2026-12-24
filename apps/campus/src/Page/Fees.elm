module Page.Fees exposing (Model, Msg, enter, isDirty, overlays, save, update, view)

{-| The fee screens (S30) as one page of the application, the way `Page.Admin` and `Page.Messages` do it:
Main knows one page, this module knows which of the seven it is.
-}

import Context exposing (Context)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Page.BillingRun as Billing
import Page.FeeItems as Items
import Page.FeesReport as Report
import Page.Invoice as Detail
import Page.InvoiceForm as Editor
import Page.Invoices as Invoices
import Page.Payments as Payments
import Route exposing (Route)
import Ui exposing (Effect)


type Model
    = InvoicesPage Invoices.Model
    | DetailPage Detail.Model
    | EditorPage Editor.Model
    | PaymentsPage Payments.Model
    | ItemsPage Items.Model
    | BillingPage Billing.Model
    | ReportPage Report.Model


type Msg
    = InvoicesMsg Invoices.Msg
    | DetailMsg Detail.Msg
    | EditorMsg Editor.Msg
    | PaymentsMsg Payments.Msg
    | ItemsMsg Items.Msg
    | BillingMsg Billing.Msg
    | ReportMsg Report.Msg


{-| The page of an address. A list that is already open keeps its rows while the address changes.
-}
enter : Context -> String -> Route -> String -> Maybe Model -> ( Model, Cmd Msg, Effect )
enter context nonce route query before =
    let
        opened wrap toMsg ( page, cmd ) =
            ( wrap page, Cmd.map toMsg cmd, Ui.NoEffect )
    in
    case route of
        Route.InvoiceNew ->
            Editor.init context nonce Nothing |> opened EditorPage EditorMsg

        Route.InvoiceEdit id ->
            Editor.init context nonce (Just id) |> opened EditorPage EditorMsg

        Route.InvoiceDetail id ->
            Detail.init context nonce id |> opened DetailPage DetailMsg

        Route.FeeItems ->
            Items.init context nonce |> opened ItemsPage ItemsMsg

        Route.BillingRun ->
            Billing.init context nonce |> opened BillingPage BillingMsg

        Route.FeesReport ->
            Report.init context |> opened ReportPage ReportMsg

        Route.Payments ->
            Payments.enter context
                query
                (case before of
                    Just (PaymentsPage page) ->
                        page

                    _ ->
                        Payments.init
                )
                |> wrapped PaymentsPage PaymentsMsg

        _ ->
            Invoices.enter context
                query
                (case before of
                    Just (InvoicesPage page) ->
                        page

                    _ ->
                        Invoices.init nonce
                )
                |> wrapped InvoicesPage InvoicesMsg


wrapped : (page -> Model) -> (msg -> Msg) -> ( page, Cmd msg, Effect ) -> ( Model, Cmd Msg, Effect )
wrapped wrap toMsg ( page, cmd, effect ) =
    ( wrap page, Cmd.map toMsg cmd, effect )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case ( msg, model ) of
        ( InvoicesMsg inner, InvoicesPage page ) ->
            Invoices.update context inner page |> wrapped InvoicesPage InvoicesMsg

        ( DetailMsg inner, DetailPage page ) ->
            Detail.update context inner page |> wrapped DetailPage DetailMsg

        ( EditorMsg inner, EditorPage page ) ->
            Editor.update context inner page |> wrapped EditorPage EditorMsg

        ( PaymentsMsg inner, PaymentsPage page ) ->
            Payments.update context inner page |> wrapped PaymentsPage PaymentsMsg

        ( ItemsMsg inner, ItemsPage page ) ->
            Items.update context inner page |> wrapped ItemsPage ItemsMsg

        ( BillingMsg inner, BillingPage page ) ->
            Billing.update context inner page |> wrapped BillingPage BillingMsg

        ( ReportMsg inner, ReportPage page ) ->
            Report.update context inner page |> wrapped ReportPage ReportMsg

        _ ->
            ( model, Cmd.none, Ui.NoEffect )


isDirty : Model -> Bool
isDirty model =
    case model of
        EditorPage page ->
            Editor.isDirty page

        _ ->
            False


{-| The message of Ctrl+S on the invoice form.
-}
save : Msg
save =
    EditorMsg Editor.save


view : Context -> Model -> Html Msg
view context model =
    case model of
        InvoicesPage page ->
            Html.map InvoicesMsg (Invoices.view context page)

        DetailPage page ->
            Html.map DetailMsg (Detail.view context page)

        EditorPage page ->
            Html.map EditorMsg (Editor.view context page)

        PaymentsPage page ->
            Html.map PaymentsMsg (Payments.view context page)

        ItemsPage page ->
            Html.map ItemsMsg (Items.view context page)

        BillingPage page ->
            Html.map BillingMsg (Billing.view context page)

        ReportPage page ->
            Html.map ReportMsg (Report.view context page)


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    case model of
        DetailPage page ->
            List.map (Overlay.map DetailMsg) (Detail.overlays context page)

        ItemsPage page ->
            List.map (Overlay.map ItemsMsg) (Items.overlays context page)

        _ ->
            []
