module Pages exposing (Msg, Page, isDirty, none, open, update, urlChanged, view)

{-| The pages that keep a model: which one is shown, its messages, and the step from a route to a
page. Main keeps the session, the shell and the guard; this module keeps it under its size limit
(plan S4: Main under 600 lines).
-}

import Context exposing (Context, Out)
import Html exposing (Html)
import Klar.Form as Form
import Klar.Overlay as Overlay exposing (Overlay)
import Page.Service as Service
import Page.ServiceForm as ServiceForm
import Page.Services as Services
import Route exposing (Route)


type Page
    = NoPage
    | ServicesPage Services.Model
    | ServicePage Service.Model
    | FormPage ServiceForm.Model


type Msg
    = ServicesMsg Services.Msg
    | ServiceMsg Service.Msg
    | FormMsg ServiceForm.Msg


type alias Step =
    ( Page, Cmd Msg, List Out )


none : Page
none =
    NoPage


step : (a -> Page) -> (b -> Msg) -> ( a, Cmd b, List Out ) -> Step
step wrap toMsg ( page, cmd, outs ) =
    ( wrap page, Cmd.map toMsg cmd, outs )


{-| The page of a route; `NoPage` for a route whose screen keeps no model (settings, not found).
-}
open : Context -> Route -> String -> Step
open ctx route query =
    case route of
        Route.Services ->
            Services.init ctx query |> step ServicesPage ServicesMsg

        Route.Service key ->
            Service.init ctx key query |> step ServicePage ServiceMsg

        Route.ServiceNew ->
            ServiceForm.init ctx Nothing |> step FormPage FormMsg

        Route.ServiceEdit key ->
            ServiceForm.init ctx (Just key) |> step FormPage FormMsg

        _ ->
            ( NoPage, Cmd.none, [] )


{-| A new address for the page that is shown (its query), or `Nothing` when the route needs a new page.
-}
urlChanged : Context -> Route -> String -> Page -> Maybe Step
urlChanged ctx route query page =
    case ( page, route ) of
        ( ServicesPage model, Route.Services ) ->
            Just (Services.urlChanged ctx query model |> step ServicesPage ServicesMsg)

        ( ServicePage model, Route.Service key ) ->
            if key == model.key then
                Just ( ServicePage (Service.urlChanged query model), Cmd.none, [] )

            else
                Nothing

        _ ->
            Nothing


update : Context -> Msg -> Page -> Step
update ctx msg page =
    case ( msg, page ) of
        ( ServicesMsg inner, ServicesPage model ) ->
            Services.update ctx inner model |> step ServicesPage ServicesMsg

        ( ServiceMsg inner, ServicePage model ) ->
            Service.update ctx inner model |> step ServicePage ServiceMsg

        ( FormMsg inner, FormPage model ) ->
            ServiceForm.update ctx inner model |> step FormPage FormMsg

        _ ->
            ( page, Cmd.none, [] )


{-| Unsaved work on the page, for the leave guard.
-}
isDirty : Page -> Bool
isDirty page =
    case page of
        FormPage model ->
            Form.isDirty model.form

        _ ->
            False


mapParts : (a -> Msg) -> { header : Html a, body : Html a, overlays : List (Overlay a) } -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
mapParts toMsg parts =
    { header = Html.map toMsg parts.header, body = Html.map toMsg parts.body, overlays = List.map (Overlay.map toMsg) parts.overlays }


view : Context -> Page -> Maybe { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx page =
    case page of
        ServicesPage model ->
            Just (mapParts ServicesMsg (Services.view ctx model))

        ServicePage model ->
            Just (mapParts ServiceMsg (Service.view ctx model))

        FormPage model ->
            Just (mapParts FormMsg (ServiceForm.view ctx model))

        NoPage ->
            Nothing
