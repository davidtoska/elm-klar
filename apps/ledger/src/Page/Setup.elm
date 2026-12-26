module Page.Setup exposing (Model(..), Msg, enter, isDirty, overlays, update, view)

{-| The screens that set the application up, as one page of `Pages`: the products, the company and
the exchange rates (S31), the users and the roles (S22), and the bank rules (S28). The
reminders, the aged balances and the two letters (S29), a new credit note (S30) and the payment runs
(S36) are held here too, so `Pages` stays small.
-}

import Context exposing (Context)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings exposing (Settings)
import Page.Aged
import Page.BankRules
import Page.Company
import Page.CreditNote
import Page.PaymentRun
import Page.PaymentRuns
import Page.Products
import Page.Rates
import Page.Reminders
import Page.Roles
import Page.SalesPrint
import Page.Users
import Route exposing (Route)
import Ui exposing (Effect(..))


type Model
    = Products Page.Products.Model
    | Company Page.Company.Model
    | Rates Page.Rates.Model
    | Users Page.Users.Model
    | Roles Page.Roles.Model
    | BankRules Page.BankRules.Model
    | Aged Page.Aged.Model
    | Reminders Page.Reminders.Model
    | Letter Page.SalesPrint.Model
    | CreditNote Page.CreditNote.Model
    | PaymentRuns Page.PaymentRuns.Model
    | PaymentRun Page.PaymentRun.Model


type Msg
    = ProductsMsg Page.Products.Msg
    | CompanyMsg Page.Company.Msg
    | RatesMsg Page.Rates.Msg
    | UsersMsg Page.Users.Msg
    | RolesMsg Page.Roles.Msg
    | BankRulesMsg Page.BankRules.Msg
    | AgedMsg Page.Aged.Msg
    | RemindersMsg Page.Reminders.Msg
    | LetterMsg Page.SalesPrint.Msg
    | CreditNoteMsg Page.CreditNote.Msg
    | PaymentRunsMsg Page.PaymentRuns.Msg
    | PaymentRunMsg Page.PaymentRun.Msg


{-| Open the screen of a route. `before` is the page that was open: the products list writes its
query into the address and must not start again when that address comes back.
-}
enter : Settings -> String -> String -> Route -> Maybe Model -> ( Model, Cmd Msg, Effect )
enter settings seed query route before =
    case route of
        Route.Company ->
            Page.Company.init seed |> (\( page, cmd ) -> ( Company page, Cmd.map CompanyMsg cmd, NoEffect ))

        Route.Rates ->
            Page.Rates.init query |> (\( page, cmd ) -> ( Rates page, Cmd.map RatesMsg cmd, NoEffect ))

        Route.Users ->
            Page.Users.init seed |> (\( page, cmd ) -> ( Users page, Cmd.map UsersMsg cmd, NoEffect ))

        Route.Roles ->
            Page.Roles.init seed |> (\( page, cmd ) -> ( Roles page, Cmd.map RolesMsg cmd, NoEffect ))

        Route.BankRules ->
            Page.BankRules.enter seed query |> (\( page, cmd ) -> ( BankRules page, Cmd.map BankRulesMsg cmd, NoEffect ))

        Route.Aged ->
            Page.Aged.enter query
                (case before of
                    Just (Aged page) ->
                        Just page

                    _ ->
                        Nothing
                )
                |> (\( page, cmd ) -> ( Aged page, Cmd.map AgedMsg cmd, NoEffect ))

        Route.Reminders ->
            (case before of
                Just (Reminders page) ->
                    page

                _ ->
                    Page.Reminders.init seed
            )
                |> Page.Reminders.enter query
                |> with Reminders RemindersMsg

        Route.InvoiceCredit id ->
            Page.CreditNote.init seed settings id |> (\( page, cmd ) -> ( CreditNote page, Cmd.map CreditNoteMsg cmd, NoEffect ))

        Route.PaymentRuns ->
            (case before of
                Just (PaymentRuns page) ->
                    ( page, Cmd.none )

                _ ->
                    Page.PaymentRuns.init seed
            )
                |> (\( page, cmd ) -> ( PaymentRuns (Page.PaymentRuns.enter query page), Cmd.map PaymentRunsMsg cmd, NoEffect ))

        Route.PaymentRun id ->
            Page.PaymentRun.init seed id |> (\( page, cmd ) -> ( PaymentRun page, Cmd.map PaymentRunMsg cmd, NoEffect ))

        Route.PrintReminder id ->
            Page.SalesPrint.reminder id |> (\( page, cmd ) -> ( Letter page, Cmd.map LetterMsg cmd, NoEffect ))

        Route.PrintStatement id ->
            Page.SalesPrint.statement id query |> (\( page, cmd ) -> ( Letter page, Cmd.map LetterMsg cmd, NoEffect ))

        _ ->
            (case before of
                Just (Products page) ->
                    page

                _ ->
                    Page.Products.init seed
            )
                |> Page.Products.enter query
                |> with Products ProductsMsg


with : (page -> Model) -> (msg -> Msg) -> ( page, Cmd msg, Effect ) -> ( Model, Cmd Msg, Effect )
with toModel toMsg ( page, cmd, effect ) =
    ( toModel page, Cmd.map toMsg cmd, effect )


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case ( msg, model ) of
        ( ProductsMsg inner, Products page ) ->
            Page.Products.update settings inner page |> with Products ProductsMsg

        ( CompanyMsg inner, Company page ) ->
            Page.Company.update settings inner page |> with Company CompanyMsg

        ( RatesMsg inner, Rates page ) ->
            Page.Rates.update inner page |> with Rates RatesMsg

        ( UsersMsg inner, Users page ) ->
            Page.Users.update settings inner page |> with Users UsersMsg

        ( RolesMsg inner, Roles page ) ->
            Page.Roles.update settings inner page |> with Roles RolesMsg

        ( BankRulesMsg inner, BankRules page ) ->
            Page.BankRules.update settings inner page |> with BankRules BankRulesMsg

        ( AgedMsg inner, Aged page ) ->
            Page.Aged.update inner page |> with Aged AgedMsg

        ( RemindersMsg inner, Reminders page ) ->
            Page.Reminders.update settings inner page |> with Reminders RemindersMsg

        ( LetterMsg inner, Letter page ) ->
            Page.SalesPrint.update inner page |> with Letter LetterMsg

        ( CreditNoteMsg inner, CreditNote page ) ->
            Page.CreditNote.update settings inner page |> with CreditNote CreditNoteMsg

        ( PaymentRunsMsg inner, PaymentRuns page ) ->
            Page.PaymentRuns.update settings inner page |> with PaymentRuns PaymentRunsMsg

        ( PaymentRunMsg inner, PaymentRun page ) ->
            Page.PaymentRun.update settings inner page |> with PaymentRun PaymentRunMsg

        _ ->
            ( model, Cmd.none, NoEffect )


isDirty : Model -> Bool
isDirty model =
    case model of
        Products page ->
            Page.Products.isDirty page

        Company page ->
            Page.Company.isDirty page

        BankRules page ->
            Page.BankRules.isDirty page

        CreditNote page ->
            Page.CreditNote.isDirty page

        PaymentRuns page ->
            Page.PaymentRuns.isDirty page

        Roles page ->
            Page.Roles.isDirty page

        _ ->
            False


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    case model of
        Products page ->
            List.map (Overlay.map ProductsMsg) (Page.Products.overlays settings page)

        Users page ->
            List.map (Overlay.map UsersMsg) (Page.Users.overlays settings page)

        BankRules page ->
            List.map (Overlay.map BankRulesMsg) (Page.BankRules.overlays settings page)

        Aged page ->
            List.map (Overlay.map AgedMsg) (Page.Aged.overlays settings page)

        Reminders page ->
            List.map (Overlay.map RemindersMsg) (Page.Reminders.overlays settings page)

        PaymentRuns page ->
            List.map (Overlay.map PaymentRunsMsg) (Page.PaymentRuns.overlays settings page)

        PaymentRun page ->
            List.map (Overlay.map PaymentRunMsg) (Page.PaymentRun.overlays settings page)

        _ ->
            []


view : Context -> Model -> Html Msg
view context model =
    case model of
        Products page ->
            Html.map ProductsMsg (Page.Products.view context page)

        Company page ->
            Html.map CompanyMsg (Page.Company.view context.settings page)

        Rates page ->
            Html.map RatesMsg (Page.Rates.view context.settings page)

        Users page ->
            Html.map UsersMsg (Page.Users.view context.settings context.user page)

        Roles page ->
            Html.map RolesMsg (Page.Roles.view context.settings page)

        BankRules page ->
            Html.map BankRulesMsg (Page.BankRules.view context page)

        Aged page ->
            Html.map AgedMsg (Page.Aged.view context.settings page)

        Reminders page ->
            Html.map RemindersMsg (Page.Reminders.view context page)

        Letter page ->
            Html.map LetterMsg (Page.SalesPrint.view context.settings page)

        CreditNote page ->
            Html.map CreditNoteMsg (Page.CreditNote.view context.settings page)

        PaymentRuns page ->
            Html.map PaymentRunsMsg (Page.PaymentRuns.view context page)

        PaymentRun page ->
            Html.map PaymentRunMsg (Page.PaymentRun.view context page)
