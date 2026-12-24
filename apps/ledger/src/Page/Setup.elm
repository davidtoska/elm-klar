module Page.Setup exposing (Model, Msg, enter, isDirty, overlays, update, view)

{-| The screens that set the application up, as one page of `Pages`: the products, the company and
the exchange rates (S31), and the users and the roles (S22).
-}

import Context exposing (Context)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings exposing (Settings)
import Page.Company
import Page.Products
import Page.Rates
import Page.Roles
import Page.Users
import Route exposing (Route)
import Ui exposing (Effect(..))


type Model
    = Products Page.Products.Model
    | Company Page.Company.Model
    | Rates Page.Rates.Model
    | Users Page.Users.Model
    | Roles Page.Roles.Model


type Msg
    = ProductsMsg Page.Products.Msg
    | CompanyMsg Page.Company.Msg
    | RatesMsg Page.Rates.Msg
    | UsersMsg Page.Users.Msg
    | RolesMsg Page.Roles.Msg


{-| Open the screen of a route. `before` is the page that was open: the products list writes its
query into the address and must not start again when that address comes back.
-}
enter : String -> String -> Route -> Maybe Model -> ( Model, Cmd Msg, Effect )
enter seed query route before =
    case route of
        Route.Company ->
            Page.Company.init seed |> (\( page, cmd ) -> ( Company page, Cmd.map CompanyMsg cmd, NoEffect ))

        Route.Rates ->
            Page.Rates.init |> (\( page, cmd ) -> ( Rates page, Cmd.map RatesMsg cmd, NoEffect ))

        Route.Users ->
            Page.Users.init seed |> (\( page, cmd ) -> ( Users page, Cmd.map UsersMsg cmd, NoEffect ))

        Route.Roles ->
            Page.Roles.init seed |> (\( page, cmd ) -> ( Roles page, Cmd.map RolesMsg cmd, NoEffect ))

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

        _ ->
            ( model, Cmd.none, NoEffect )


isDirty : Model -> Bool
isDirty model =
    case model of
        Products page ->
            Page.Products.isDirty page

        Company page ->
            Page.Company.isDirty page

        _ ->
            False


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    case model of
        Products page ->
            List.map (Overlay.map ProductsMsg) (Page.Products.overlays settings page)

        Users page ->
            List.map (Overlay.map UsersMsg) (Page.Users.overlays settings page)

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
