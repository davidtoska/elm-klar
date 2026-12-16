module RoutePages exposing (Env, Model, Msg, dirty, enter, init, overlays, print, reload, relocalise, shortcutAttribute, subscriptions, update, view)

{-| The route screens as Main sees them (plan screens 12 and 13 and the run sheet): the routes
list, the route page and the sequence editor (screen 11), with the state they keep. Main holds one `Model`, hands it an `Env` and
takes back what a list asks of it (`Lists.Out`): the query to remember, an address to write, or a
failure that ends the session.
-}

import Api
import Api.Routes as Routes
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes
import Json.Decode as D
import Kinds
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Lists
import Page.Dispatch as PageDispatch
import Page.Dispatch.Types as DispatchTypes
import Page.NoAccess as PageNoAccess
import Page.NotFound as PageNotFound
import Page.Plan as PagePlan
import Page.Plan.Types as PlanTypes
import Page.Print.RunSheet as RunSheet
import Page.Print.RunSheets as RunSheets
import Page.Route as PageRoute
import Page.Routes as PageRoutes
import Page.Sequence as PageSequence
import Page.Sequence.View as SequenceView
import Route exposing (Route)
import Time


type alias Model =
    { list : Lists.Page Routes.Row
    , page : Maybe PageRoute.Model
    , sequence : Maybe PageSequence.Model
    , plan : Maybe PlanTypes.Model
    , dispatch : Maybe DispatchTypes.Model
    , sheets : Remote (List Routes.Detail)
    , visits : Int
    , ui : Maybe String
    }


type Msg
    = ListMsg (Lists.Msg Routes.Row)
    | PageMsg PageRoute.Msg
    | SequenceMsg PageSequence.Msg
    | PlanMsg PlanTypes.Msg
    | DispatchMsg DispatchTypes.Msg
    | SheetsGot (Result Api.Failure (List Routes.Detail))


{-| What the screens need from Main: the zone and clock, a seed for idempotency keys and where the
list's address stands.
-}
type alias Env =
    { zone : Time.Zone, now : Time.Posix, seed : String, place : Lists.Place, depotIds : List Int, ui : String }


init : Model
init =
    { list = Lists.init (Kinds.routes Time.utc (Time.millisToPosix 0)), page = Nothing, sequence = Nothing, plan = Nothing, dispatch = Nothing, sheets = Remote.NotAsked, visits = 0, ui = Nothing }


{-| A language switch: the pages that hold fixed-string titles build them again.
-}
relocalise : Context -> Model -> Model
relocalise ctx model =
    { model | dispatch = Maybe.map (PageDispatch.relocalise ctx) model.dispatch }


{-| The message of the page's own Refresh button, for the address now shown.
-}
reload : Route -> Msg
reload route =
    case route of
        Route.Routes ->
            ListMsg Lists.Refresh

        Route.RouteSequence _ ->
            SequenceMsg PageSequence.reload

        Route.Plan _ _ ->
            PlanMsg PagePlan.reload

        Route.Dispatch _ _ ->
            DispatchMsg PageDispatch.reload

        _ ->
            PageMsg PageRoute.reload


unchanged : Env -> Lists.Out
unchanged env =
    { query = env.place.query, address = Nothing, expired = Nothing }


{-| The address was opened: the list takes its query from it, a route page starts afresh.
-}
enter : Env -> Route -> Model -> ( Model, Cmd Msg, Lists.Out )
enter env route model =
    case route of
        Route.Routes ->
            let
                ( list, cmd, out ) =
                    Lists.enter (Kinds.routes env.zone env.now) env.place model.list
            in
            ( { model | list = list }, Cmd.map ListMsg cmd, out )

        Route.RouteShow id ->
            open env id model

        Route.RunSheet id ->
            open env id model

        Route.Plan date depot ->
            let
                ( plan, cmd ) =
                    PagePlan.init { seed = env.seed ++ "-" ++ String.fromInt model.visits, zone = env.zone, now = env.now, depotIds = env.depotIds, ui = Maybe.withDefault env.ui model.ui } date depot
            in
            ( { model | plan = Just plan, visits = model.visits + 1 }, Cmd.map PlanMsg cmd, unchanged env )

        Route.Dispatch date depot ->
            let
                ( dispatch, cmd ) =
                    PageDispatch.init { seed = env.seed ++ "-" ++ String.fromInt model.visits, zone = env.zone, now = env.now, depotIds = env.depotIds } date depot
            in
            ( { model | dispatch = Just dispatch, visits = model.visits + 1 }, Cmd.map DispatchMsg cmd, unchanged env )

        Route.PlanSheets date depot ->
            ( { model | sheets = Remote.Loading }
            , Cmd.map SheetsGot (Api.get ("/api/plan/" ++ date ++ "/run-sheets?depot=" ++ String.fromInt depot) (D.field "routes" (D.list Routes.decoder)) identity)
            , unchanged env
            )

        Route.RouteSequence id ->
            let
                ( sequence, cmd ) =
                    PageSequence.init (env.seed ++ "-" ++ String.fromInt model.visits) id
            in
            ( { model | sequence = Just sequence, visits = model.visits + 1 }, Cmd.map SequenceMsg cmd, unchanged env )

        _ ->
            ( model, Cmd.none, unchanged env )


open : Env -> Int -> Model -> ( Model, Cmd Msg, Lists.Out )
open env id model =
    let
        ( page, cmd ) =
            PageRoute.init (env.seed ++ "-" ++ String.fromInt model.visits) id
    in
    ( { model | page = Just page, visits = model.visits + 1 }, Cmd.map PageMsg cmd, unchanged env )


update : Env -> Context -> Msg -> Model -> ( Model, Cmd Msg, Lists.Out )
update env ctx msg model =
    case msg of
        ListMsg inner ->
            let
                ( list, cmd, out ) =
                    Lists.update (Kinds.routes env.zone env.now) env.place inner model.list
            in
            ( { model | list = list }, Cmd.map ListMsg cmd, out )

        PageMsg inner ->
            case model.page of
                Just page ->
                    let
                        ( next, cmd ) =
                            PageRoute.update ctx inner page

                        out =
                            unchanged env
                    in
                    ( { model | page = Just next }, Cmd.map PageMsg cmd, { out | expired = PageRoute.failure inner } )

                Nothing ->
                    ( model, Cmd.none, unchanged env )

        PlanMsg inner ->
            case model.plan of
                Just plan ->
                    let
                        ( next, cmd, address ) =
                            PagePlan.update ctx inner plan

                        out =
                            unchanged env
                    in
                    ( { model | plan = Just next, ui = Just (PagePlan.savedUi next) }, Cmd.map PlanMsg cmd, { out | expired = PagePlan.failure inner, address = address } )

                Nothing ->
                    ( model, Cmd.none, unchanged env )

        DispatchMsg inner ->
            case model.dispatch of
                Just dispatch ->
                    let
                        ( next, cmd, address ) =
                            PageDispatch.update ctx inner dispatch

                        out =
                            unchanged env
                    in
                    ( { model | dispatch = Just next }, Cmd.map DispatchMsg cmd, { out | expired = PageDispatch.failure inner, address = address } )

                Nothing ->
                    ( model, Cmd.none, unchanged env )

        SheetsGot result ->
            let
                out =
                    unchanged env
            in
            ( { model | sheets = Remote.settle model.sheets (Result.mapError Api.failureProblem result) }
            , Cmd.none
            , { out | expired = failureOf result }
            )

        SequenceMsg inner ->
            case model.sequence of
                Just sequence ->
                    let
                        ( next, cmd ) =
                            PageSequence.update ctx inner sequence

                        out =
                            unchanged env
                    in
                    ( { model | sequence = Just next }, Cmd.map SequenceMsg cmd, { out | expired = PageSequence.failure inner } )

                Nothing ->
                    ( model, Cmd.none, unchanged env )


{-| The sequence editor holds changes that are not saved (Main's leave guard asks first).
-}
dirty : Route -> Model -> Bool
dirty route model =
    case ( route, model.sequence ) of
        ( Route.RouteSequence _, Just sequence ) ->
            PageSequence.dirty sequence

        _ ->
            False


view : Context -> List String -> Route -> Model -> Html Msg
view ctx permissions route model =
    case ( route, model.page ) of
        ( Route.Routes, _ ) ->
            PageRoutes.view
                { context = ctx
                , page = model.list
                , toMsg = ListMsg
                , canExport = List.member "export.csv" permissions
                }

        ( Route.RouteShow _, Just page ) ->
            PageRoute.view ctx permissions page |> Html.map PageMsg

        ( Route.Plan _ _, _ ) ->
            case model.plan of
                Just plan ->
                    PagePlan.view ctx permissions plan |> Html.map PlanMsg

                Nothing ->
                    PageNotFound.view ctx

        ( Route.Dispatch _ _, _ ) ->
            case model.dispatch of
                Just dispatch ->
                    PageDispatch.view ctx permissions dispatch |> Html.map DispatchMsg

                Nothing ->
                    PageNotFound.view ctx

        ( Route.RouteSequence _, _ ) ->
            case ( List.member "route.plan" permissions, model.sequence ) of
                ( False, _ ) ->
                    PageNoAccess.view ctx (Route.title ctx.locale route)

                ( True, Just sequence ) ->
                    SequenceView.view ctx permissions sequence |> Html.map SequenceMsg

                ( True, Nothing ) ->
                    PageNotFound.view ctx

        _ ->
            PageNotFound.view ctx


overlays : Context -> Route -> Model -> List (Overlay.Overlay Msg)
overlays ctx route model =
    case ( route, model.page ) of
        ( Route.RouteShow _, Just page ) ->
            List.map (Overlay.map PageMsg) (PageRoute.overlays ctx page)

        ( Route.Plan _ _, _ ) ->
            model.plan |> Maybe.map (PagePlan.overlays ctx >> List.map (Overlay.map PlanMsg)) |> Maybe.withDefault []

        ( Route.Dispatch _ _, _ ) ->
            model.dispatch |> Maybe.map (PageDispatch.overlays ctx >> List.map (Overlay.map DispatchMsg)) |> Maybe.withDefault []

        ( Route.RouteSequence _, _ ) ->
            model.sequence |> Maybe.map (PageSequence.overlays ctx >> List.map (Overlay.map SequenceMsg)) |> Maybe.withDefault []

        _ ->
            []


{-| The run sheet documents: no shell. Main gives them the print and retry messages.
-}
print : Context -> Route -> { onPrint : msg, onRetry : msg } -> Model -> Html msg
print ctx route config model =
    case route of
        Route.PlanSheets _ _ ->
            RunSheets.view ctx { sheets = model.sheets, onPrint = config.onPrint, onRetry = config.onRetry }

        _ ->
            printOne ctx config model


failureOf : Result Api.Failure a -> Maybe Api.Failure
failureOf result =
    case result of
        Err f ->
            Just f

        Ok _ ->
            Nothing


printOne : Context -> { onPrint : msg, onRetry : msg } -> Model -> Html msg
printOne ctx config model =
    RunSheet.view ctx
        { detail = Maybe.map PageRoute.loaded model.page |> Maybe.withDefault Remote.Loading
        , onPrint = config.onPrint
        , onRetry = config.onRetry
        }


{-| The keys of the page shown, for the shell.
-}
shortcutAttribute : Route -> Model -> Maybe (Html.Attribute Msg)
shortcutAttribute route model =
    case ( route, model.plan ) of
        ( Route.Plan _ _, Just plan ) ->
            Just (Html.Attributes.map PlanMsg (PagePlan.shortcutAttribute plan))

        _ ->
            Nothing


subscriptions : Route -> Model -> Sub Msg
subscriptions route model =
    case ( route, model.plan ) of
        ( Route.Plan _ _, Just plan ) ->
            Sub.map PlanMsg (PagePlan.subscription plan)

        _ ->
            Sub.none
