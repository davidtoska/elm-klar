module Enter exposing (canSeeExceptions, enter, ordersStep, routesStep)

{-| What Main does when an address is opened: the page of the route starts, for a person who may see it,
and asks for what it shows.
-}

import Api exposing (Order, User)
import DriverPages
import Kinds
import Klar.LeaveGuard as LeaveGuard
import Klar.Remote as Remote
import Klar.Settings as Settings
import Lists
import Page.Dashboard as PageDashboard
import Page.Exceptions as PageExceptions
import Page.Order as PageOrder
import Page.OrderForm as PageOrderForm
import Reset exposing (enterScreens, landList)
import Route
import RoutePages
import Types exposing (Model, Msg(..), context, place, routesEnv)


{-| Load what the current route shows. Every entry starts a fresh request, and gives the page keys of its own.
-}
enter : Model -> ( Model, Cmd Msg )
enter before =
    let
        model =
            { before | visits = before.visits + 1 }
    in
    case Remote.toMaybe model.session of
        Nothing ->
            ( model, Cmd.none )

        Just user ->
            case model.route of
                Route.Dashboard ->
                    if List.member "report.read" user.permissions then
                        PageDashboard.enter model.dashboard
                            |> (\( page, cmd ) -> ( { model | dashboard = page }, Cmd.map DashboardMsg cmd ))

                    else
                        ( model, Cmd.none )

                Route.Orders ->
                    if user.role == "driver" || not (List.member "order.read" user.permissions) then
                        ( model, Cmd.none )

                    else
                        ordersStep model (Lists.enter (Kinds.orders (Settings.zone model.settings) model.now) (place model Route.Orders) model.orders)

                Route.OrderShow id ->
                    openOrder id model

                Route.DeliveryNote id ->
                    openOrder id model

                Route.OrderNew ->
                    openForm PageOrderForm.Create model

                Route.OrderEdit id ->
                    openForm (PageOrderForm.Edit id) model

                Route.OrderDuplicate id ->
                    openForm (PageOrderForm.Duplicate id) model

                Route.Exceptions ->
                    exceptionsEnter user model Nothing

                Route.ExceptionShow id ->
                    exceptionsEnter user model (Just id)

                Route.MyRoute ->
                    enterDriver model

                Route.MyStop _ ->
                    enterDriver model

                Route.MyCheck ->
                    enterDriver model

                Route.MyCloseOut ->
                    enterDriver model

                Route.RouteCloseOut _ ->
                    enterDriver model

                Route.RouteCheck _ ->
                    enterDriver model

                _ ->
                    enterScreens user model |> Maybe.withDefault (enterOther user model)


{-| The routes list, a route and its run sheet, for a person who may read routes.
-}
enterOther : User -> Model -> ( Model, Cmd Msg )
enterOther user model =
    let
        -- a driver reads the own route and its run sheet, never the day of a depot
        allowed =
            case ( user.role, model.route ) of
                ( "driver", Route.RouteShow _ ) ->
                    True

                ( "driver", Route.RunSheet _ ) ->
                    True

                ( role, _ ) ->
                    role /= "driver"
    in
    if allowed && List.member (Route.key model.route) [ "routes", "plan", "dispatch" ] && List.member "route.read" user.permissions then
        routesStep model (RoutePages.enter (routesEnv model) model.route model.routes)

    else
        ( model, Cmd.none )



-- EXCEPTIONS


canSeeExceptions : User -> Bool
canSeeExceptions user =
    user.role /= "driver" && List.member "exception.read" user.permissions


exceptionsEnter : User -> Model -> Maybe Int -> ( Model, Cmd Msg )
exceptionsEnter user model chosen =
    if canSeeExceptions user then
        PageExceptions.enter (context model) (Route.key model.from == "exceptions") chosen model.exceptions
            |> Tuple.mapBoth (\page -> { model | exceptions = page }) (Cmd.map ExceptionsMsg)

    else
        ( model, Cmd.none )



-- ORDER


enterDriver : Model -> ( Model, Cmd Msg )
enterDriver model =
    DriverPages.enter (Types.seedOf model) model.route model.driver |> Tuple.mapBoth (\driver -> { model | driver = driver, guard = LeaveGuard.setDirty () False model.guard }) (Cmd.map DriverMsg)


{-| Every visit to an order starts its page afresh: the old page's dialog and toasts are gone,
and the page asks the server for the order.
-}
openOrder : Int -> Model -> ( Model, Cmd Msg )
openOrder id model =
    PageOrder.open (context model) (Types.seedOf model) model.flash id
        |> Tuple.mapBoth (\shown -> { model | order = Just shown, flash = Nothing }) (Cmd.map OrderMsg)


{-| Every visit to the form starts it afresh; nothing is dirty until the person types.
-}
openForm : PageOrderForm.Mode -> Model -> ( Model, Cmd Msg )
openForm mode model =
    let
        ( page, cmd ) =
            PageOrderForm.init (Types.seedOf model) mode
    in
    ( { model | orderForm = Just page, guard = LeaveGuard.setDirty () False model.guard }, Cmd.map OrderFormMsg cmd )



-- LISTS


routesStep : Model -> ( RoutePages.Model, Cmd RoutePages.Msg, Lists.Out ) -> ( Model, Cmd Msg )
routesStep model ( page, cmd, out ) =
    -- the sequence editor's unsaved draft is guarded like the order form's
    landList out { model | routes = page, guard = LeaveGuard.setDirty () (RoutePages.dirty model.route page) model.guard } (Cmd.map RoutesMsg cmd)


ordersStep : Model -> ( Lists.Page Order, Cmd (Lists.Msg Order), Lists.Out ) -> ( Model, Cmd Msg )
ordersStep model ( page, cmd, out ) =
    landList out { model | orders = page } (Cmd.map OrdersMsg cmd)
