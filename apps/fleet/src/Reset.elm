module Reset exposing (expireFailure, expireOnMaybe, forgetLists)

{-| What Main does when the server ends a session or the person changes: nothing the last user
loaded stays.
-}

import Api exposing (Failure)
import DriverPages
import Kinds
import Klar.Remote as Remote
import Lists
import Live
import Notices
import Page.Dashboard as PageDashboard
import Page.Exceptions as PageExceptions
import RoutePages
import Time
import Types exposing (Model)


expireOnMaybe : Maybe Failure -> Model -> Model
expireOnMaybe failure model =
    Maybe.map (\f -> expireFailure f model) failure |> Maybe.withDefault model


expireFailure : Failure -> Model -> Model
expireFailure failure model =
    if failure.status == 401 then
        { model | session = Remote.Failed (Api.failureProblem failure), signInFailure = Just failure }

    else
        model


{-| Sign-out and the demo switch start from empty lists.
-}
forgetLists : Model -> Model
forgetLists model =
    { model
        | dashboard = PageDashboard.init
        , orders = Lists.init (Kinds.orders Time.utc model.now)
        , vehicles = Lists.init Kinds.vehicles
        , routes = RoutePages.init
        , exceptions = PageExceptions.init model.seed
        , exceptionCount = Nothing
        , driver = DriverPages.init
        , order = Nothing
        , orderForm = Nothing
        , flash = Nothing
        , live = Live.init
        , notices = Notices.init
    }
