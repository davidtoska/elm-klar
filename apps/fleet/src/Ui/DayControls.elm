module Ui.DayControls exposing (Model, Msg, init, update, view)

{-| The day chooser of the day plan (plan screen 10): a button that opens a `Popover` with a
`Calendar`. Each day shows how many orders are still unplanned (a count) and how many routes it
has (a dot), read from `GET /api/plan/counts` for the days the calendar shows. Choosing a day
asks the page to go to it.
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy.Plan as Words
import Html exposing (Html)
import Json.Decode as D
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.Icon as Icon
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme as Theme
import Time


type alias Count =
    { day : String, unplanned : Int, routes : Int }


type alias Model =
    { calendar : Calendar.State
    , popover : Popover.State
    , counts : Remote (List Count)
    , depot : Maybe Int
    }


type Msg
    = CalendarMsg Calendar.Msg
    | PopoverMsg Popover.Msg
    | GotCounts { from : Date, to : Date } (Result Failure (List Count))
    | Retry


{-| The chosen day (`date`, an ISO text), today in the person's zone and the depot the counts are for.
-}
init : { a | zone : Time.Zone, now : Time.Posix } -> String -> Maybe Int -> ( Model, Cmd Msg )
init clock date depot =
    let
        today =
            Date.fromPosix clock.zone clock.now

        calendar =
            Calendar.init "plan-calendar"
                |> Calendar.setToday today
                |> (\c -> Date.fromIso date |> Maybe.map (\d -> Calendar.setValue (Just d) c |> Calendar.showDate d) |> Maybe.withDefault c)
    in
    ( { calendar = calendar
      , popover = Popover.init "plan-calendar-popover" |> Popover.setInitialFocus [ "plan-calendar" ]
      , counts = Remote.Loading
      , depot = depot
      }
    , loadCounts depot (Calendar.visibleRange calendar)
    )


loadCounts : Maybe Int -> { from : Date, to : Date } -> Cmd Msg
loadCounts depot window =
    let
        span =
            Date.toIso window.from

        end =
            Date.toIso window.to
    in
    Api.get
        ("/api/plan/counts?from=" ++ span ++ "&to=" ++ end ++ (Maybe.map (\d -> "&depot=" ++ String.fromInt d) depot |> Maybe.withDefault ""))
        (D.list (D.map3 Count (D.field "day" D.string) (D.field "unplanned" D.int) (D.field "routes" D.int)))
        (GotCounts window)


{-| A choice of a day answers with its address; a month shown asks for its counts.
-}
update : Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update msg model =
    case msg of
        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar

                shown =
                    Calendar.visibleRange calendar

                chosen =
                    if Calendar.value calendar /= Calendar.value model.calendar then
                        Calendar.value calendar

                    else
                        Nothing
            in
            case chosen of
                Just day ->
                    let
                        ( popover, popCmd ) =
                            Popover.close model.popover
                    in
                    ( { model | calendar = calendar, popover = popover }
                    , Cmd.batch [ Cmd.map CalendarMsg cmd, Cmd.map PopoverMsg popCmd ]
                    , Just (Date.toIso day)
                    )

                Nothing ->
                    if shown /= Calendar.visibleRange model.calendar then
                        ( { model | calendar = calendar, counts = Remote.refresh model.counts }
                        , Cmd.batch [ Cmd.map CalendarMsg cmd, loadCounts model.depot shown ]
                        , Nothing
                        )

                    else
                        ( { model | calendar = calendar }, Cmd.map CalendarMsg cmd, Nothing )

        PopoverMsg inner ->
            let
                ( popover, cmd ) =
                    Popover.update inner model.popover
            in
            ( { model | popover = popover }, Cmd.map PopoverMsg cmd, Nothing )

        GotCounts window result ->
            if window == Calendar.visibleRange model.calendar then
                ( { model | counts = Remote.settle model.counts (Result.mapError Api.failureProblem result) }, Cmd.none, Nothing )

            else
                ( model, Cmd.none, Nothing )

        Retry ->
            ( { model | counts = Remote.refresh model.counts }
            , loadCounts model.depot (Calendar.visibleRange model.calendar)
            , Nothing
            )


view : Context -> Model -> Html Msg
view ctx model =
    let
        word =
            Words.word ctx.locale

        marks counts =
            List.concatMap (marker ctx) counts
    in
    Popover.view PopoverMsg
        [ Popover.icon Icon.calendar
        , Popover.title (word "chooseDay")
        , Popover.closeButton
        , Popover.trigger [ Button.secondary ]
        , Popover.settings ctx.settings
        ]
        model.popover
        (word "chooseDay")
        [ Calendar.view CalendarMsg
            [ Calendar.remote (Remote.map marks model.counts)
            , Calendar.onRetry Retry
            , Calendar.todayButton
            , Calendar.ariaLabel (word "chooseDay")
            , Calendar.settings ctx.settings
            ]
            model.calendar
        ]


marker : Context -> Count -> List Calendar.Marker
marker ctx count =
    case Date.fromIso count.day of
        Nothing ->
            []

        Just day ->
            List.filterMap identity
                [ if count.unplanned > 0 then
                    Just (Calendar.count day count.unplanned (Words.unplannedMark ctx.locale count.unplanned))

                  else
                    Nothing
                , if count.routes > 0 then
                    Just (Calendar.dot day Theme.Primary (Words.routesMark ctx.locale count.routes))

                  else
                    Nothing
                ]
