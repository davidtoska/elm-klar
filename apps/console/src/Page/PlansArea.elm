module Page.PlansArea exposing (Model, Msg, discard, enter, init, isDirty, overlays, update, view)

{-| The two plan screens behind one door, so that `Pages` stays small: the price list
(`/plans`) and the usage of one organisation (`/tenants/{id}/usage`), each with its own model.
-}

import Context exposing (Context, Out)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Page.PlanEdit
import Page.Plans
import Page.Usage
import Route exposing (Route)


type alias Model =
    { plans : Page.Plans.Model
    , usage : Page.Usage.Model
    , edit : Page.PlanEdit.Model
    }


type Msg
    = PlansMsg Page.Plans.Msg
    | UsageMsg Page.Usage.Msg
    | EditMsg Page.PlanEdit.Msg


init : Model
init =
    { plans = Page.Plans.init, usage = Page.Usage.init, edit = Page.PlanEdit.init }


enter : Context -> Route -> Model -> ( Model, Cmd Msg, List Out )
enter context route model =
    case route of
        Route.TenantUsage tenant ->
            let
                ( next, cmd, out ) =
                    Page.Usage.enter context tenant model.usage
            in
            ( { model | usage = next }, Cmd.map UsageMsg cmd, out )

        Route.PlanEdit id ->
            let
                ( next, cmd, out ) =
                    Page.PlanEdit.enter context id model.edit
            in
            ( { model | edit = next }, Cmd.map EditMsg cmd, out )

        _ ->
            let
                ( next, cmd, out ) =
                    Page.Plans.enter context model.plans
            in
            ( { model | plans = next }, Cmd.map PlansMsg cmd, out )


isDirty : Model -> Bool
isDirty model =
    Page.PlanEdit.isDirty model.edit


discard : Model -> Model
discard model =
    { model | edit = Page.PlanEdit.discard model.edit }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        PlansMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Plans.update context inner model.plans
            in
            ( { model | plans = next }, Cmd.map PlansMsg cmd, out )

        EditMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.PlanEdit.update context inner model.edit
            in
            ( { model | edit = next }, Cmd.map EditMsg cmd, out )

        UsageMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Usage.update context inner model.usage
            in
            ( { model | usage = next }, Cmd.map UsageMsg cmd, out )


view : Context -> Route -> Model -> { header : Html Msg, body : Html Msg }
view context route model =
    let
        wrap toMsg page =
            { header = Html.map toMsg page.header, body = Html.map toMsg page.body }
    in
    case route of
        Route.PlanEdit _ ->
            wrap EditMsg (Page.PlanEdit.view context model.edit)

        Route.TenantUsage _ ->
            wrap UsageMsg (Page.Usage.view context model.usage)

        _ ->
            wrap PlansMsg (Page.Plans.view context model.plans)


overlays : Context -> Route -> Model -> List (Overlay Msg)
overlays context route model =
    case route of
        Route.PlanEdit _ ->
            List.map (Overlay.map EditMsg) (Page.PlanEdit.overlays context model.edit)

        _ ->
            []
