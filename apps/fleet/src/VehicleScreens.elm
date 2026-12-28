module VehicleScreens exposing (Env, Model, Msg, Step, dirty, enter, init, isOfRoute, overlays, update, view)

{-| The vehicle screens as Main sees them (plan screens 20-22): the list, one vehicle and the form.
Main holds one `Model`, hands it an `Env` and takes back a `Step`, as for the driver screens.
-}

import Api.Vehicles as Vehicles
import Context exposing (Context)
import Copy.Vehicles as Words
import Html exposing (Html)
import Kinds
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Lists
import Page.NotFound as NotFound
import Page.Vehicle as Vehicle
import Page.VehicleForm as VehicleForm
import Page.Vehicles as VehiclesList
import Route exposing (Route)


type alias Model =
    { list : Lists.Page Vehicles.Row
    , detail : Maybe Vehicle.Model
    , form : Maybe VehicleForm.Model
    , flash : Maybe String
    , opens : Int
    }


type Msg
    = ListMsg (Lists.Msg Vehicles.Row)
    | DetailMsg Vehicle.Msg
    | FormMsg VehicleForm.Msg


type alias Env =
    { seed : String, place : Lists.Place }


type alias Step =
    { model : Model, cmd : Cmd Msg, out : Lists.Out, go : Maybe String, expired : Maybe Remote.Problem }


init : Model
init =
    { list = Lists.init Kinds.vehicles, detail = Nothing, form = Nothing, flash = Nothing, opens = 0 }


idle : Env -> Model -> Cmd Msg -> Step
idle env model cmd =
    { model = model, cmd = cmd, out = { query = env.place.query, address = Nothing, expired = Nothing }, go = Nothing, expired = Nothing }


dirty : Route -> Model -> Bool
dirty route model =
    let
        of_ isDirty =
            Maybe.map isDirty >> Maybe.withDefault False
    in
    case route of
        Route.VehicleShow _ ->
            of_ Vehicle.dirty model.detail

        Route.VehicleNew ->
            of_ VehicleForm.dirty model.form

        Route.VehicleEdit _ ->
            of_ VehicleForm.dirty model.form

        _ ->
            False


enter : Env -> Route -> Model -> Step
enter env route model =
    case route of
        Route.Vehicles ->
            let
                ( list, cmd, out ) =
                    Lists.enter Kinds.vehicles env.place model.list
            in
            { model = { model | list = list }, cmd = Cmd.map ListMsg cmd, out = out, go = Nothing, expired = Nothing }

        Route.VehicleShow id ->
            let
                ( page, cmd ) =
                    Vehicle.open (opened env model) model.flash id
            in
            idle env { model | detail = Just page, flash = Nothing, opens = model.opens + 1 } (Cmd.map DetailMsg cmd)

        Route.VehicleNew ->
            openForm env VehicleForm.Create model

        Route.VehicleEdit id ->
            openForm env (VehicleForm.Edit id) model

        _ ->
            idle env model Cmd.none


{-| A key seed that is new at every visit: a retry of the same write keeps its key, a new visit never reuses one.
-}
opened : Env -> Model -> String
opened env model =
    env.seed ++ "-v" ++ String.fromInt model.opens


openForm : Env -> VehicleForm.Mode -> Model -> Step
openForm env mode model =
    let
        ( page, cmd ) =
            VehicleForm.init (opened env model) mode
    in
    idle env { model | form = Just page, opens = model.opens + 1 } (Cmd.map FormMsg cmd)


update : Env -> Context -> Msg -> Model -> Step
update env ctx msg model =
    case msg of
        ListMsg inner ->
            let
                ( list, cmd, out ) =
                    Lists.update Kinds.vehicles env.place inner model.list
            in
            { model = { model | list = list }, cmd = Cmd.map ListMsg cmd, out = out, go = Nothing, expired = Nothing }

        DetailMsg inner ->
            case model.detail of
                Just page ->
                    let
                        ( next, cmd ) =
                            Vehicle.update ctx inner page

                        step =
                            idle env { model | detail = Just next } (Cmd.map DetailMsg cmd)
                    in
                    { step | expired = Vehicle.failure inner }

                Nothing ->
                    idle env model Cmd.none

        FormMsg inner ->
            case model.form of
                Just page ->
                    let
                        ( next, cmd ) =
                            VehicleForm.update ctx inner page

                        step =
                            idle env { model | form = Just next } (Cmd.map FormMsg cmd)

                        saved =
                            VehicleForm.saved inner
                    in
                    { step
                        | expired = VehicleForm.failure inner
                        , go = Maybe.map (\d -> "/vehicles/" ++ String.fromInt d.row.id) saved
                        , model =
                            case saved of
                                Just d ->
                                    { model
                                        | form = Just next
                                        , flash =
                                            Just
                                                (if d.row.version == 1 then
                                                    Words.created ctx.locale d.row.plate

                                                 else
                                                    Words.saved ctx.locale d.row.plate
                                                )
                                    }

                                Nothing ->
                                    step.model
                    }

                Nothing ->
                    idle env model Cmd.none


{-| Whether a message belongs to the page of one route: every visit opens a new one.
-}
isOfRoute : Msg -> Bool
isOfRoute msg =
    case msg of
        ListMsg _ ->
            False

        _ ->
            True


overlays : Context -> Route -> Model -> List (Overlay.Overlay Msg)
overlays ctx route model =
    case ( route, model.detail ) of
        ( Route.VehicleShow _, Just page ) ->
            List.map (Overlay.map DetailMsg) (Vehicle.overlays ctx page)

        _ ->
            []


view : Context -> List String -> Route -> Model -> Html Msg
view ctx permissions route model =
    case ( route, model.detail, model.form ) of
        ( Route.VehicleShow _, Just page, _ ) ->
            Vehicle.view ctx permissions page |> Html.map DetailMsg

        ( Route.VehicleNew, _, Just page ) ->
            VehicleForm.view ctx page |> Html.map FormMsg

        ( Route.VehicleEdit _, _, Just page ) ->
            VehicleForm.view ctx page |> Html.map FormMsg

        ( Route.Vehicles, _, _ ) ->
            VehiclesList.view
                { context = ctx
                , page = model.list
                , toMsg = ListMsg
                , canWrite = List.member "vehicle.write" permissions
                , canExport = List.member "export.csv" permissions
                }

        _ ->
            NotFound.view ctx
