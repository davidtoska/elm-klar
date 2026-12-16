module Page.Plan exposing (Model, Msg, failure, init, overlays, reload, update, view)

{-| The day plan (screen 10): the routes of a day as cards with their two load bars, the unplanned
pool as a table with selection, "Build draft routes" and "Publish all feasible" for the whole day,
"Add selected to" a route (best position, one call per order) and "Move stops" on a card (the
dialog of F12). The date is in the address (the links), the depot a select.
-}

import Api exposing (Failure)
import Api.Routes as Routes
import Context exposing (Context)
import Copy.Plan as Words
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay as Overlay
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Page.Plan.Cards as Cards exposing (Outcome(..))
import Ui
import Ui.MoveStops as MoveStops


type alias Day =
    { depotId : Int
    , routes : List Routes.Row
    , unplanned : List Api.Order
    , total : Int
    }


type alias Model =
    { seed : String
    , counter : Int
    , attempt : Ui.Attempt
    , date : String
    , wanted : Maybe Int
    , depots : Remote (List Api.Depot)
    , depot : Select.State Int
    , day : Remote Day
    , pool : Table.State Int
    , target : Select.State Int
    , build : ConfirmDialog.State
    , publish : ConfirmDialog.State
    , outcome : Maybe Outcome
    , failed : Maybe Failure
    , toasts : Toast.State Msg
    , move : MoveStops.Model
    , queue : List Int
    , version : Int
    , busy : Bool
    }


type Msg
    = GotDepots (Result Failure (List Api.Depot))
    | GotDay Int (Result Failure Day)
    | Reload
    | DepotMsg (Select.Msg Int)
    | PoolMsg Table.Msg
    | TargetMsg (Select.Msg Int)
    | AskBuild
    | BuildMsg ConfirmDialog.Msg
    | RunBuild
    | GotBuild (Result Failure Outcome)
    | AskPublish
    | PublishMsg ConfirmDialog.Msg
    | RunPublish
    | GotPublish (Result Failure Outcome)
    | CancelDialogs
    | AddSelected
    | GotInsert Int String (Result Failure ( Int, Int ))
    | MoveClick Int
    | GotMoveDetail Int (Result Failure Routes.Detail)
    | MoveMsg MoveStops.Msg
    | MoveCancel
    | ToastMsg Toast.Msg
    | Dismiss


init : String -> String -> Maybe Int -> ( Model, Cmd Msg )
init seed date depot =
    ( { seed = seed
      , counter = 0
      , attempt = Nothing
      , date = date
      , wanted = depot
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
    , Cmd.batch [ Api.get "/api/depots" Api.depotsDecoder GotDepots, loadDay date depot ]
    )


loadDay : String -> Maybe Int -> Cmd Msg
loadDay date depot =
    Api.get ("/api/plan/" ++ date ++ (Maybe.map (\d -> "?depot=" ++ String.fromInt d) depot |> Maybe.withDefault ""))
        dayDecoder
        (GotDay (Maybe.withDefault 0 depot))


dayDecoder : D.Decoder Day
dayDecoder =
    D.map4 Day
        (D.field "depotId" D.int)
        (D.field "routes" (D.list Routes.rowDecoder))
        (D.field "unplanned" (D.list Api.orderDecoder))
        (D.field "unplannedTotal" D.int)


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


currentDepot : Model -> Maybe Int
currentDepot model =
    case Select.value model.depot of
        Just d ->
            Just d

        Nothing ->
            model.wanted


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


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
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
            D.map2 Tuple.pair (D.at [ "route", "route", "version" ] D.int) (D.field "position" D.int)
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



-- VIEW


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        orders =
            Remote.toMaybe model.day |> Maybe.map .total |> Maybe.withDefault 0

        word =
            Words.word ctx.locale
    in
    [ ConfirmDialog.view BuildMsg
        [ ConfirmDialog.message (Words.buildMessage ctx.locale model.date orders)
        , ConfirmDialog.consequences (Words.buildConsequences ctx.locale)
        , ConfirmDialog.confirmLabel (word "buildConfirm")
        , ConfirmDialog.onConfirm RunBuild
        , ConfirmDialog.onCancel CancelDialogs
        , ConfirmDialog.settings ctx.settings
        ]
        model.build
        (word "build")
    , ConfirmDialog.view PublishMsg
        [ ConfirmDialog.message (word "publish")
        , ConfirmDialog.confirmLabel (word "publishConfirm")
        , ConfirmDialog.onConfirm RunPublish
        , ConfirmDialog.onCancel CancelDialogs
        , ConfirmDialog.settings ctx.settings
        ]
        model.publish
        (word "publish")
    , Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    , MoveStops.overlay ctx { toMsg = MoveMsg, onCancel = MoveCancel } model.move
    ]


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        word =
            Words.word ctx.locale

        canPlan =
            List.member "route.plan" permissions

        depot =
            currentDepot model

        link day label =
            Ui.link ctx.settings (planPath day depot) label

        today =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now

        shift n =
            Date.fromIso model.date |> Maybe.map (Date.addDays n >> Date.toIso) |> Maybe.withDefault model.date
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 3, Layout.justifyBetween, Layout.alignCenter, Layout.wrap ]
            [ Text.title (word "title" ++ " · " ++ Ui.dateText ctx.settings model.date)
            , Layout.row [ Layout.gap 3, Layout.alignCenter ]
                [ link (shift -1) (word "previous")
                , link (Date.toIso today) (word "today")
                , link (shift 1) (word "next")
                ]
            ]
        , Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
            (List.concat
                [ [ depotSelect ctx model ]
                , if canPlan then
                    [ Button.view [ Button.primary, Button.id "plan-build", Button.icon Icon.plus, Button.onClick AskBuild, Button.settings ctx.settings ] (word "build")
                    , Button.view [ Button.secondary, Button.id "plan-publish", Button.onClick AskPublish, Button.settings ctx.settings ] (word "publish")
                    ]

                  else
                    []
                , [ Ui.link ctx.settings ("/print/run-sheets/" ++ model.date ++ "/" ++ String.fromInt (Maybe.withDefault 0 depot)) (word "printAll") ]
                ]
            )
        , case model.failed of
            Just f ->
                Ui.failureAlert ctx.settings f

            Nothing ->
                Html.text ""
        , Cards.outcomeView ctx Dismiss model.outcome
        , Html.div [] (RemoteView.view [ RemoteView.id "plan-load", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.day (\day -> dayBody ctx canPlan model day))
        ]


planPath : String -> Maybe Int -> String
planPath day depot =
    "/plan/" ++ day ++ (Maybe.map (\d -> "?depot=" ++ String.fromInt d) depot |> Maybe.withDefault "")


depotSelect : Context -> Model -> Html Msg
depotSelect ctx model =
    Select.view DepotMsg
        [ Select.label (Words.word ctx.locale "depot")
        , Select.options (Remote.toMaybe model.depots |> Maybe.withDefault [] |> List.map (\d -> Select.option d.id d.name))
        , Select.settings ctx.settings
        ]
        model.depot


dayBody : Context -> Bool -> Model -> Day -> List (Html Msg)
dayBody ctx canPlan model day =
    let
        word =
            Words.word ctx.locale

        mine =
            canPlan && not (List.any (\r -> r.status == "x") day.routes)
    in
    [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
        [ Layout.stack [ Layout.gap 3 ]
            (Text.heading (word "routes")
                :: (if List.isEmpty day.routes then
                        [ Text.muted (word "noRoutes") ]

                    else
                        List.map (Cards.card ctx mine MoveClick) day.routes
                   )
            )
        , Layout.stack [ Layout.gap 3 ]
            [ Text.heading (word "pool" ++ " (" ++ String.fromInt day.total ++ ")")
            , addBar ctx model day
            , poolTable ctx model day
            ]
        ]
    ]


addBar : Context -> Model -> Day -> Html Msg
addBar ctx model day =
    let
        word =
            Words.word ctx.locale

        drafts =
            List.filter (\r -> r.status == "draft" || r.status == "published") day.routes

        selected =
            List.length (Table.selectedIds Ids.int model.pool)
    in
    if List.isEmpty drafts then
        Html.text ""

    else
        Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
            [ Select.view TargetMsg
                [ Select.label (word "addTo")
                , Select.options (List.map (\r -> Select.option r.id r.code) drafts)
                , Select.placeholder (word "chooseRoute")
                , Select.settings ctx.settings
                ]
                model.target
            , Button.view
                [ Button.primary
                , Button.id "plan-add-selected"
                , Button.onClick AddSelected
                , Button.ariaDisabled (selected == 0 || Select.value model.target == Nothing || model.busy)
                , Button.settings ctx.settings
                ]
                (word "addSelected" ++ " (" ++ String.fromInt selected ++ ")")
            ]


poolTable : Context -> Model -> Day -> Html Msg
poolTable ctx model day =
    let
        word =
            Words.word ctx.locale
    in
    Table.view PoolMsg
        [ Table.remote (Remote.Loaded day.unplanned)
        , Table.rowId Ids.int .id
        , Table.rowLabel .number
        , Table.columns
            [ Table.text (Table.columnId "order") (word "colOrder") .number [ Table.minWidth 110 ]
            , Table.text (Table.columnId "customer") (word "colCustomer") .customer [ Table.minWidth 150 ]
            , Table.text (Table.columnId "city") (word "colCity") .city []
            , Table.text (Table.columnId "window") (word "colWindow") (\o -> Ui.windowMinutes o.windowFromMin o.windowToMin) [ Table.minWidth 110 ]
            , Table.int (Table.columnId "weight") (word "colWeight") (\o -> o.weightG // 1000) [ Table.alignRight, Table.footerSum ]
            ]
        , Table.selectable
        , Table.ariaLabel (word "pool")
        , Table.emptyState [ EmptyState.title (word "poolEmpty") ]
        , Table.settings ctx.settings
        ]
        model.pool
