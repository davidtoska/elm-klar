module Page.Review exposing (Model, Msg, init, isDirty, overlays, update, view)

{-| The four review screens behind one page of `Pages`: the list (18), the cycle (19) with
its form, and a review form (20). One module keeps `Pages` small.
-}

import Context exposing (Context, Out)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Page.Calibration
import Page.ReviewCycle
import Page.ReviewCycleForm
import Page.ReviewForm
import Page.Reviews
import Route exposing (Route)


type Model
    = List Page.Reviews.Model
    | Cycle Page.ReviewCycle.Model
    | CycleForm Page.ReviewCycleForm.Model
    | Form Page.ReviewForm.Model
    | Calibrate Page.Calibration.Model


type Msg
    = ListMsg Page.Reviews.Msg
    | CycleMsg Page.ReviewCycle.Msg
    | CycleFormMsg Page.ReviewCycleForm.Msg
    | FormMsg Page.ReviewForm.Msg
    | CalibrateMsg Page.Calibration.Msg


init : Context -> Route -> ( Model, Cmd Msg )
init ctx route =
    case route of
        Route.ReviewCycle id ->
            wrap Cycle CycleMsg (Page.ReviewCycle.init ctx id)

        Route.ReviewCycleNew ->
            wrap CycleForm CycleFormMsg (Page.ReviewCycleForm.init ctx Nothing)

        Route.ReviewCycleEdit id ->
            wrap CycleForm CycleFormMsg (Page.ReviewCycleForm.init ctx (Just id))

        Route.Calibration id ->
            wrap Calibrate CalibrateMsg (Page.Calibration.init ctx id)

        Route.ReviewForm id ->
            wrap Form FormMsg (Page.ReviewForm.init ctx id)

        _ ->
            wrap List ListMsg (Page.Reviews.init ctx)


wrap : (a -> Model) -> (b -> Msg) -> ( a, Cmd b ) -> ( Model, Cmd Msg )
wrap toModel toMsg ( model, cmd ) =
    ( toModel model, Cmd.map toMsg cmd )


step : (a -> Model) -> (b -> Msg) -> ( a, Cmd b, List Out ) -> ( Model, Cmd Msg, List Out )
step toModel toMsg ( model, cmd, outs ) =
    ( toModel model, Cmd.map toMsg cmd, outs )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case ( msg, model ) of
        ( ListMsg inner, List m ) ->
            step List ListMsg (Page.Reviews.update ctx inner m)

        ( CycleMsg inner, Cycle m ) ->
            step Cycle CycleMsg (Page.ReviewCycle.update ctx inner m)

        ( CycleFormMsg inner, CycleForm m ) ->
            step CycleForm CycleFormMsg (Page.ReviewCycleForm.update ctx inner m)

        ( FormMsg inner, Form m ) ->
            step Form FormMsg (Page.ReviewForm.update ctx inner m)

        ( CalibrateMsg inner, Calibrate m ) ->
            step Calibrate CalibrateMsg (Page.Calibration.update ctx inner m)

        _ ->
            ( model, Cmd.none, [] )


view : Context -> Model -> Html Msg
view ctx model =
    case model of
        List m ->
            Html.map ListMsg (Page.Reviews.view ctx m)

        Cycle m ->
            Html.map CycleMsg (Page.ReviewCycle.view ctx m)

        CycleForm m ->
            Html.map CycleFormMsg (Page.ReviewCycleForm.view ctx m)

        Form m ->
            Html.map FormMsg (Page.ReviewForm.view ctx m)

        Calibrate m ->
            Html.map CalibrateMsg (Page.Calibration.view ctx m)


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    case model of
        List m ->
            List.map (Overlay.map ListMsg) (Page.Reviews.overlays ctx m)

        Cycle m ->
            List.map (Overlay.map CycleMsg) (Page.ReviewCycle.overlays ctx m)

        _ ->
            []


{-| Unsaved work, for the leave guard.
-}
isDirty : Model -> Bool
isDirty model =
    case model of
        CycleForm m ->
            Page.ReviewCycleForm.isDirty m

        Form m ->
            Page.ReviewForm.isDirty m

        Calibrate m ->
            Page.Calibration.isDirty m

        _ ->
            False
