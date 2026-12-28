module Page.DeliveriesArea exposing (Model, Msg, enter, init, isDirty, overlays, reworded, update, view)

{-| The four delivery screens behind one door, so that `Pages` stays small: the log
(`/deliveries`), one delivery (`/deliveries/{id}` and `/tenants/{id}/deliveries/{did}`) and one
endpoint (`/tenants/{id}/webhooks/{eid}`), each with its own model.
-}

import Context exposing (Context, Out)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings exposing (Settings)
import Page.Deliveries
import Page.Delivery
import Page.Endpoint
import Page.Events
import Route exposing (Route)


type alias Model =
    { log : Page.Deliveries.Model
    , one : Page.Delivery.Model
    , endpoint : Page.Endpoint.Model
    , events : Page.Events.Model
    }


type Msg
    = LogMsg Page.Deliveries.Msg
    | OneMsg Page.Delivery.Msg
    | EndpointMsg Page.Endpoint.Msg
    | EventsMsg Page.Events.Msg


init : Model
init =
    { log = Page.Deliveries.init, one = Page.Delivery.init, endpoint = Page.Endpoint.init, events = Page.Events.init }


isDirty : Model -> Bool
isDirty model =
    Page.Endpoint.isDirty model.endpoint


enter : Context -> Route -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context route query model =
    case route of
        Route.Delivery id ->
            let
                ( next, cmd, out ) =
                    Page.Delivery.enter context Nothing id model.one
            in
            ( { model | one = next }, Cmd.map OneMsg cmd, out )

        Route.TenantDelivery tenant id ->
            let
                ( next, cmd, out ) =
                    Page.Delivery.enter context (Just tenant) id model.one
            in
            ( { model | one = next }, Cmd.map OneMsg cmd, out )

        Route.TenantEndpoint tenant endpoint ->
            let
                ( next, cmd, out ) =
                    Page.Endpoint.enter context tenant endpoint model.endpoint
            in
            ( { model | endpoint = next }, Cmd.map EndpointMsg cmd, out )

        Route.Events ->
            let
                ( next, cmd, out ) =
                    Page.Events.enter context query model.events
            in
            ( { model | events = next }, Cmd.map EventsMsg cmd, out )

        _ ->
            let
                ( next, cmd, out ) =
                    Page.Deliveries.enter context Page.Deliveries.Platform query model.log
            in
            ( { model | log = next }, Cmd.map LogMsg cmd, out )


{-| The language changed: the names of the log's fixed views follow it. An endpoint's log shows no views.
-}
reworded : Settings -> Model -> ( Model, Cmd Msg )
reworded settings model =
    Page.Deliveries.reworded settings model.log
        |> Tuple.mapBoth (\log -> { model | log = log }) (Cmd.map LogMsg)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        LogMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Deliveries.update context inner model.log
            in
            ( { model | log = next }, Cmd.map LogMsg cmd, out )

        OneMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Delivery.update context inner model.one
            in
            ( { model | one = next }, Cmd.map OneMsg cmd, out )

        EndpointMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Endpoint.update context inner model.endpoint
            in
            ( { model | endpoint = next }, Cmd.map EndpointMsg cmd, out )

        EventsMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Events.update context inner model.events
            in
            ( { model | events = next }, Cmd.map EventsMsg cmd, out )


view : Context -> Route -> Model -> { header : Html Msg, body : Html Msg }
view context route model =
    let
        wrap toMsg page =
            { header = Html.map toMsg page.header, body = Html.map toMsg page.body }
    in
    case route of
        Route.Delivery _ ->
            wrap OneMsg (Page.Delivery.view context model.one)

        Route.TenantDelivery _ _ ->
            wrap OneMsg (Page.Delivery.view context model.one)

        Route.TenantEndpoint _ _ ->
            wrap EndpointMsg (Page.Endpoint.view context model.endpoint)

        Route.Events ->
            wrap EventsMsg (Page.Events.view context model.events)

        _ ->
            wrap LogMsg (Page.Deliveries.view context model.log)


overlays : Context -> Route -> Model -> List (Overlay Msg)
overlays context route model =
    case route of
        Route.TenantEndpoint _ _ ->
            List.map (Overlay.map EndpointMsg) (Page.Endpoint.overlays context model.endpoint)

        Route.Events ->
            List.map (Overlay.map EventsMsg) (Page.Events.overlays context model.events)

        Route.Deliveries ->
            List.map (Overlay.map LogMsg) (Page.Deliveries.overlays context model.log)

        _ ->
            []
