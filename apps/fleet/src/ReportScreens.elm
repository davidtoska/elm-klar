module ReportScreens exposing (Model, Msg, Step, enter, init, update, view)

{-| The three report screens as Main sees them (plan screens 25, 26 and 30). Main holds one `Model`
and takes back a `Step`: the page's command, an address to go to (a control that changed the
query writes a new address; entering it reads the query again) and a failure that may end the session.
-}

import Context exposing (Context)
import Html exposing (Html)
import Klar.Remote as Remote
import Page.NotFound as NotFound
import Page.ReportFailures as Failures
import Page.ReportOnTime as OnTime
import Page.ReportUtilisation as Utilisation
import Route exposing (Route)


type alias Model =
    { onTime : OnTime.Model
    , failures : Failures.Model
    , utilisation : Utilisation.Model
    }


type Msg
    = OnTimeMsg OnTime.Msg
    | FailuresMsg Failures.Msg
    | UtilisationMsg Utilisation.Msg


type alias Step =
    { model : Model, cmd : Cmd Msg, go : Maybe String, expired : Maybe Remote.Problem }


init : Model
init =
    { onTime = OnTime.init, failures = Failures.init, utilisation = Utilisation.init }


enter : Context -> String -> Route -> Model -> Step
enter ctx query route model =
    case route of
        Route.ReportOnTime ->
            let
                step =
                    OnTime.open ctx query model.onTime
            in
            { model = { model | onTime = step.model }, cmd = Cmd.map OnTimeMsg step.cmd, go = Nothing, expired = Nothing }

        Route.ReportFailures ->
            let
                step =
                    Failures.open ctx query model.failures
            in
            { model = { model | failures = step.model }, cmd = Cmd.map FailuresMsg step.cmd, go = Nothing, expired = Nothing }

        Route.ReportUtilisation ->
            let
                step =
                    Utilisation.open ctx query model.utilisation
            in
            { model = { model | utilisation = step.model }, cmd = Cmd.map UtilisationMsg step.cmd, go = Nothing, expired = Nothing }

        _ ->
            { model = model, cmd = Cmd.none, go = Nothing, expired = Nothing }


update : Msg -> Model -> Step
update msg model =
    case msg of
        OnTimeMsg inner ->
            let
                step =
                    OnTime.update inner model.onTime
            in
            { model = { model | onTime = step.model }, cmd = Cmd.map OnTimeMsg step.cmd, go = step.go, expired = step.expired }

        FailuresMsg inner ->
            let
                step =
                    Failures.update inner model.failures
            in
            { model = { model | failures = step.model }, cmd = Cmd.map FailuresMsg step.cmd, go = step.go, expired = step.expired }

        UtilisationMsg inner ->
            let
                step =
                    Utilisation.update inner model.utilisation
            in
            { model = { model | utilisation = step.model }, cmd = Cmd.map UtilisationMsg step.cmd, go = step.go, expired = step.expired }


view : Context -> Route -> Model -> Html Msg
view ctx route model =
    case route of
        Route.ReportOnTime ->
            OnTime.view ctx model.onTime |> Html.map OnTimeMsg

        Route.ReportFailures ->
            Failures.view ctx model.failures |> Html.map FailuresMsg

        Route.ReportUtilisation ->
            Utilisation.view ctx model.utilisation |> Html.map UtilisationMsg

        _ ->
            NotFound.view ctx
