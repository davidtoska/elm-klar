module Page.Schedule.Vehicles exposing (Model, Msg, Out(..), Reason(..), failure, init, load, update, view)

{-| The day by vehicle (D4): the vehicles of a depot as columns and the day's routes as events from
departure to planned end. A vehicle in the workshop has a locked event for the whole day. Moving a
route to another column asks the server to change its vehicle; a rule it breaks sends it back with
that rule in words. A route is made, and its time is set, in the plan, and it keeps its day: a gesture
that asks for one of these changes nothing, and the page says why. The keys and the mouse go past the
edge of the day, so the page follows the grid to the day it shows.
-}

import Api
import Api.Routes as Routes
import Context exposing (Context)
import Copy.Failure as Failure
import Copy.Routes as RouteWords
import Copy.Schedule as Words
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Pagination as Pagination
import Klar.Remote as Remote exposing (Remote)
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Ui


type alias Data =
    { routes : List Routes.Row, vehicles : List Routes.Crew }


type alias Model =
    { grid : TimeGrid.State
    , day : Date
    , data : Remote Data

    -- the routes of the days shown before this one: a held route goes past the edge of the day
    , known : Dict Int Routes.Row

    -- the route that takes the focus when its day has been read again
    , refocus : Maybe Int
    , page : Int
    , moving : Maybe ( Int, Int )
    , refused : Maybe Remote.Problem
    , keys : KlarApi.Keys
    }


type EventId
    = RouteEvent Int
    | WorkshopEvent Int


type Msg
    = Got Date (Result Remote.Problem Data)
    | GridMsg TimeGrid.Msg
    | PageTo Int
    | Retry
    | Moved (KlarApi.Reply Routes.Detail)


{-| What the page does after an update: nothing, says why a gesture came to nothing, or shows another day.
-}
type Out
    = Quiet
    | Stays Reason
    | ShowDay Date


{-| A gesture this view does not carry out: a new event in an empty slot, a route moved in time only, or a
route dropped on another day than its own.
-}
type Reason
    = NotMadeHere
    | TimeStays
    | DayStays Date


pageSize : Int
pageSize =
    8


eventIds : Ids EventId
eventIds =
    Ids.make
        { toKey =
            \id ->
                case id of
                    RouteEvent n ->
                        "r" ++ String.fromInt n

                    WorkshopEvent n ->
                        "w" ++ String.fromInt n
        , fromKey =
            \key ->
                case String.uncons key of
                    Just ( 'r', rest ) ->
                        String.toInt rest |> Maybe.map RouteEvent

                    Just ( 'w', rest ) ->
                        String.toInt rest |> Maybe.map WorkshopEvent

                    _ ->
                        Nothing
        }


{-| Another depot starts again with the keys as they are: a key is never given out twice.
-}
init : KlarApi.Keys -> Date -> Model
init keys day =
    { grid = TimeGrid.init "vehicle-grid" |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showDate day
    , day = day
    , data = Remote.Loading
    , known = Dict.empty
    , refocus = Nothing
    , page = 1
    , moving = Nothing
    , refused = Nothing
    , keys = keys
    }


load : Int -> Date -> Model -> ( Model, Cmd Msg )
load depot day model =
    ( { model
        | day = day
        , grid =
            -- `showDate` lets go of a held route, so a day the grid itself went to is left alone
            if (TimeGrid.visibleRange model.grid).from == day then
                model.grid

            else
                TimeGrid.showDate day model.grid
        , known = Remote.toMaybe model.data |> Maybe.map .routes |> Maybe.withDefault [] |> List.foldl (\r -> Dict.insert r.id r) model.known
        , data =
            if day == model.day then
                Remote.refresh model.data

            else
                Remote.Loading
        , refused =
            if day == model.day then
                model.refused

            else
                Nothing
      }
    , Api.get ("/api/plan/" ++ Date.toIso day ++ "?depot=" ++ String.fromInt depot)
        (D.map2 Data (D.field "routes" (D.list Routes.rowDecoder)) (D.map .vehicles Routes.dayDecoder))
        (Got day)
    )


failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        Got _ r ->
            Ui.errorOf r

        Moved reply ->
            Ui.errorOf (KlarApi.result reply)

        _ ->
            Nothing



-- KLAR GAP: `TimeGrid` cannot turn off creating alone. Its help line offers "Enter starts a new event" here too,
-- so a new event is answered with `NotMadeHere`.


update : Context -> Int -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx depot msg model =
    let
        quiet ( next, cmd ) =
            ( next, cmd, Quiet )

        focusRoute id =
            Cmd.map GridMsg (TimeGrid.focusEvent eventIds (RouteEvent id) model.grid)
    in
    case msg of
        Got day result ->
            if day /= model.day then
                -- the answer for a day that was left meanwhile
                ( model, Cmd.none, Quiet )

            else
                ( { model | data = Remote.settle model.data result, refocus = Nothing }
                , Maybe.map focusRoute model.refocus |> Maybe.withDefault Cmd.none
                , Quiet
                )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                gridCmd =
                    Cmd.map GridMsg cmd
            in
            case TimeGrid.change eventIds model.grid grid of
                Just change ->
                    case ( TimeGrid.changeEvent change |> Maybe.andThen (routeOf model), TimeGrid.changeResource Ids.int change ) of
                        ( Just route, Just vehicle ) ->
                            if route.plannedOn /= Date.toIso model.day then
                                ( { model | grid = TimeGrid.withdraw grid, refocus = Just route.id }
                                , gridCmd
                                , Date.fromIso route.plannedOn |> Maybe.map (DayStays >> Stays) |> Maybe.withDefault Quiet
                                )

                            else if route.vehicleId == Just vehicle || model.moving /= Nothing then
                                ( { model | grid = TimeGrid.withdraw grid }
                                , gridCmd
                                , if model.moving == Nothing then
                                    Stays TimeStays

                                  else
                                    Quiet
                                )

                            else
                                let
                                    ( keys, write ) =
                                        Api.write ctx.locale
                                            { method = "PUT"
                                            , url = "/api/routes/" ++ String.fromInt route.id
                                            , body = Just (E.object [ ( "version", E.int route.version ), ( "vehicleId", E.int vehicle ), ( "strict", E.bool True ) ])
                                            }
                                            Routes.decoder
                                            Moved
                                            model.keys
                                in
                                ( { model | grid = grid, moving = Just ( route.id, vehicle ), refused = Nothing, keys = keys }
                                , Cmd.batch [ gridCmd, write ]
                                , Quiet
                                )

                        _ ->
                            ( { model | grid = TimeGrid.withdraw grid }
                            , gridCmd
                            , if TimeGrid.changeEvent change == Nothing then
                                Stays NotMadeHere

                              else
                                Quiet
                            )

                Nothing ->
                    ( { model | grid = grid }
                    , gridCmd
                    , if TimeGrid.visibleRange grid /= TimeGrid.visibleRange model.grid then
                        ShowDay (TimeGrid.visibleRange grid).from

                      else
                        Quiet
                    )

        PageTo page ->
            ( { model | page = page }, Cmd.none, Quiet )

        Retry ->
            load depot model.day { model | refused = Nothing } |> quiet

        Moved reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok detail ) ->
                    load depot
                        model.day
                        { model
                            | moving = Nothing
                            , keys = keys
                            , data =
                                Remote.map
                                    (\d ->
                                        { d
                                            | routes =
                                                List.map
                                                    (\r ->
                                                        if r.id == detail.route.id then
                                                            detail.route

                                                        else
                                                            r
                                                    )
                                                    d.routes
                                        }
                                    )
                                    model.data
                        }
                        |> quiet

                ( keys, Err f ) ->
                    -- the route is drawn from the data again: it springs back
                    load depot
                        model.day
                        { model | moving = Nothing, keys = keys, refused = Just f, refocus = Maybe.map Tuple.first model.moving, grid = TimeGrid.withdraw model.grid }
                        |> quiet


routeOf : Model -> EventId -> Maybe Routes.Row
routeOf model id =
    case id of
        RouteEvent n ->
            case Remote.toMaybe model.data |> Maybe.map (.routes >> List.filter (\r -> r.id == n)) of
                Just (route :: _) ->
                    Just route

                _ ->
                    Dict.get n model.known

        WorkshopEvent _ ->
            Nothing



-- VIEW


view : Context -> Bool -> Model -> Html Msg
view ctx canPlan model =
    let
        word =
            Words.word ctx.locale

        data =
            Remote.toMaybe model.data |> Maybe.withDefault (Data [] [])

        vehicles =
            List.filter (\v -> v.reason /= "retired") data.vehicles

        shown =
            vehicles |> List.drop ((model.page - 1) * pageSize) |> List.take pageSize

        without =
            List.filter (\r -> r.vehicleId == Nothing) data.routes |> List.map .code
    in
    Layout.stack [ Layout.gap 3 ]
        [ case model.refused of
            Just f ->
                Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.id "vehicle-refused", Alert.title (word "routeStays"), Alert.settings ctx.settings ]
                    (Failure.text ctx.locale f)

            Nothing ->
                Html.text ""
        , if canPlan then
            Text.muted (word "vehicleHint")

          else
            Html.text ""
        , if List.isEmpty without then
            Html.text ""

          else
            Text.text (word "noVehicleYet" ++ ": " ++ String.join ", " without)
        , TimeGrid.view GridMsg
            [ TimeGrid.ariaLabel (word "vehicleGridLabel")
            , TimeGrid.settings ctx.settings
            , TimeGrid.remote eventIds (TimeGrid.visibleRange model.grid) (Remote.map (events ctx model) model.data)
            , TimeGrid.resources Ids.int (List.map (\v -> { id = v.id, label = v.name }) shown)
            , TimeGrid.hours { from = 5, to = 23 }
            , TimeGrid.slotMinutes 30
            , TimeGrid.onRetry Retry
            , TimeGrid.readOnly (not canPlan)
            ]
            model.grid
        , Pagination.view
            [ Pagination.id "vehicle-pages"
            , Pagination.ariaLabel (word "vehiclePages")
            , Pagination.compact
            , Pagination.onPage PageTo
            , Pagination.settings ctx.settings
            ]
            { page = model.page, pageSize = pageSize, total = List.length vehicles }
        ]


events : Context -> Model -> Data -> List (TimeGrid.Event EventId)
events ctx model data =
    let
        route r vehicle =
            let
                target =
                    case model.moving of
                        Just ( id, to ) ->
                            if id == r.id then
                                Just to

                            else
                                Nothing

                        Nothing ->
                            Nothing
            in
            TimeGrid.event (RouteEvent r.id)
                { title = r.code, when = TimeGrid.Timed { start = r.departsAt, end = r.plannedEndAt } }
                (List.concat
                    [ [ TimeGrid.resource Ids.int (Maybe.withDefault vehicle target)
                      , TimeGrid.detail (Words.routeDetail ctx.locale (Maybe.withDefault "" r.driverName) r.stopsTotal (RouteWords.statusName ctx.locale r.status))
                      , TimeGrid.tone (Ui.routeTone r.status)
                      ]
                    , if target /= Nothing then
                        [ TimeGrid.pending ]

                      else if List.member r.status [ "draft", "published" ] then
                        []

                      else
                        [ TimeGrid.locked ]
                    ]
                )

        workshop v =
            TimeGrid.event (WorkshopEvent v.id)
                { title = Words.word ctx.locale "workshop", when = TimeGrid.AllDay { from = model.day, to = model.day } }
                [ TimeGrid.resource Ids.int v.id, TimeGrid.locked, TimeGrid.tone Theme.Warning ]
    in
    List.filterMap (\r -> Maybe.map (route r) r.vehicleId) data.routes
        ++ (List.filter (\v -> List.member v.reason [ "workOrder", "workshop" ]) data.vehicles |> List.map workshop)
