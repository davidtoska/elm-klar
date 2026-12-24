module Page.Maintenance.Calendar exposing (Model, Msg, failure, init, open, reload, update, view)

{-| The Calendar tab of the maintenance screen (D6): two months with the number of plans that fall
due on a day and a dot on the days a vehicle is in the workshop. A day narrows the table under it
to what touches that day. The marks and the table are one answer of the server.
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy.Maintenance as Words
import Copy.WorkOrders as OrderWords
import Html exposing (Html)
import Json.Decode as D
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


type alias Item =
    { key : String
    , kind : String
    , plate : String
    , title : String
    , fromOn : String
    , toOn : String
    , orderId : Maybe Int
    , vehicleId : Int
    , status : String
    }


type alias Day =
    { day : Date, due : Int, workshop : Int }


type alias Answer =
    { days : List Day, items : List Item }


type alias Model =
    { calendar : Calendar.State
    , answer : Remote Answer
    , table : Table.State String
    }


type Msg
    = CalendarMsg Calendar.Msg
    | Got { from : Date, to : Date } (Result Failure Answer)
    | Retry
    | AllDays
    | TableMsg Table.Msg


init : Model
init =
    { calendar = Calendar.init "maintenance-calendar" |> Calendar.setMonths 2
    , answer = Remote.NotAsked
    , table = Table.init "maintenance-calendar-table"
    }


{-| The tab is shown: the first time it opens on the month of today and asks for its marks.
-}
open : Context -> Model -> ( Model, Cmd Msg )
open ctx model =
    if model.answer == Remote.NotAsked then
        let
            today =
                Date.fromPosix (Settings.zone ctx.settings) ctx.now

            calendar =
                model.calendar |> Calendar.setToday today |> Calendar.showDate today
        in
        ( { model | calendar = calendar, answer = Remote.Loading }, load calendar )

    else
        ( model, Cmd.none )


{-| Ask again for the months on screen, if the tab has been open.
-}
reload : Model -> ( Model, Cmd Msg )
reload model =
    if model.answer == Remote.NotAsked then
        ( model, Cmd.none )

    else
        ( { model | answer = Remote.refresh model.answer }, load model.calendar )


load : Calendar.State -> Cmd Msg
load calendar =
    let
        shown =
            Calendar.visibleRange calendar
    in
    Api.get ("/api/maintenance/calendar?from=" ++ Date.toIso shown.from ++ "&to=" ++ Date.toIso shown.to) decoder (Got shown)


decoder : D.Decoder Answer
decoder =
    D.map2 Answer
        (D.field "days" (D.list (D.map3 Day (D.field "day" D.string |> D.andThen date) (D.field "due" D.int) (D.field "workshop" D.int))))
        (D.field "items" (D.list itemDecoder))


date : String -> D.Decoder Date
date text =
    Date.fromIso text |> Maybe.map D.succeed |> Maybe.withDefault (D.fail ("not a date: " ++ text))


itemDecoder : D.Decoder Item
itemDecoder =
    D.map8 Item
        (D.field "key" D.string)
        (D.field "kind" D.string)
        (D.field "plate" D.string)
        (D.field "title" D.string)
        (D.field "fromOn" D.string)
        (D.field "toOn" D.string)
        (D.field "orderId" (D.nullable D.int))
        (D.field "vehicleId" D.int)
        |> D.andThen (\item -> D.map item (D.field "status" D.string))


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar

                next =
                    { model | calendar = calendar }
            in
            if Calendar.visibleRange calendar /= Calendar.visibleRange model.calendar then
                ( { next | answer = Remote.Loading }, Cmd.batch [ Cmd.map CalendarMsg cmd, load calendar ] )

            else
                ( next, Cmd.map CalendarMsg cmd )

        Got shown result ->
            if shown == Calendar.visibleRange model.calendar then
                ( { model | answer = Remote.settle model.answer (Result.mapError Api.failureProblem result) }, Cmd.none )

            else
                ( model, Cmd.none )

        Retry ->
            ( { model | answer = Remote.refresh model.answer }, Cmd.batch [ load model.calendar, Cmd.map CalendarMsg (Calendar.focus model.calendar) ] )

        AllDays ->
            ( { model | calendar = Calendar.clear model.calendar }, Cmd.map CalendarMsg (Calendar.focus model.calendar) )

        TableMsg inner ->
            Table.update inner model.table |> Tuple.mapBoth (\t -> { model | table = t }) (Cmd.map TableMsg)


view : Context -> Model -> Html Msg
view ctx model =
    let
        word =
            Words.word ctx.locale

        marks day =
            List.filterMap identity
                [ if day.due > 0 then
                    Just (Calendar.count day.day day.due (word "marksDue" ++ ": " ++ String.fromInt day.due))

                  else
                    Nothing
                , if day.workshop > 0 then
                    Just (Calendar.dot day.day Theme.Warning (word "marksWorkshop" ++ ": " ++ String.fromInt day.workshop))

                  else
                    Nothing
                ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view []
            [ Layout.stack [ Layout.gap 3 ]
                [ Calendar.view CalendarMsg
                    [ Calendar.remote (Remote.map (.days >> List.concatMap marks) model.answer)
                    , Calendar.onRetry Retry
                    , Calendar.todayButton
                    , Calendar.weekNumbers
                    , Calendar.ariaLabel (word "tabCalendar")
                    , Calendar.settings ctx.settings
                    ]
                    model.calendar
                , Text.muted (word "calendarLegend")
                ]
            ]
        , case Calendar.value model.calendar of
            Just day ->
                Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
                    [ Text.strong (Ui.dateText ctx.settings (Date.toIso day))
                    , Button.view [ Button.secondary, Button.small, Button.id "maintenance-all-days", Button.onClick AllDays, Button.settings ctx.settings ] (word "allDays")
                    ]

            Nothing ->
                Text.strong (word "allDays")
        , itemTable ctx model
        ]


itemTable : Context -> Model -> Html Msg
itemTable ctx model =
    let
        word =
            Words.word ctx.locale

        touches item =
            case Calendar.value model.calendar |> Maybe.map Date.toIso of
                Just day ->
                    item.fromOn <= day && day <= item.toOn

                Nothing ->
                    True

        days item =
            if item.fromOn == item.toOn then
                Ui.dateText ctx.settings item.fromOn

            else
                Ui.dateText ctx.settings item.fromOn ++ " – " ++ Ui.dateText ctx.settings item.toOn

        state item =
            case ( item.kind, item.status ) of
                ( "plan", "overdue" ) ->
                    ( Theme.Danger, word "overdue" )

                ( "plan", _ ) ->
                    ( Theme.Neutral, word "due" )

                ( _, "done" ) ->
                    ( Theme.Success, OrderWords.statusName ctx.locale item.status )

                ( _, "in_progress" ) ->
                    ( Theme.Info, OrderWords.statusName ctx.locale item.status )

                _ ->
                    ( Theme.Warning, OrderWords.statusName ctx.locale item.status )

        target item =
            case item.orderId of
                Just id ->
                    Link.internal ("/work-orders/" ++ String.fromInt id)

                Nothing ->
                    Link.internal ("/vehicles/" ++ String.fromInt item.vehicleId)

        kind item =
            if item.kind == "plan" then
                word "plan"

            else
                OrderWords.word ctx.locale "title"
    in
    Table.view TableMsg
        [ Table.remote (Remote.map (.items >> List.filter touches) model.answer)
        , Table.rowId Ids.string .key
        , Table.rowLabel (\i -> i.plate ++ " " ++ i.title)
        , Table.columns
            [ Table.text (Table.columnId "days") (word "days") days [ Table.minWidth 130, Table.sortText .fromOn ]
            , Table.text (Table.columnId "plate") (word "vehicle") .plate [ Table.minWidth 100 ]
            , Table.link (Table.columnId "title") (word "what") { text = .title, target = target } [ Table.minWidth 180 ]
            , Table.text (Table.columnId "kind") (word "kind") kind []
            , Table.status (Table.columnId "status") (word "status") state []
            ]
        , Table.ariaLabel (word "tabCalendar")
        , Table.emptyState [ EmptyState.title (word "emptyDay") ]
        , Table.onRetry Retry
        , Table.settings ctx.settings
        ]
        model.table
