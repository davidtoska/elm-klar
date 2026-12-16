module DriverPages exposing (Model, Msg, enter, failure, init, reload, subscriptions, update, view)

{-| The driver's screens as Main sees them (plan screen 27): the run sheet at `/my-route` and one
stop at `/my-route/stops/:id`. Both read the same answer of `GET /api/my/route`, so a stop that is
recorded on its page is already recorded on the sheet. Main holds one `Model` and takes back an
address to go to when a stop is recorded.
-}

import Api exposing (Failure)
import Api.Driver as Driver exposing (Sheet)
import Context exposing (Context)
import Copy.Driver as Words
import Html exposing (Html)
import Json.Decode as D
import Klar.Alert as Alert
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Theme as Theme
import Page.MyRoute as MyRoute
import Page.MyStop as MyStop
import Page.NotFound as NotFound
import Route exposing (Route)


type alias Model =
    { sheet : Remote (Maybe Sheet)
    , stop : Maybe MyStop.Model
    , open : Maybe Int
    , flash : Maybe String
    , visits : Int
    }


type Msg
    = Got (Result Failure (Maybe Sheet))
    | StopMsg MyStop.Msg
    | Reload


init : Model
init =
    { sheet = Remote.NotAsked, stop = Nothing, open = Nothing, flash = Nothing, visits = 0 }


load : Cmd Msg
load =
    Api.get "/api/my/route" (D.map Just Driver.sheetDecoder) Got


{-| The address was opened: the run sheet is read afresh, and a stop page starts with the stop as it is.
-}
enter : Route -> Model -> ( Model, Cmd Msg )
enter route model =
    let
        open =
            case route of
                Route.MyStop id ->
                    Just id

                _ ->
                    Nothing
    in
    ( { model | sheet = Remote.refresh model.sheet, open = open, stop = Nothing, visits = model.visits + 1, flash = keepFlash route model.flash }, load )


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
            ( openStop seed { model | sheet = Remote.Loaded answer }, Cmd.none, Nothing )

        Got (Err f) ->
            if f.status == 404 then
                ( { model | sheet = Remote.Loaded Nothing }, Cmd.none, Nothing )

            else
                ( { model | sheet = Remote.settle model.sheet (Err (Api.failureProblem f)) }, Cmd.none, Nothing )

        Reload ->
            ( { model | sheet = Remote.refresh model.sheet }, load, Nothing )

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


view : Context -> Route -> Model -> Html Msg
view ctx route model =
    case route of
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
                    , Just (MyRoute.view ctx { sheet = model.sheet, onReload = Reload })
                    ]
                )
