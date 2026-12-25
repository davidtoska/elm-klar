module LiveRefresh exposing (loadCount, step)

{-| What a live update does to the open page (COMMON 1.17). The feed names kinds of record; a
page whose kind is named refreshes with its own Reload message, which keeps the old rows,
the open drawer or dialog and the draft on screen until the new data arrives. Pages that hold
a draft (the sequence editor, the order form) and the driver's run sheet are not refreshed.
-}

import Api
import Api.Exceptions as ApiExceptions
import CustomerPages
import Klar.Remote as Remote
import Lists
import Live
import Notices
import Page.Dashboard as PageDashboard
import Page.Exceptions as PageExceptions
import Page.Order as PageOrder
import Route exposing (Route)
import RoutePages
import Types exposing (Model, Msg(..))


loadCount : Cmd Msg
loadCount =
    Api.get "/api/exceptions?status=open,acknowledged&depot=mine&pageSize=1" ApiExceptions.pageDecoder GotCount


{-| One message of the feed: the new model, what to send, and the page's own refresh to run.
-}
step : Live.Msg -> Model -> ( Model, Cmd Msg, Maybe Msg )
step inner model =
    let
        ( live, cmd, out ) =
            Live.update inner model.live

        next =
            case out.failure of
                Just failure ->
                    { model | live = live, session = Remote.Failed (Api.failureProblem failure), signInFailure = Just failure }

                Nothing ->
                    { model | live = live }
    in
    ( next
    , Cmd.batch
        [ Cmd.map LiveMsg cmd
        , if List.member "notification" out.entities then
            Cmd.map NoticesMsg (Tuple.second (Notices.load model.notices))

          else
            Cmd.none
        , -- a recorded stop opens and closes exceptions
          if List.member "exception" out.entities || List.member "stop" out.entities then
            loadCount

          else
            Cmd.none
        ]
    , refresh model.route out.entities
    )


refresh : Route -> List String -> Maybe Msg
refresh route entities =
    let
        named kinds =
            List.any (\kind -> List.member kind entities) kinds
    in
    case route of
        Route.Dashboard ->
            only (named [ "order", "route", "stop", "exception" ]) (DashboardMsg PageDashboard.refresh)

        Route.Orders ->
            only (named [ "order", "stop" ]) (OrdersMsg Lists.Refresh)

        Route.Customers ->
            only (named [ "customer" ]) (CustomersMsg CustomerPages.refreshList)

        Route.CustomerShow _ ->
            only (named [ "customer", "order" ]) (CustomersMsg CustomerPages.reloadDetail)

        Route.OrderShow _ ->
            only (named [ "order", "stop", "exception" ]) (OrderMsg PageOrder.reload)

        Route.Exceptions ->
            only (named [ "exception", "stop" ]) (ExceptionsMsg PageExceptions.reload)

        Route.ExceptionShow _ ->
            only (named [ "exception", "stop" ]) (ExceptionsMsg PageExceptions.reload)

        Route.Routes ->
            only (named [ "route" ]) (RoutesMsg (RoutePages.reload route))

        Route.RouteShow _ ->
            only (named [ "route", "stop", "order" ]) (RoutesMsg (RoutePages.reload route))

        Route.Plan _ _ ->
            only (named [ "route", "order" ]) (RoutesMsg (RoutePages.reload route))

        Route.Dispatch _ _ ->
            only (named [ "route", "order" ]) (RoutesMsg (RoutePages.reload route))

        _ ->
            Nothing


only : Bool -> Msg -> Maybe Msg
only condition msg =
    if condition then
        Just msg

    else
        Nothing
