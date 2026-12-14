module Page.RouteDetail exposing (Model, Msg, failure, init, update, view)

{-| One route: its stops in sequence, the load against the vehicle's capacity and the
status actions the user's role may take.
-}

import Api exposing (Failure, RouteDetail, RouteSummary)
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Ui exposing (Ctx)


type alias Model =
    { id : Int
    , detail : Remote RouteDetail
    , table : Table.State Int
    , busy : Maybe String
    , problem : Maybe Failure
    , attempt : Ui.Attempt
    }


type Msg
    = Got Int (Result Failure RouteDetail)
    | Reload
    | TableMsg Table.Msg
    | OpenOrder Int
    | SetStatus String
    | StatusSet (Result Failure RouteSummary)


init : Int -> ( Model, Cmd Msg )
init id =
    ( { id = id
      , detail = Remote.Loading
      , table = Table.init "route-stops"
      , busy = Nothing
      , problem = Nothing
      , attempt = Nothing
      }
    , load id
    )


load : Int -> Cmd Msg
load id =
    Api.get ("/api/routes/" ++ String.fromInt id) Api.routeDetailDecoder (Got id)


update : Ctx -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none )

            else
                ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            ( { model | detail = Remote.refresh model.detail, problem = Nothing }, load model.id )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd )

        OpenOrder id ->
            ( model, Nav.pushUrl ctx.navKey ("/orders/" ++ String.fromInt id) )

        SetStatus target ->
            if model.busy /= Nothing then
                ( model, Cmd.none )

            else
                let
                    body =
                        E.object [ ( "status", E.string target ) ]

                    ( key, remembered ) =
                        Ui.attemptKey ctx model.attempt (E.encode 0 body)
                in
                ( { model | busy = Just target, problem = Nothing, attempt = remembered }
                , Api.send "PUT" ("/api/routes/" ++ String.fromInt model.id ++ "/status") (Just key) (Just body) Api.routeSummaryDecoder StatusSet
                )

        StatusSet (Ok route) ->
            ( { model
                | busy = Nothing
                , attempt = Nothing
                , detail = Remote.map (\d -> { d | route = route }) model.detail
              }
            , Cmd.none
            )

        StatusSet (Err f) ->
            ( { model | busy = Nothing, problem = Just f, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.none )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        StatusSet (Err f) ->
            Just f

        _ ->
            Nothing


{-| The moves a route may make, forward first. Drivers only start and complete.
-}
transitions : String -> String -> List ( String, Bool )
transitions role status =
    let
        all =
            case status of
                "draft" ->
                    [ ( "planned", True ) ]

                "planned" ->
                    [ ( "dispatched", True ), ( "draft", False ) ]

                "dispatched" ->
                    [ ( "in_progress", True ) ]

                "in_progress" ->
                    [ ( "completed", True ) ]

                _ ->
                    []
    in
    if role == "driver" then
        List.filter (\( target, _ ) -> target == "in_progress" || target == "completed") all

    else
        all


view : Ctx -> Model -> Html Msg
view ctx model =
    let
        s =
            ctx.settings

        t =
            Ui.t s

        locale =
            Settings.locale s

        maybeRoute =
            Remote.toMaybe model.detail |> Maybe.map .route
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            ([ PageHeader.title (maybeRoute |> Maybe.map .code |> Maybe.withDefault (t RouteTitle))
             , PageHeader.backLink { href = "/orders", label = t BackToOrders }
             , PageHeader.actions
                (Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings s ] (t Refresh)
                    :: (case maybeRoute of
                            Just route ->
                                List.map (actionButton ctx model) (transitions ctx.user.role route.status)

                            Nothing ->
                                []
                       )
                )
             ]
                ++ (case maybeRoute of
                        Just route ->
                            [ PageHeader.badges [ Badge.status (Ui.routeTone route.status) (Copy.status locale route.status) ] ]

                        Nothing ->
                            []
                   )
            )
        , Layout.stack [ Layout.gap 4 ]
            ((case model.problem of
                Just f ->
                    [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.title (t RouteActionFailed), Alert.settings s ] f.message ]

                Nothing ->
                    []
             )
                ++ RemoteView.view [ RemoteView.id "route-detail", RemoteView.onRetry Reload, RemoteView.settings s ]
                    model.detail
                    (\detail -> sections ctx model detail)
            )
        ]


actionButton : Ctx -> Model -> ( String, Bool ) -> Html Msg
actionButton ctx model ( target, forward ) =
    let
        s =
            ctx.settings
    in
    Button.view
        [ if forward then
            Button.primary

          else
            Button.secondary
        , Button.id ("route-action-" ++ target)
        , Button.loading (model.busy == Just target)
        , Button.ariaDisabled (model.busy /= Nothing && model.busy /= Just target)
        , Button.onClick (SetStatus target)
        , Button.settings s
        ]
        (Ui.t s (RouteAction target))


sections : Ctx -> Model -> RouteDetail -> List (Html Msg)
sections ctx model detail =
    let
        s =
            ctx.settings

        t =
            Ui.t s

        locale =
            Settings.locale s

        route =
            detail.route

        percent =
            if route.capacityKg > 0 then
                toFloat route.loadKg * 100 / toFloat route.capacityKg

            else
                0

        over =
            route.loadKg > route.capacityKg
    in
    [ Card.view [ Card.title (t RouteLabel), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings s ]
            [ DescriptionList.text (t Depot) route.depotName
            , DescriptionList.text (t PlannedOn) (Ui.dateText s route.plannedOn)
            , DescriptionList.html (t DriverLabel)
                (if Ui.staff ctx then
                    Ui.link s ("/drivers/" ++ String.fromInt route.driverId) route.driverName

                 else
                    Text.text route.driverName
                )
            , DescriptionList.html (t VehicleLabel)
                (if Ui.staff ctx then
                    Ui.link s ("/vehicles/" ++ String.fromInt route.vehicleId) route.plate

                 else
                    Text.text route.plate
                )
            , DescriptionList.text (t Stops) (String.fromInt route.doneStops ++ " / " ++ String.fromInt route.stops)
            ]
        ]
    , Card.view [ Card.title (t LoadTitle), Card.headingLevel 2, Card.subtitle (t LoadHint) ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Progress.view
                [ Progress.value (Basics.min 100 percent)
                , Progress.label (Ui.kg s route.loadKg ++ " / " ++ Ui.kg s route.capacityKg)
                , Progress.showValue
                , Progress.tone
                    (if over then
                        Theme.Danger

                     else if percent > 90 then
                        Theme.Warning

                     else
                        Theme.Success
                    )
                , Progress.settings s
                ]
            , if over then
                Alert.view [ Alert.tone Theme.Danger, Alert.compact, Alert.settings s ] (t OverCapacity)

              else
                Html.text ""
            ]
        ]
    , Card.view [ Card.title (t StopsTitle), Card.headingLevel 2 ]
        [ Table.view TableMsg
            [ Table.rowId Ids.int .stopId
            , Table.rowLabel .number
            , Table.remote (Remote.map .stops model.detail)
            , Table.columns
                [ Table.int (Table.columnId "seq") (t Sequence) .seq [ Table.alignRight ]
                , Table.text (Table.columnId "number") (t Number) .number [ Table.minWidth 110 ]
                , Table.text (Table.columnId "customer") (t Customer) .customer [ Table.minWidth 160 ]
                , Table.text (Table.columnId "address") (t Address) (\st -> st.address ++ ", " ++ st.city) [ Table.minWidth 200 ]
                , Table.text (Table.columnId "window") (t Window) (\st -> Ui.windowText s st.windowStart st.windowEnd) [ Table.minWidth 190 ]
                , Table.int (Table.columnId "weight") (t Weight) .weightKg [ Table.alignRight ]
                , Table.status (Table.columnId "status") (t Status) (\st -> ( stopTone st.status, Copy.status locale st.status )) []
                , Table.text (Table.columnId "ontime")
                    (t OnTime)
                    (\st ->
                        case st.onTime of
                            Just True ->
                                t Yes

                            Just False ->
                                t No

                            Nothing ->
                                "–"
                    )
                    []
                ]
            , Table.onRowClick (\st -> OpenOrder st.orderId)
            , Table.ariaLabel (t StopsTitle)
            , Table.settings s
            , Table.onRetry Reload
            , Table.emptyState [ EmptyState.title (t NoStops) ]
            ]
            model.table
        ]
    ]


stopTone : String -> Theme.Tone
stopTone status =
    case status of
        "delivered" ->
            Theme.Success

        "failed" ->
            Theme.Danger

        _ ->
            Theme.Neutral
