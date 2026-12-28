module DriverPages exposing (Model, Msg, dirty, enter, failure, init, overlays, reload, subscriptions, update, view)

{-| The driver's screens as Main sees them (plan screen 27): the run sheet at `/my-route` and one
stop at `/my-route/stops/:id`, with the vehicle check and the close-out before and after. All read the same answer of `GET /api/my/route`, so a stop that is
recorded on its page is already recorded on the sheet. Main holds one `Model` and takes back an
address to go to when a stop is recorded.
-}

import Api
import Api.Driver as Driver exposing (Sheet, Stop)
import Api.Routes as Routes
import Context exposing (Context)
import Copy.CloseOut as CloseOutWords
import Copy.Driver as Words
import Copy.Problem as ProblemWords
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Layout as Layout
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Theme as Theme
import Outbox
import Page.CloseOut as CloseOut
import Page.MyCheck as MyCheck
import Page.MyRoute as MyRoute
import Page.MyStop as MyStop
import Page.NotFound as NotFound
import Route exposing (Route)
import Ui
import Ui.ReportProblem as ReportProblem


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
    , problem : Maybe Remote.Problem
    , keys : KlarApi.Keys
    , outbox : Outbox.Model
    , report : ReportProblem.Model
    , seeing : Bool
    , leaving : Bool

    -- what takes the focus when the run sheet has been read again: the button that was pressed is gone
    , focusNext : List String
    }


type Msg
    = Got (Result Remote.Problem (Maybe Sheet))
    | StopMsg MyStop.Msg
    | Reload
    | CheckMsg MyCheck.Msg
    | CloseOutMsg CloseOut.Msg
    | Move String
    | Moved String (KlarApi.Reply ())
    | OutboxMsg Outbox.Msg
    | SendNow
    | DismissRefused
    | ReportMsg ReportProblem.Msg
    | Seen
    | SeenAnswer (KlarApi.Reply ())


init : Model
init =
    { sheet = Remote.NotAsked, stop = Nothing, open = Nothing, flash = Nothing, visits = 0, seed = "", route = Route.MyRoute, check = Nothing, closeOut = Nothing, moving = False, problem = Nothing, keys = KlarApi.keys "", outbox = Outbox.init, report = ReportProblem.init "" "/api/my/route/problem", seeing = False, leaving = False, focusNext = [] }


{-| Whether the open page holds something the person typed that is not sent: the shell asks before
it is left. A page that was sent and is on its way to the next one holds nothing.
-}
dirty : Model -> Bool
dirty model =
    not model.leaving
        && (case model.route of
                Route.MyStop _ ->
                    Maybe.map MyStop.dirty model.stop |> Maybe.withDefault False

                Route.MyRoute ->
                    False

                _ ->
                    (Maybe.map MyCheck.dirty model.check |> Maybe.withDefault False)
                        || (Maybe.map CloseOut.dirty model.closeOut |> Maybe.withDefault False)
           )


load : Cmd Msg
load =
    Api.get "/api/my/route" (D.map Just Driver.sheetDecoder) Got


{-| The address was opened: the run sheet is read afresh, and a stop page starts with the stop as it is.
-}
enter : String -> Route -> Model -> ( Model, Cmd Msg )
enter seed route before =
    let
        model =
            { before | leaving = False, seed = seed, keys = KlarApi.keys (seed ++ "-driver"), route = route, problem = Nothing, check = Nothing, closeOut = Nothing, report = ReportProblem.init seed "/api/my/route/problem" }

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


failure : Msg -> Maybe Remote.Problem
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

        Moved _ reply ->
            Ui.errorOf (KlarApi.result reply)

        SeenAnswer reply ->
            Ui.errorOf (KlarApi.result reply)

        OutboxMsg inner ->
            Outbox.failure inner

        ReportMsg inner ->
            ReportProblem.failure inner

        _ ->
            Nothing


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Sub.map OutboxMsg (Outbox.subscriptions model.outbox)
        , case model.stop of
            Just stop ->
                Sub.map StopMsg (MyStop.subscriptions stop)

            Nothing ->
                Sub.none
        ]


{-| The third part is an address to go to (after a recorded stop), with the text to show there.
-}
update : String -> Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update seed ctx msg model =
    let
        ( next, cmd, go ) =
            step seed ctx msg model
    in
    ( { next | leaving = next.leaving || go /= Nothing }, cmd, go )


{-| The card of the run sheet that is there: the next stop, or what comes before and after the stops.
-}
sheetCards : List String
sheetCards =
    [ "next-stop", "before-route", "after-route" ]


{-| Of several ids the page shows one at most; an id that is not there is ignored.
-}
focusOn : List String -> Cmd Msg
focusOn ids =
    List.map (ReportProblem.focus >> Cmd.map ReportMsg) ids |> Cmd.batch


step : String -> Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe String )
step seed ctx msg model =
    case msg of
        Got (Ok answer) ->
            let
                ( outbox, resend ) =
                    Outbox.flush model.outbox

                sending =
                    Cmd.batch [ Cmd.map OutboxMsg resend, focusOn model.focusNext ]

                opened =
                    openStop seed { model | focusNext = [], outbox = outbox, sheet = Remote.Loaded (Maybe.map (Outbox.apply model.outbox) answer) }
            in
            case ( model.route, model.closeOut, answer ) of
                ( Route.MyCloseOut, Nothing, Just sheet ) ->
                    openCloseOut sheet.route.id opened |> (\( next, cmd ) -> ( next, Cmd.batch [ cmd, sending ], Nothing ))

                _ ->
                    ( opened, sending, Nothing )

        Got (Err f) ->
            if Remote.kind f == Remote.notFound then
                ( { model | sheet = Remote.Loaded Nothing }, Cmd.none, Nothing )

            else
                ( { model | sheet = Remote.settle model.sheet (Err f) }, Cmd.none, Nothing )

        Reload ->
            ( { model | sheet = Remote.refresh model.sheet }, load, Nothing )

        CheckMsg inner ->
            case model.check of
                Just page ->
                    let
                        ( next, cmd ) =
                            MyCheck.update ctx inner page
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
                            CloseOut.update ctx inner page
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
                        ( keys, cmd ) =
                            Api.write ctx.locale
                                { method = "POST"
                                , url = "/api/routes/" ++ String.fromInt sheet.route.id ++ "/status"
                                , body = Just (Routes.statusBody to sheet.route.version)
                                }
                                (D.succeed ())
                                (Moved to)
                                model.keys
                    in
                    ( { model | moving = True, problem = Nothing, flash = Nothing, keys = keys }, cmd, Nothing )

                _ ->
                    ( model, Cmd.none, Nothing )

        Moved to reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok () ) ->
                    ( { model | moving = False, keys = keys, sheet = Remote.refresh model.sheet, flash = Just (CloseOutWords.moved ctx.locale to), focusNext = [ "stop-flash" ] }, load, Nothing )

                ( keys, Err f ) ->
                    ( { model | moving = False, problem = Just f, keys = keys, sheet = Remote.refresh model.sheet }, load, Nothing )

        OutboxMsg inner ->
            let
                ( outbox, cmd, answered ) =
                    Outbox.update inner model.outbox

                next =
                    { model | outbox = outbox }
            in
            case answered of
                Just stop ->
                    ( { next | stop = Maybe.map (MyStop.sync stop) next.stop, sheet = replaceStop stop next.sheet, flash = Nothing }
                    , Cmd.batch
                        [ Cmd.map OutboxMsg cmd
                        , if Outbox.empty outbox then
                            load

                          else
                            Cmd.none
                        ]
                    , Nothing
                    )

                Nothing ->
                    ( next, Cmd.map OutboxMsg cmd, Nothing )

        SendNow ->
            -- "Send now" goes away when all is sent and the run sheet is read again
            Outbox.flush model.outbox |> (\( outbox, cmd ) -> ( { model | outbox = outbox, focusNext = sheetCards }, Cmd.map OutboxMsg cmd, Nothing ))

        DismissRefused ->
            ( { model | outbox = Outbox.dismiss model.outbox }, focusOn sheetCards, Nothing )

        ReportMsg inner ->
            let
                ( report, cmd ) =
                    ReportProblem.update ctx inner model.report
            in
            if ReportProblem.sent inner then
                ( { model | report = report, sheet = Remote.refresh model.sheet, flash = Nothing, focusNext = [ "problem-reported" ] }, Cmd.batch [ Cmd.map ReportMsg cmd, load ], Nothing )

            else
                ( { model | report = report }, Cmd.map ReportMsg cmd, Nothing )

        Seen ->
            case ( model.seeing, Remote.toMaybe model.sheet |> Maybe.andThen identity ) of
                ( False, Just sheet ) ->
                    let
                        ( keys, cmd ) =
                            -- seen is seen: a second time does no harm, and the version stays as it is
                            Api.writeAnew ctx.locale
                                { method = "POST", url = "/api/my/route/seen", body = Just (E.object [ ( "version", E.int sheet.route.version ) ]) }
                                (D.succeed ())
                                SeenAnswer
                                model.keys
                    in
                    ( { model | seeing = True, problem = Nothing, keys = keys }, cmd, Nothing )

                _ ->
                    ( model, Cmd.none, Nothing )

        SeenAnswer reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok () ) ->
                    ( { model | seeing = False, keys = keys, sheet = Remote.refresh model.sheet, focusNext = sheetCards }, load, Nothing )

                ( keys, Err f ) ->
                    ( { model
                        | seeing = False
                        , keys = keys
                        , problem =
                            if KlarApi.code f == "conflict" then
                                Nothing

                            else
                                Just f
                        , sheet = Remote.refresh model.sheet
                      }
                    , load
                    , Nothing
                    )

        StopMsg inner ->
            case model.stop of
                Just page ->
                    case MyStop.unsent inner page of
                        Just item ->
                            keepRecording ctx item page model

                        Nothing ->
                            stopStep ctx inner page model

                Nothing ->
                    ( model, Cmd.none, Nothing )


{-| A recording that met no network goes to the outbox: an arrival lets the driver go on with the
stop, an outcome leads back to the run sheet.
-}
keepRecording : Context -> { action : String, key : String, body : String } -> MyStop.Model -> Model -> ( Model, Cmd Msg, Maybe String )
keepRecording ctx item page model =
    let
        stop =
            MyStop.stop page

        kept =
            { model
                | outbox =
                    Outbox.add
                        { stopId = stop.id
                        , orderNumber = stop.orderNumber
                        , action = item.action
                        , key = item.key
                        , payload = D.decodeString D.value item.body |> Result.withDefault E.null
                        }
                        model.outbox
            }
    in
    if item.action == "arrive" then
        let
            ( next, cmd ) =
                MyStop.arriveHere ctx page
        in
        ( { kept | stop = Just next, sheet = replaceStop (MyStop.stop next) kept.sheet }, Cmd.map StopMsg cmd, Nothing )

    else
        ( { kept | flash = Nothing }, Cmd.none, Just (Route.toPath Route.MyRoute) )


replaceStop : Stop -> Remote (Maybe Sheet) -> Remote (Maybe Sheet)
replaceStop stop =
    Remote.map (Maybe.map (Driver.replaceStop stop))


stopStep : Context -> MyStop.Msg -> MyStop.Model -> Model -> ( Model, Cmd Msg, Maybe String )
stopStep ctx inner page model =
    let
        ( next, cmd ) =
            MyStop.update ctx inner page

        synced =
            { model | stop = Just next, sheet = Remote.settle model.sheet (Ok (Maybe.map (Driver.replaceStop (MyStop.stop next)) (Remote.toMaybe model.sheet |> Maybe.andThen identity))) }
    in
    case MyStop.recorded inner of
        Just done ->
            ( { synced | flash = Just (Words.recorded ctx.locale done.service done.orderNumber done.status) }, Cmd.map StopMsg cmd, Just (Route.toPath Route.MyRoute) )

        Nothing ->
            ( synced, Cmd.map StopMsg cmd, Nothing )


{-| Once the sheet is here, the stop page that was asked for gets its state from the stop on it.
-}
openStop : String -> Model -> Model
openStop seed model =
    case ( model.open, model.stop, Remote.toMaybe model.sheet |> Maybe.andThen identity ) of
        ( Just id, Nothing, Just sheet ) ->
            case List.filter (\s -> s.id == id) sheet.stops of
                found :: _ ->
                    { model
                        | stop =
                            Just
                                (MyStop.init (seed ++ "-" ++ String.fromInt model.visits) found
                                    |> (if Outbox.holds model.outbox id then
                                            MyStop.hold

                                        else
                                            identity
                                       )
                                )
                    }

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


overlays : Context -> Route -> Model -> List (Overlay.Overlay Msg)
overlays ctx route model =
    case ( route, model.stop ) of
        ( Route.MyStop _, Just stop ) ->
            List.map (Overlay.map StopMsg) (MyStop.overlays ctx stop)

        _ ->
            []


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
                    if List.any (\i -> i.stopId == (MyStop.stop stop).id) (Outbox.waiting model.outbox) then
                        Layout.stack [ Layout.gap 4 ]
                            [ PageHeader.view [ PageHeader.title (Words.stopTitle ctx.locale (MyStop.stop stop).seq), PageHeader.backLink { href = "/my-route", label = Words.word ctx.locale "back" } ]
                            , Alert.view [ Alert.tone Theme.Warning, Alert.id "stop-waiting", Alert.settings ctx.settings ] (ProblemWords.word ctx.locale "stopWaiting")
                            ]

                    else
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
                    , Just
                        (MyRoute.view ctx
                            { sheet = model.sheet
                            , onReload = Reload
                            , onMove = Move
                            , moving = model.moving
                            , problem = model.problem
                            , outbox = model.outbox
                            , onSendNow = SendNow
                            , onDismiss = DismissRefused
                            , onSeen = Seen
                            , seeing = model.seeing
                            , report = ReportProblem.view ctx model.report |> Html.map ReportMsg
                            }
                        )
                    ]
                )
