module WorkOrderScreens exposing (Env, Model, Msg, Step, dirty, enter, init, overlays, update, view)

{-| The work order screens as Main sees them (plan screen 24): one order and its form. Main holds
one `Model`, hands it an `Env` and takes back a `Step`, as for the vehicle screens. The Work
orders tab lives on the maintenance screen.
-}

import Context exposing (Context)
import Copy.WorkOrders as Words
import Html exposing (Html)
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Page.NotFound as NotFound
import Page.WorkOrder as WorkOrder
import Page.WorkOrderForm as WorkOrderForm
import Route exposing (Route)
import Url


type alias Model =
    { detail : Maybe WorkOrder.Model
    , form : Maybe WorkOrderForm.Model
    , flash : Maybe String
    , opens : Int
    }


type Msg
    = DetailMsg WorkOrder.Msg
    | FormMsg WorkOrderForm.Msg


type alias Env =
    { seed : String, query : String }


type alias Step =
    { model : Model, cmd : Cmd Msg, go : Maybe String, expired : Maybe Remote.Problem }


init : Model
init =
    { detail = Nothing, form = Nothing, flash = Nothing, opens = 0 }


idle : Model -> Cmd Msg -> Step
idle model cmd =
    { model = model, cmd = cmd, go = Nothing, expired = Nothing }


dirty : Route -> Model -> Bool
dirty route model =
    let
        of_ isDirty =
            Maybe.map isDirty >> Maybe.withDefault False
    in
    case route of
        Route.WorkOrderShow _ ->
            of_ WorkOrder.dirty model.detail

        Route.WorkOrderNew ->
            of_ WorkOrderForm.dirty model.form

        Route.WorkOrderEdit _ ->
            of_ WorkOrderForm.dirty model.form

        _ ->
            False


opened : Env -> Model -> String
opened env model =
    env.seed ++ "-wo" ++ String.fromInt model.opens


{-| The vehicle, plan and title "Book workshop" puts in the address: /work-orders/new?vehicle=3&plan=5&title=Service.
-}
prefillOf : String -> WorkOrderForm.Prefill
prefillOf query =
    let
        pairs =
            String.split "&" query
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ k, v ] ->
                                Just ( k, v )

                            _ ->
                                Nothing
                    )

        find key =
            List.filter (\( k, _ ) -> k == key) pairs |> List.head |> Maybe.map Tuple.second
    in
    { vehicle = find "vehicle" |> Maybe.andThen String.toInt
    , plan = find "plan" |> Maybe.andThen String.toInt
    , title = find "title" |> Maybe.andThen Url.percentDecode |> Maybe.withDefault ""
    }


enter : Env -> Route -> Model -> Step
enter env route model =
    case route of
        Route.WorkOrderShow id ->
            let
                ( page, cmd ) =
                    WorkOrder.open (opened env model) model.flash id
            in
            idle { model | detail = Just page, flash = Nothing, opens = model.opens + 1 } (Cmd.map DetailMsg cmd)

        Route.WorkOrderNew ->
            openForm env (WorkOrderForm.Create (prefillOf env.query)) model

        Route.WorkOrderEdit id ->
            openForm env (WorkOrderForm.Edit id) model

        _ ->
            idle model Cmd.none


openForm : Env -> WorkOrderForm.Mode -> Model -> Step
openForm env mode model =
    let
        ( page, cmd ) =
            WorkOrderForm.init (opened env model) mode
    in
    idle { model | form = Just page, opens = model.opens + 1 } (Cmd.map FormMsg cmd)


overlays : Context -> Route -> Model -> List (Overlay.Overlay Msg)
overlays ctx route model =
    case ( route, model.detail ) of
        ( Route.WorkOrderShow _, Just page ) ->
            List.map (Overlay.map DetailMsg) (WorkOrder.overlays ctx page)

        _ ->
            []


update : Env -> Context -> Msg -> Model -> Step
update _ ctx msg model =
    case msg of
        DetailMsg inner ->
            case model.detail of
                Just page ->
                    let
                        ( next, cmd ) =
                            WorkOrder.update ctx inner page

                        step =
                            idle { model | detail = Just next } (Cmd.map DetailMsg cmd)
                    in
                    { step | expired = WorkOrder.failure inner }

                Nothing ->
                    idle model Cmd.none

        FormMsg inner ->
            case model.form of
                Just page ->
                    let
                        ( next, cmd ) =
                            WorkOrderForm.update ctx inner page

                        step =
                            idle { model | form = Just next } (Cmd.map FormMsg cmd)

                        saved =
                            WorkOrderForm.saved inner
                    in
                    { step
                        | expired = WorkOrderForm.failure inner
                        , go = Maybe.map (\d -> "/work-orders/" ++ String.fromInt d.row.id) saved
                        , model =
                            case saved of
                                Just d ->
                                    { model
                                        | form = Just next
                                        , flash =
                                            Just
                                                (if d.row.version == 1 then
                                                    Words.created ctx.locale d.row.number

                                                 else
                                                    Words.saved ctx.locale d.row.number
                                                )
                                    }

                                Nothing ->
                                    step.model
                    }

                Nothing ->
                    idle model Cmd.none


view : Context -> List String -> Route -> Model -> Html Msg
view ctx permissions route model =
    case ( route, model.detail, model.form ) of
        ( Route.WorkOrderShow _, Just page, _ ) ->
            WorkOrder.view ctx permissions page |> Html.map DetailMsg

        ( Route.WorkOrderNew, _, Just page ) ->
            WorkOrderForm.view ctx page |> Html.map FormMsg

        ( Route.WorkOrderEdit _, _, Just page ) ->
            WorkOrderForm.view ctx page |> Html.map FormMsg

        _ ->
            NotFound.view ctx
