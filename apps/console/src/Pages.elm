module Pages exposing (Model, Msg, enter, init, update, view)

{-| The pages behind one union, so that Main stays small: each page has its model, message,
`enter`, `update` and `view`. A page model survives moving between pages and is dropped when
the session ends (Main starts again from `init`).
-}

import Context exposing (Context, Out)
import Html exposing (Html)
import Page.NoAccess
import Page.NotFound
import Page.Tenants
import Route exposing (Route)


type alias Model =
    { tenants : Page.Tenants.Model }


type Msg
    = TenantsMsg Page.Tenants.Msg


init : Model
init =
    { tenants = Page.Tenants.init }


{-| What is shown for a route: a page, or one of the two status pages.
-}
type Shown
    = Tenants
    | Missing
    | Denied String


shown : Context -> Route -> Shown
shown context route =
    case route of
        Route.Tenants ->
            if Context.can context "tenant.read" then
                Tenants

            else if context.user.kind == "staff" then
                Denied "tenant.read"

            else
                Missing

        _ ->
            Missing


{-| The route was entered, or its address changed (the query is what follows the `?`).
-}
enter : Context -> Route -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context route query model =
    case shown context route of
        Tenants ->
            let
                ( next, cmd, out ) =
                    Page.Tenants.enter context query model.tenants
            in
            ( { model | tenants = next }, Cmd.map TenantsMsg cmd, out )

        _ ->
            ( model, Cmd.none, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        TenantsMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Tenants.update context inner model.tenants
            in
            ( { model | tenants = next }, Cmd.map TenantsMsg cmd, out )


view : Context -> Route -> Model -> { header : Html Msg, body : Html Msg }
view context route model =
    case shown context route of
        Tenants ->
            let
                page =
                    Page.Tenants.view context model.tenants
            in
            { header = Html.map TenantsMsg page.header, body = Html.map TenantsMsg page.body }

        Denied permission ->
            { header = Html.text "", body = Page.NoAccess.view context permission }

        Missing ->
            { header = Html.text "", body = Page.NotFound.view context }
