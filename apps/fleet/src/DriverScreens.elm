module DriverScreens exposing (Env, Model, Msg, Step, dirty, enter, init, isOfRoute, overlays, refresh, update, view)

{-| The driver screens as Main sees them (plan screens 17-19): the list, one driver and the form.
Main holds one `Model`, hands it an `Env` and takes back a `Step`, as for the customer screens.
(`DriverPages` is the run sheet of a person who drives.)
-}

import Api.Drivers as Drivers
import Context exposing (Context)
import Copy.Drivers as Words
import Html exposing (Html)
import Kinds
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Lists
import Page.Driver as Driver
import Page.DriverForm as DriverForm
import Page.Drivers as DriversList
import Page.NotFound as NotFound
import Page.Schedule as Schedule
import Page.Schedule.State as ScheduleState
import Route exposing (Route)


type alias Model =
    { list : Lists.Page Drivers.Row
    , detail : Maybe Driver.Model
    , form : Maybe DriverForm.Model
    , schedule : Maybe ScheduleState.Model
    , flash : Maybe String
    , opens : Int
    }


type Msg
    = ListMsg (Lists.Msg Drivers.Row)
    | DetailMsg Driver.Msg
    | FormMsg DriverForm.Msg
    | ScheduleMsg ScheduleState.Msg


{-| The page asks again (a live message named drivers, absences or shifts).
-}
refresh : Route -> Msg
refresh route =
    case route of
        Route.Schedule ->
            ScheduleMsg Schedule.reload

        Route.Drivers ->
            ListMsg Lists.Refresh

        _ ->
            DetailMsg Driver.reload


type alias Env =
    { seed : String, place : Lists.Place, context : Context }


type alias Step =
    { model : Model, cmd : Cmd Msg, out : Lists.Out, go : Maybe String, expired : Maybe Remote.Problem }


init : Model
init =
    { list = Lists.init Kinds.drivers, detail = Nothing, form = Nothing, schedule = Nothing, flash = Nothing, opens = 0 }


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
        Route.DriverShow _ ->
            of_ Driver.dirty model.detail

        Route.Schedule ->
            of_ Schedule.dirty model.schedule

        Route.DriverNew ->
            of_ DriverForm.dirty model.form

        Route.DriverEdit _ ->
            of_ DriverForm.dirty model.form

        _ ->
            False


enter : Env -> Route -> Model -> Step
enter env route model =
    case route of
        Route.Drivers ->
            let
                ( list, cmd, out ) =
                    Lists.enter Kinds.drivers env.place model.list
            in
            { model = { model | list = list }, cmd = Cmd.map ListMsg cmd, out = out, go = Nothing, expired = Nothing }

        Route.DriverShow id ->
            let
                ( page, cmd ) =
                    Driver.open (opened env model) model.flash id
            in
            idle env { model | detail = Just page, flash = Nothing, opens = model.opens + 1 } (Cmd.map DetailMsg cmd)

        Route.Schedule ->
            let
                ( page, cmd ) =
                    Schedule.enter env.context (opened env model)
            in
            idle env { model | schedule = Just page, opens = model.opens + 1 } (Cmd.map ScheduleMsg cmd)

        Route.DriverNew ->
            openForm env DriverForm.Create model

        Route.DriverEdit id ->
            openForm env (DriverForm.Edit id) model

        _ ->
            idle env model Cmd.none


{-| A key seed that is new at every visit: a retry of the same write keeps its key, a new visit never reuses one.
-}
opened : Env -> Model -> String
opened env model =
    env.seed ++ "-d" ++ String.fromInt model.opens


openForm : Env -> DriverForm.Mode -> Model -> Step
openForm env mode model =
    let
        ( page, cmd ) =
            DriverForm.init (opened env model) mode
    in
    idle env { model | form = Just page, opens = model.opens + 1 } (Cmd.map FormMsg cmd)


update : Env -> Context -> Msg -> Model -> Step
update env ctx msg model =
    case msg of
        ListMsg inner ->
            let
                ( list, cmd, out ) =
                    Lists.update Kinds.drivers env.place inner model.list
            in
            { model = { model | list = list }, cmd = Cmd.map ListMsg cmd, out = out, go = Nothing, expired = Nothing }

        DetailMsg inner ->
            case model.detail of
                Just page ->
                    let
                        ( next, cmd ) =
                            Driver.update ctx inner page

                        step =
                            idle env { model | detail = Just next } (Cmd.map DetailMsg cmd)
                    in
                    { step | expired = Driver.failure inner }

                Nothing ->
                    idle env model Cmd.none

        ScheduleMsg inner ->
            case model.schedule of
                Just page ->
                    let
                        ( next, cmd ) =
                            Schedule.update ctx inner page

                        step =
                            idle env { model | schedule = Just next } (Cmd.map ScheduleMsg cmd)
                    in
                    { step | expired = Schedule.failure inner }

                Nothing ->
                    idle env model Cmd.none

        FormMsg inner ->
            case model.form of
                Just page ->
                    let
                        ( next, cmd ) =
                            DriverForm.update ctx inner page

                        step =
                            idle env { model | form = Just next } (Cmd.map FormMsg cmd)

                        saved =
                            DriverForm.saved inner
                    in
                    { step
                        | expired = DriverForm.failure inner
                        , go = Maybe.map (\d -> "/drivers/" ++ String.fromInt d.row.id) saved
                        , model =
                            case saved of
                                Just d ->
                                    { model
                                        | form = Just next
                                        , flash =
                                            Just
                                                (if d.row.version == 1 then
                                                    Words.created ctx.locale d.row.name

                                                 else
                                                    Words.saved ctx.locale d.row.name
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
        ( Route.Schedule, _ ) ->
            Maybe.map (Schedule.overlays ctx >> List.map (Overlay.map ScheduleMsg)) model.schedule |> Maybe.withDefault []

        ( Route.DriverShow _, Just page ) ->
            List.map (Overlay.map DetailMsg) (Driver.overlays ctx page)

        _ ->
            []


view : Context -> List String -> Route -> Model -> Html Msg
view ctx permissions route model =
    case ( route, model.detail, model.form ) of
        ( Route.Schedule, _, _ ) ->
            Maybe.map (\page -> Schedule.view ctx permissions page |> Html.map ScheduleMsg) model.schedule |> Maybe.withDefault (NotFound.view ctx)

        ( Route.DriverShow _, Just page, _ ) ->
            Driver.view ctx permissions page |> Html.map DetailMsg

        ( Route.DriverNew, _, Just page ) ->
            DriverForm.view ctx page |> Html.map FormMsg

        ( Route.DriverEdit _, _, Just page ) ->
            DriverForm.view ctx page |> Html.map FormMsg

        ( Route.Drivers, _, _ ) ->
            DriversList.view
                { context = ctx
                , page = model.list
                , toMsg = ListMsg
                , canWrite = List.member "driver.write" permissions
                , canExport = List.member "export.csv" permissions
                }

        _ ->
            NotFound.view ctx
