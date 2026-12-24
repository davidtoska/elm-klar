module Page.Reports.Frame exposing (Msg, State, init, open, query, queueId, update, view)

{-| What the two reports share (screens 23 and 24): a period with quick choices (at most 731
days), a queue filter, and the address that keeps both (`?from=&to=&queue=`), so a report can
be linked and Back restores it. A change of the period or the queue is an address change: the
report loads when the address is entered.
-}

import Api.Tickets exposing (QueueInfo)
import Copy
import Html exposing (Html)
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Layout as Layout
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)


type alias State =
    { picker : DateRangePicker.State
    , queue : String
    , select : Select.State String
    , queues : List QueueInfo
    }


type Msg
    = PickerMsg DateRangePicker.Msg
    | QueueMsg (Select.Msg String)


init : String -> State
init id =
    { picker = DateRangePicker.init id, queue = "all", select = Select.init "report-queue" |> Select.setValue (Just "all"), queues = [] }


limits : Settings -> List (DateRangePicker.Attribute msg)
limits settings =
    List.filterMap identity
        [ Just (DateRangePicker.settings settings)
        , Maybe.map DateRangePicker.max (Settings.today settings)
        , Just (DateRangePicker.maxRangeDays 731)
        ]


{-| The address the person is on: what the period and the queue say, as the server reads it.
-}
query : State -> String
query state =
    String.join "&"
        (List.filterMap identity
            [ DateRangePicker.value state.picker
                |> Maybe.map (\( from, to ) -> "from=" ++ Date.toIso from ++ "&to=" ++ Date.toIso to)
            , if state.queue == "all" then
                Nothing

              else
                Just ("queue=" ++ state.queue)
            ]
        )


queueId : State -> Maybe Int
queueId state =
    String.toInt state.queue


{-| Enter a report with the query of its address. Without a period the last 30 days.
-}
open : Settings -> List QueueInfo -> String -> State -> State
open settings queues address state =
    let
        pairs =
            String.split "&" address
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Just ( name, value )

                            _ ->
                                Nothing
                    )

        pick name =
            List.filter (\( n, _ ) -> n == name) pairs |> List.head |> Maybe.map Tuple.second

        period =
            case ( pick "from" |> Maybe.andThen Date.fromIso, pick "to" |> Maybe.andThen Date.fromIso ) of
                ( Just from, Just to ) ->
                    Just ( from, to )

                _ ->
                    Settings.today settings |> Maybe.map (\today -> ( Date.addDays -29 today, today ))

        queue =
            pick "queue" |> Maybe.withDefault "all"
    in
    { state
        | picker = DateRangePicker.setValue period state.picker |> DateRangePicker.setLimits (limits settings)
        , queue = queue
        , select = Select.setValue (Just queue) state.select
        , queues = queues
    }


{-| The new address query when the period or the queue changed.
-}
update : Settings -> Msg -> State -> ( State, Cmd Msg, Maybe String )
update settings msg state =
    case msg of
        PickerMsg inner ->
            let
                ( picker, cmd ) =
                    DateRangePicker.update inner state.picker

                next =
                    { state | picker = picker }
            in
            ( next
            , Cmd.map PickerMsg cmd
            , if DateRangePicker.value picker /= DateRangePicker.value state.picker && DateRangePicker.value picker /= Nothing then
                Just (query next)

              else
                Nothing
            )

        QueueMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner state.select

                next =
                    { state | select = select, queue = Select.value select |> Maybe.withDefault "all" }
            in
            ( next
            , Cmd.map QueueMsg cmd
            , if next.queue /= state.queue then
                Just (query next)

              else
                Nothing
            )


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.grid [ Layout.gap 4, Layout.minColumn 240, Layout.id "report-frame" ]
        [ DateRangePicker.view PickerMsg
            (DateRangePicker.label (Copy.p l "Periode" "Period") :: limits settings)
            state.picker
        , Select.view QueueMsg
            [ Select.settings settings
            , Select.label (Copy.p l "Kø" "Queue")
            , Select.options
                (Select.option "all" (Copy.p l "Alle køer" "All queues")
                    :: List.map (\q -> Select.option (String.fromInt q.id) q.name) state.queues
                )
            ]
            state.select
        ]
