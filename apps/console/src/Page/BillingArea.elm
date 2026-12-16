module Page.BillingArea exposing (Model, Msg, enter, init, overlays, update, view)

{-| The four billing screens behind one door, so that `Pages` stays small: all invoices
(`/invoices`), one invoice (`/invoices/{id}` and `/tenants/{id}/invoices/{iid}`), the billing of an
organisation (`/tenants/{id}/billing`) and the printed invoice, each with its own model.
-}

import Context exposing (Context, Out)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Page.Billing
import Page.Invoice
import Page.Invoices
import Page.OrgClosed
import Page.PrintInvoice
import Route exposing (Route)


type alias Model =
    { list : Page.Invoices.Model
    , one : Page.Invoice.Model
    , billing : Page.Billing.Model
    , print : Page.PrintInvoice.Model
    , closed : Page.OrgClosed.Model
    }


type Msg
    = ListMsg Page.Invoices.Msg
    | OneMsg Page.Invoice.Msg
    | BillingMsg Page.Billing.Msg
    | PrintMsg Page.PrintInvoice.Msg
    | ClosedMsg Page.OrgClosed.Msg


init : Model
init =
    { list = Page.Invoices.init, one = Page.Invoice.init, billing = Page.Billing.init, print = Page.PrintInvoice.init, closed = Page.OrgClosed.init }


enter : Context -> Route -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context route query model =
    if context.closed then
        Page.OrgClosed.enter context model.closed
            |> (\( next, cmd, out ) -> ( { model | closed = next }, Cmd.map ClosedMsg cmd, out ))

    else
        enterOpen context route query model


enterOpen : Context -> Route -> String -> Model -> ( Model, Cmd Msg, List Out )
enterOpen context route query model =
    case route of
        Route.Invoice id ->
            let
                ( next, cmd, out ) =
                    Page.Invoice.enter context Nothing id model.one
            in
            ( { model | one = next }, Cmd.map OneMsg cmd, out )

        Route.TenantInvoice tenant id ->
            let
                ( next, cmd, out ) =
                    Page.Invoice.enter context (Just tenant) id model.one
            in
            ( { model | one = next }, Cmd.map OneMsg cmd, out )

        Route.TenantBilling tenant ->
            let
                ( next, cmd, out ) =
                    Page.Billing.enter context tenant model.billing
            in
            ( { model | billing = next }, Cmd.map BillingMsg cmd, out )

        Route.PrintInvoice tenant id ->
            let
                ( next, cmd, out ) =
                    Page.PrintInvoice.enter context tenant id model.print
            in
            ( { model | print = next }, Cmd.map PrintMsg cmd, out )

        _ ->
            let
                ( next, cmd, out ) =
                    Page.Invoices.enter context query model.list
            in
            ( { model | list = next }, Cmd.map ListMsg cmd, out )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        ListMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Invoices.update context inner model.list
            in
            ( { model | list = next }, Cmd.map ListMsg cmd, out )

        OneMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Invoice.update context inner model.one
            in
            ( { model | one = next }, Cmd.map OneMsg cmd, out )

        BillingMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Billing.update context inner model.billing
            in
            ( { model | billing = next }, Cmd.map BillingMsg cmd, out )

        ClosedMsg inner ->
            Page.OrgClosed.update context inner model.closed
                |> (\( next, cmd, out ) -> ( { model | closed = next }, Cmd.map ClosedMsg cmd, out ))

        PrintMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.PrintInvoice.update context inner model.print
            in
            ( { model | print = next }, Cmd.map PrintMsg cmd, out )


view : Context -> Route -> Model -> { header : Html Msg, body : Html Msg }
view context route model =
    let
        wrap toMsg page =
            { header = Html.map toMsg page.header, body = Html.map toMsg page.body }
    in
    if context.closed then
        wrap ClosedMsg (Page.OrgClosed.view context model.closed)

    else
        case route of
            Route.Invoice _ ->
                wrap OneMsg (Page.Invoice.view context model.one)

            Route.TenantInvoice _ _ ->
                wrap OneMsg (Page.Invoice.view context model.one)

            Route.TenantBilling _ ->
                wrap BillingMsg (Page.Billing.view context model.billing)

            Route.PrintInvoice _ _ ->
                wrap PrintMsg (Page.PrintInvoice.view context model.print)

            _ ->
                wrap ListMsg (Page.Invoices.view context model.list)


{-| The dialogs of the billing page, for `AppShell.overlays`.
-}
overlays : Context -> Route -> Model -> List (Overlay Msg)
overlays context route model =
    case route of
        Route.TenantBilling _ ->
            List.map (Overlay.map BillingMsg) (Page.Billing.overlays context model.billing)

        Route.Invoice _ ->
            List.map (Overlay.map OneMsg) (Page.Invoice.overlays context model.one)

        Route.TenantInvoice _ _ ->
            List.map (Overlay.map OneMsg) (Page.Invoice.overlays context model.one)

        _ ->
            []
