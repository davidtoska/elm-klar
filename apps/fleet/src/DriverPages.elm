module DriverPages exposing (Model, Msg, enter, failure, init, reload, subscriptions, update, view)

{-| The driver's screens as Main sees them (plan screen 27): the run sheet at `/my-route` and one
stop at `/my-route/stops/:id`, with the vehicle check and the close-out before and after. All read the same answer of `GET /api/my/route`, so a stop that is
recorded on its page is already recorded on the sheet. Main holds one `Model` and takes back an
address to go to when a stop is recorded.
-}

import Api exposing (Failure)
import Api.Driver as Driver exposing (Sheet)
import Api.Routes as Routes
import Context exposing (Context)
import Copy.CloseOut as CloseOutWords
import Copy.Driver as Words
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Theme as Theme
import Page.CloseOut as CloseOut
import Page.MyCheck as MyCheck
import Page.MyRoute as MyRoute
import Page.MyStop as MyStop
import Page.NotFound as NotFound
import Route exposing (Route)
import Ui


type alias Model =
    { sheet : Remote (Maybe Sheet)
    , stop : Maybe MyStop.Model
    , open : Maybe Int
    , flash : Maybe String
    , visits : Int
    , seed : String
    , route : Route
    , check : Maybe MyCheck.Model
    , closeOut : Maybe CloseOut.Model
    , moving : Bool
    , problem : Maybe Failure
    , attempt : Ui.Attempt
    , moves : Int
    }


type Msg
    = Got (Result Failure (Maybe Sheet))
    | StopMsg MyStop.Msg
    | Reload
    | CheckMsg MyCheck.Msg
    | CloseOutMsg CloseOut.Msg
    | Move String
    | Moved String (Result Failure ())


init : Model
init =
    { sheet = Remote.NotAsked, stop = Nothing, open = Nothing, flash = Nothing, visits = 0, seed = "", route = Route.MyRoute, check = Nothing, closeOut = Nothing, moving = False, problem = Nothing, attempt = Nothing, moves = 0 }


load : Cmd Msg
load =
    Api.get "/api/my/route" (D.map Just Driver.sheetDecoder) Got


{-| The address was opened: the run sheet is read afresh, and a stop page starts with the stop as it is.
-}
enter : String -> Route -> Model -> ( Model, Cmd Msg )
enter seed route before =
    let
        model =
            { before | seed = seed, route = route, problem = Nothing, check = Nothing, closeOut = Nothing }

        open =
            case route of
                Route.MyStop id ->
                    Just id

                _ ->
                    Nothing
    in
    case route of
        Route.MyCheck ->
            openCheck Nothing model

        Route.RouteCheck id ->
            openCheck (Just id) model

        Route.RouteCloseOut id ->
            openCloseOut id model

        _ ->
            ( { model | sheet = Remote.refresh model.sheet, open = open, stop = Nothing, visits = model.visits + 1, flash = keepFlash route model.flash }, load )


openCheck : Maybe Int -> Model -> ( Model, Cmd Msg )
openCheck id model =
    MyCheck.enter model.seed id |> Tuple.mapBoth (\page -> { model | check = Just page, flash = Nothing }) (Cmd.map CheckMsg)


openCloseOut : Int -> Model -> ( Model, Cmd Msg )
openCloseOut id model =
    CloseOut.enter model.seed id |> Tuple.mapBoth (\page -> { model | closeOut = Just page, flash = Nothing }) (Cmd.map CloseOutMsg)


keepFlash : Route -> Maybe String -> Maybe String
keepFlash route flash =
    if route == Route.MyRoute then
        flash

    else
        Nothing


reload : Msg
reload =
    Reload


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got (Err f) ->
            Just f

        StopMsg inner ->
            MyStop.failure inner

        CheckMsg inner ->
            MyCheck.failure inner

        CloseOutMsg inner ->
            CloseOut.failure inner

        Moved _ (Err f) ->
            Just f

        _ ->
            Nothing


subscriptions : Model -> Sub Msg
subscriptions model =
    case model.stop of
        Just stop ->
            Sub.map StopMsg (MyStop.subscriptions stop)

        Nothing ->
            Sub.none


{-| The third part is an address to go to (after a recorded stop), with the text to show there.
-}
update : String -> Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update seed ctx msg model =
    case msg of
        Got (Ok answer) ->
            let
                opened =
                    openStop seed { model | sheet = Remote.Loaded answer }
            in
            case ( model.route, model.closeOut, answer ) of
                ( Route.MyCloseOut, Nothing, Just sheet ) ->
                    openCloseOut sheet.route.id opened |> (\( next, cmd ) -> ( next, cmd, Nothing ))

                _ ->
                    ( opened, Cmd.none, Nothing )

        Got (Err f) ->
            if f.status == 404 then
                ( { model | sheet = Remote.Loaded Nothing }, Cmd.none, Nothing )

            else
                ( { model | sheet = Remote.settle model.sheet (Err (Api.failureProblem f)) }, Cmd.none, Nothing )

        Reload ->
            ( { model | sheet = Remote.refresh model.sheet }, load, Nothing )

        CheckMsg inner ->
            case model.check of
                Just page ->
                    let
                        ( next, cmd ) =
                            MyCheck.update inner page
                    in
                    case MyCheck.saved inner of
                        Just state ->
                            ( { model | check = Just next, flash = Just (CloseOutWords.checkSaved ctx.locale state) }, Cmd.map CheckMsg cmd, Just (.href (backOf ctx model.route)) )

                        Nothing ->
                            ( { model | check = Just next }, Cmd.map CheckMsg cmd, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        CloseOutMsg inner ->
            case model.closeOut of
                Just page ->
                    let
                        ( next, cmd ) =
                            CloseOut.update inner page
                    in
                    ( { model
                        | closeOut = Just next
                        , flash =
                            if CloseOut.finished inner then
                                Just (CloseOutWords.moved ctx.locale "completed")

                            else
                                model.flash
                      }
                    , Cmd.map CloseOutMsg cmd
                    , if CloseOut.finished inner then
                        Just (.href (backOf ctx model.route))

                      else
                        Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Move to ->
            case ( model.moving, Remote.toMaybe model.sheet |> Maybe.andThen identity ) of
                ( False, Just sheet ) ->
                    let
                        payload =
                            Routes.statusBody to sheet.route.version

                        ( key, attempt ) =
                            Ui.attemptKey (model.seed ++ "-move-" ++ String.fromInt model.moves) model.attempt (E.encode 0 payload)
                    in
                    ( { model | moving = True, problem = Nothing, flash = Nothing, attempt = attempt, moves = model.moves + 1 }
                    , Api.send "POST" ("/api/routes/" ++ String.fromInt sheet.route.id ++ "/status") (Just key) (Just payload) (D.succeed ()) (Moved to)
                    , Nothing
                    )

                _ ->
                    ( model, Cmd.none, Nothing )

        Moved to (Ok ()) ->
            ( { model | moving = False, attempt = Nothing, sheet = Remote.refresh model.sheet, flash = Just (CloseOutWords.moved ctx.locale to) }, load, Nothing )

        Moved _ (Err f) ->
            ( { model | moving = False, problem = Just f, attempt = Ui.attemptAnswered (Just f) model.attempt, sheet = Remote.refresh model.sheet }, load, Nothing )

        StopMsg inner ->
            case model.stop of
                Just page ->
                    let
                        ( next, cmd ) =
                            MyStop.update ctx inner page

                        synced =
                            { model | stop = Just next, sheet = Remote.settle model.sheet (Ok (Maybe.map (Driver.replaceStop (MyStop.stop next)) (Remote.toMaybe model.sheet |> Maybe.andThen identity))) }
                    in
                    case MyStop.recorded inner of
                        Just done ->
                            ( { synced | flash = Just (Words.recorded ctx.locale done.orderNumber done.status) }, Cmd.map StopMsg cmd, Just (Route.toPath Route.MyRoute) )

                        Nothing ->
                            ( synced, Cmd.map StopMsg cmd, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )


{-| Once the sheet is here, the stop page that was asked for gets its state from the stop on it.
-}
openStop : String -> Model -> Model
openStop seed model =
    case ( model.open, model.stop, Remote.toMaybe model.sheet |> Maybe.andThen identity ) of
        ( Just id, Nothing, Just sheet ) ->
            case List.filter (\s -> s.id == id) sheet.stops of
                found :: _ ->
                    { model | stop = Just (MyStop.init (seed ++ "-" ++ String.fromInt model.visits) found) }

                [] ->
                    model

        _ ->
            model


{-| Where the close-out was opened from: the run sheet or the route page.
-}
backOf : Context -> Route -> { href : String, label : String }
backOf ctx route =
    case route of
        Route.RouteCheck id ->
            { href = Route.toPath (Route.RouteShow id), label = CloseOutWords.word ctx.locale "backToRoute" }

        Route.RouteCloseOut id ->
            { href = Route.toPath (Route.RouteShow id), label = CloseOutWords.word ctx.locale "backToRoute" }

        _ ->
            { href = "/my-route", label = Words.word ctx.locale "back" }


checkView : Context -> Route -> Model -> Html Msg
checkView ctx route model =
    case model.check of
        Just page ->
            MyCheck.view ctx (backOf ctx route) page |> Html.map CheckMsg

        Nothing ->
            NotFound.view ctx


{-| The close-out once the route is known; before that, the run sheet's own waiting and failure.
-}
closeOutView : Context -> Route -> Model -> Html Msg
closeOutView ctx route model =
    case ( model.closeOut, model.sheet ) of
        ( Just page, _ ) ->
            CloseOut.view ctx (backOf ctx route) page |> Html.map CloseOutMsg

        ( Nothing, Remote.Loaded Nothing ) ->
            NotFound.view ctx

        _ ->
            Layout.stack [ Layout.gap 4 ]
                (PageHeader.view [ PageHeader.title (CloseOutWords.word ctx.locale "closeOut"), PageHeader.backLink (backOf ctx route) ]
                    :: RemoteView.view [ RemoteView.id "close-out-route", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.sheet (\_ -> [])
                )


view : Context -> Route -> Model -> Html Msg
view ctx route model =
    case route of
        Route.MyCheck ->
            checkView ctx route model

        Route.RouteCheck _ ->
            checkView ctx route model

        Route.MyCloseOut ->
            closeOutView ctx route model

        Route.RouteCloseOut _ ->
            closeOutView ctx route model

        Route.MyStop _ ->
            case ( Remote.toMaybe model.sheet |> Maybe.andThen identity, model.stop ) of
                ( Just sheet, Just stop ) ->
                    MyStop.view ctx (sheet.route.status == "out") stop |> Html.map StopMsg

                ( Just _, Nothing ) ->
                    NotFound.view ctx

                _ ->
                    Layout.stack [ Layout.gap 4 ]
                        (PageHeader.view [ PageHeader.title (Words.myRoute ctx.locale), PageHeader.backLink { href = "/my-route", label = Words.word ctx.locale "back" } ]
                            :: RemoteView.view [ RemoteView.id "my-stop", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.sheet (\_ -> [])
                        )

        _ ->
            Layout.stack [ Layout.gap 4 ]
                (List.filterMap identity
                    [ Maybe.map (\text -> Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "stop-flash", Alert.settings ctx.settings ] text) model.flash
                    , Just (MyRoute.view ctx { sheet = model.sheet, onReload = Reload, onMove = Move, moving = model.moving, problem = model.problem })
                    ]
                )
