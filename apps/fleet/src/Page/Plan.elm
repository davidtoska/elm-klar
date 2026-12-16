module Page.Plan exposing (Env, failure, init, overlays, reload, savedUi, shortcutAttribute, subscription, update, view)

{-| The day plan (screen 10): the routes of a day as cards with their two load bars and a stacked
chart of their minutes, the unplanned pool as a table with selection, "Build draft routes" and
"Publish all feasible" for the whole day, "New route", "Add selected to" a route (best position,
one call per order) and "Move stops" on a card (the dialog of F12). The date is in the address
(the links, the `[` and `]` keys, a `Calendar` popover with counts), the depot a select that is
remembered in the person's interface settings. A depot that is not the person's own is read-only.
-}

import Api exposing (Failure)
import Api.Routes as Routes
import Context exposing (Context)
import Copy.Plan as Words
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Toast as Toast
import Page.Plan.Cards as Cards
import Page.Plan.Types exposing (Day, Model, Msg(..), currentDepot, planPath, shiftDay)
import Page.Plan.View as View
import Time
import Ui
import Ui.DayControls as DayControls
import Ui.MoveStops as MoveStops
import Ui.NewRoute as NewRoute


{-| What Main knows: a seed for idempotency keys, the zone and clock, the depots the person may
change (none listed: all) and the interface text the server keeps for the person.
-}
type alias Env =
    { seed : String, zone : Time.Zone, now : Time.Posix, depotIds : List Int, ui : String }


init : Env -> String -> Maybe Int -> ( Model, Cmd Msg )
init env date depot =
    let
        seed =
            env.seed

        wanted =
            case depot of
                Just d ->
                    Just d

                Nothing ->
                    rememberedDepot env.ui

        ( controls, controlsCmd ) =
            DayControls.init env date wanted
    in
    ( { seed = seed
      , counter = 0
      , attempt = Nothing
      , date = date
      , wanted = wanted
      , depotIds = env.depotIds
      , ui = env.ui
      , controls = controls
      , newRoute = NewRoute.init seed
      , shortcuts = Shortcut.init
      , depots = Remote.Loading
      , depot = Select.init "plan-depot"
      , day = Remote.Loading
      , pool = Table.init "plan-pool"
      , target = Select.init "plan-target"
      , build = ConfirmDialog.init "plan-build-dialog"
      , publish = ConfirmDialog.init "plan-publish-dialog"
      , outcome = Nothing
      , failed = Nothing
      , toasts = Toast.init "plan-toasts"
      , move = MoveStops.init seed "plan-move"
      , queue = []
      , version = 0
      , busy = False
      }
    , Cmd.batch [ Api.get "/api/depots" Api.depotsDecoder GotDepots, loadDay date wanted, Cmd.map ControlsMsg controlsCmd ]
    )


loadDay : String -> Maybe Int -> Cmd Msg
loadDay date depot =
    Api.get ("/api/plan/" ++ date ++ (Maybe.map (\d -> "?depot=" ++ String.fromInt d) depot |> Maybe.withDefault ""))
        dayDecoder
        (GotDay (Maybe.withDefault 0 depot))


dayDecoder : D.Decoder Day
dayDecoder =
    D.map6 Day
        (D.field "depotId" D.int)
        (D.field "routes" (D.list Routes.rowDecoder))
        (D.field "unplanned" (D.list Api.orderDecoder))
        (D.field "unplannedTotal" D.int)
        (D.field "vehicles" (D.list NewRoute.crewDecoder))
        (D.field "drivers" (D.list NewRoute.crewDecoder))


reload : Msg
reload =
    Reload


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotDay _ (Err f) ->
            Just f

        GotDepots (Err f) ->
            Just f

        MoveMsg inner ->
            MoveStops.failure inner

        _ ->
            Nothing


refreshDay : Model -> ( Model, Cmd Msg )
refreshDay model =
    ( { model | day = Remote.refresh model.day }, loadDay model.date (currentDepot model) )


writeKey : Model -> String -> E.Value -> ( String, Model )
writeKey model name body =
    let
        fresh =
            model.seed ++ "-plan-" ++ name ++ "-" ++ String.fromInt model.counter

        ( key, attempt ) =
            Ui.attemptKey fresh model.attempt (E.encode 0 body)
    in
    ( key, { model | counter = model.counter + 1, attempt = attempt } )


depotBody : Model -> E.Value
depotBody model =
    E.object [ ( "depotId", E.int (currentDepot model |> Maybe.withDefault 0) ) ]


{-| The answer carries the address to go to, when a choice of the person changes the day or the depot.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update ctx msg model =
    case msg of
        ControlsMsg inner ->
            let
                ( controls, cmd, chosen ) =
                    DayControls.update inner model.controls
            in
            ( { model | controls = controls }, Cmd.map ControlsMsg cmd, Maybe.map (\day -> planPath day (currentDepot model)) chosen )

        Shift days ->
            ( model, Cmd.none, Just (planPath (shiftDay days model.date) (currentDepot model)) )

        ShortcutMsg inner ->
            let
                ( state, fired ) =
                    Shortcut.update shortcuts inner model.shortcuts
            in
            case fired of
                Just next ->
                    update ctx next { model | shortcuts = state }

                Nothing ->
                    ( { model | shortcuts = state }, Cmd.none, Nothing )

        OpenNewRoute ->
            let
                ( newRoute, cmd ) =
                    NewRoute.open "plan-new-route" model.newRoute
            in
            ( { model | newRoute = newRoute }, Cmd.map NewRouteMsg cmd, Nothing )

        NewRouteCancel ->
            let
                ( newRoute, cmd ) =
                    NewRoute.close model.newRoute
            in
            ( { model | newRoute = newRoute }, Cmd.map NewRouteMsg cmd, Nothing )

        NewRouteMsg inner ->
            let
                ( newRoute, cmd, created ) =
                    NewRoute.update { depot = currentDepot model |> Maybe.withDefault 0, date = model.date } inner model.newRoute

                next =
                    { model | newRoute = newRoute }
            in
            if created then
                let
                    ( refreshed, load ) =
                        refreshDay next
                in
                ( refreshed, Cmd.batch [ Cmd.map NewRouteMsg cmd, load ], Nothing )

            else
                ( next, Cmd.map NewRouteMsg cmd, Nothing )

        SavedUi (Ok text) ->
            ( { model | ui = text }, Cmd.none, Nothing )

        SavedUi (Err _) ->
            ( model, Cmd.none, Nothing )

        DepotMsg _ ->
            let
                ( next, cmd ) =
                    step ctx msg model
            in
            case ( Select.value next.depot, Select.value model.depot /= Select.value next.depot ) of
                ( Just depot, True ) ->
                    let
                        ( saved, saveCmd ) =
                            saveDepot depot next
                    in
                    ( saved, Cmd.batch [ cmd, saveCmd ], Just (planPath model.date (Just depot)) )

                _ ->
                    ( next, cmd, Nothing )

        _ ->
            let
                ( next, cmd ) =
                    step ctx msg model
            in
            ( next, cmd, Nothing )


{-| The two keys of the page: `[` the day before, `]` the day after.
-}
shortcuts : List (Shortcut.Shortcut Msg)
shortcuts =
    [ Shortcut.shortcut (Shortcut.char '[') (Words.word Locale.en "keyGroup") (Words.word Locale.en "previousKey") (Shift -1)
    , Shortcut.shortcut (Shortcut.char ']') (Words.word Locale.en "keyGroup") (Words.word Locale.en "nextKey") (Shift 1)
    ]


shortcutAttribute : Model -> Html.Attribute Msg
shortcutAttribute model =
    Shortcut.listen ShortcutMsg shortcuts model.shortcuts


subscription : Model -> Sub Msg
subscription model =
    Shortcut.subscription ShortcutMsg shortcuts model.shortcuts


{-| The interface text as the page last wrote it, for the next visit.
-}
savedUi : Model -> String
savedUi model =
    model.ui


rememberedDepot : String -> Maybe Int
rememberedDepot ui =
    D.decodeString (D.field "depot" D.int) ui
        |> Result.toMaybe
        |> Maybe.andThen
            (\d ->
                if d > 0 then
                    Just d

                else
                    Nothing
            )


saveDepot : Int -> Model -> ( Model, Cmd Msg )
saveDepot depot model =
    let
        others =
            D.decodeString (D.keyValuePairs D.value) model.ui
                |> Result.withDefault []
                |> List.filter (\( name, _ ) -> name /= "depot")

        text =
            E.encode 0 (E.object (( "depot", E.int depot ) :: others))

        body =
            E.object [ ( "ui", E.string text ) ]

        ( key, next ) =
            writeKey model "ui" body
    in
    ( { next | ui = text }
    , Api.send "PUT" "/api/preferences/ui" (Just key) (Just body) (D.field "ui" D.string) SavedUi
    )


step : Context -> Msg -> Model -> ( Model, Cmd Msg )
step ctx msg model =
    case msg of
        GotDepots result ->
            ( { model | depots = Remote.settle model.depots (Result.mapError Api.failureProblem result) }, Cmd.none )

        GotDay _ result ->
            let
                day =
                    Remote.settle model.day (Result.mapError Api.failureProblem result)

                depot =
                    case ( Select.value model.depot, result ) of
                        ( Nothing, Ok d ) ->
                            Select.setValue (Just d.depotId) model.depot

                        _ ->
                            model.depot
            in
            ( { model | day = day, depot = depot }, Cmd.none )

        Reload ->
            refreshDay model

        DepotMsg inner ->
            let
                ( depot, cmd ) =
                    Select.update inner model.depot

                next =
                    { model | depot = depot, outcome = Nothing, day = Remote.Loading, pool = Table.init "plan-pool" }
            in
            if Select.value depot /= Select.value model.depot then
                ( next, Cmd.batch [ Cmd.map DepotMsg cmd, loadDay model.date (Select.value depot) ] )

            else
                ( { model | depot = depot }, Cmd.map DepotMsg cmd )

        PoolMsg inner ->
            let
                ( pool, cmd ) =
                    Table.update inner model.pool
            in
            ( { model | pool = pool }, Cmd.map PoolMsg cmd )

        TargetMsg inner ->
            let
                ( target, cmd ) =
                    Select.update inner model.target
            in
            ( { model | target = target }, Cmd.map TargetMsg cmd )

        AskBuild ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "plan-build" model.build
            in
            ( { model | build = dialog }, Cmd.map BuildMsg cmd )

        BuildMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.build
            in
            ( { model | build = dialog }, Cmd.map BuildMsg cmd )

        RunBuild ->
            let
                body =
                    depotBody model

                ( key, next ) =
                    writeKey model "build" body
            in
            ( { next | build = ConfirmDialog.setBusy model.build }
            , Api.send "POST" ("/api/plan/" ++ model.date ++ "/suggest") (Just key) (Just body) Cards.outcomeBuilt GotBuild
            )

        GotBuild result ->
            let
                answered =
                    { model | attempt = Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt }
            in
            case result of
                Ok outcome ->
                    let
                        ( closed, cmd ) =
                            ConfirmDialog.close model.build

                        ( reloaded, load ) =
                            refreshDay { answered | build = closed, outcome = Just outcome, pool = Table.init "plan-pool" }
                    in
                    ( reloaded, Cmd.batch [ Cmd.map BuildMsg cmd, load ] )

                Err problem ->
                    ( { answered | build = ConfirmDialog.setFailed (Api.failureProblem problem) answered.build }, Cmd.none )

        AskPublish ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "plan-publish" model.publish
            in
            ( { model | publish = dialog }, Cmd.map PublishMsg cmd )

        PublishMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.publish
            in
            ( { model | publish = dialog }, Cmd.map PublishMsg cmd )

        RunPublish ->
            let
                body =
                    depotBody model

                ( key, next ) =
                    writeKey model "publish" body
            in
            ( { next | publish = ConfirmDialog.setBusy model.publish }
            , Api.send "POST" ("/api/plan/" ++ model.date ++ "/publish") (Just key) (Just body) Cards.outcomePublished GotPublish
            )

        GotPublish result ->
            let
                answered =
                    { model | attempt = Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt }
            in
            case result of
                Ok outcome ->
                    let
                        ( closed, cmd ) =
                            ConfirmDialog.close model.publish

                        ( reloaded, load ) =
                            refreshDay { answered | publish = closed, outcome = Just outcome }
                    in
                    ( reloaded, Cmd.batch [ Cmd.map PublishMsg cmd, load ] )

                Err problem ->
                    ( { answered | publish = ConfirmDialog.setFailed (Api.failureProblem problem) answered.publish }, Cmd.none )

        CancelDialogs ->
            let
                ( build, c1 ) =
                    ConfirmDialog.close model.build

                ( publish, c2 ) =
                    ConfirmDialog.close model.publish
            in
            ( { model | build = build, publish = publish }, Cmd.batch [ Cmd.map BuildMsg c1, Cmd.map PublishMsg c2 ] )

        Dismiss ->
            ( { model | outcome = Nothing, failed = Nothing }, Cmd.none )

        AddSelected ->
            case ( Select.value model.target, Remote.toMaybe model.day ) of
                ( Just routeId, Just day ) ->
                    case ( List.filter (\r -> r.id == routeId) day.routes, Table.selectedIds Ids.int model.pool ) of
                        ( route :: _, first :: rest ) ->
                            insertNext ctx { model | queue = rest, version = route.version, busy = True, failed = Nothing } routeId first

                        _ ->
                            ( model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        GotInsert routeId number result ->
            case result of
                Ok ( version, position ) ->
                    let
                        code =
                            Remote.toMaybe model.day
                                |> Maybe.andThen (\d -> List.filter (\r -> r.id == routeId) d.routes |> List.head)
                                |> Maybe.map .code
                                |> Maybe.withDefault ""

                        ( toasts, toastCmd ) =
                            Toast.push
                                [ Toast.tone Theme.Success
                                , Toast.message (Words.addedMessage ctx.locale number code position)
                                , Toast.settings ctx.settings
                                ]
                                model.toasts

                        answered =
                            { model | toasts = toasts, attempt = Nothing, version = version }
                    in
                    case answered.queue of
                        next :: rest ->
                            let
                                ( more, cmd ) =
                                    insertNext ctx { answered | queue = rest } routeId next
                            in
                            ( more, Cmd.batch [ Cmd.map ToastMsg toastCmd, cmd ] )

                        [] ->
                            let
                                ( done, load ) =
                                    refreshDay { answered | busy = False, pool = Table.init "plan-pool" }
                            in
                            ( done, Cmd.batch [ Cmd.map ToastMsg toastCmd, load ] )

                Err f ->
                    let
                        ( done, load ) =
                            refreshDay { model | busy = False, queue = [], failed = Just f, attempt = Ui.attemptAnswered (Just f) model.attempt }
                    in
                    ( done, load )

        MoveClick id ->
            ( model, Api.get ("/api/routes/" ++ String.fromInt id) Routes.decoder (GotMoveDetail id) )

        GotMoveDetail id result ->
            case result of
                Ok detail ->
                    let
                        ( move, cmd ) =
                            MoveStops.open ("plan-move-" ++ String.fromInt id) detail model.move
                    in
                    ( { model | move = move }, Cmd.map MoveMsg cmd )

                Err f ->
                    ( { model | failed = Just f }, Cmd.none )

        MoveCancel ->
            let
                ( move, cmd ) =
                    MoveStops.close model.move
            in
            ( { model | move = move }, Cmd.map MoveMsg cmd )

        MoveMsg inner ->
            let
                ( move, cmd ) =
                    MoveStops.update inner model.move
            in
            case inner of
                MoveStops.Done (Ok _) ->
                    let
                        ( next, load ) =
                            refreshDay { model | move = move }
                    in
                    ( next, Cmd.batch [ Cmd.map MoveMsg cmd, load ] )

                _ ->
                    ( { model | move = move }, Cmd.map MoveMsg cmd )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )

        _ ->
            ( model, Cmd.none )


insertNext : Context -> Model -> Int -> Int -> ( Model, Cmd Msg )
insertNext _ model routeId orderId =
    let
        number =
            Remote.toMaybe model.day
                |> Maybe.andThen (\d -> List.filter (\o -> o.id == orderId) d.unplanned |> List.head)
                |> Maybe.map .number
                |> Maybe.withDefault ""

        body =
            E.object [ ( "version", E.int model.version ), ( "orderId", E.int orderId ) ]

        ( key, next ) =
            writeKey model "insert" body

        decoder =
            D.map2 Tuple.pair (D.at [ "route", "version" ] D.int) (D.field "position" D.int)
    in
    ( next
    , Api.send "POST" ("/api/routes/" ++ String.fromInt routeId ++ "/stops/insert") (Just key) (Just body) decoder (GotInsert routeId number)
    )


swap : Result a b -> Result b a
swap result =
    case result of
        Ok a ->
            Err a

        Err b ->
            Ok b


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays =
    View.overlays


view : Context -> List String -> Model -> Html Msg
view =
    View.view
