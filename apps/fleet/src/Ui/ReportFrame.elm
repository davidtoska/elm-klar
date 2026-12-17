module Ui.ReportFrame exposing (Frame, Msg, State, Step, init, open, query, update, view)

{-| What both reports share (plan screens 25 and 26): the period with its quick choices, the
depot, and the grouping. The query lives in the address: a control that changes writes a new
address and the page reads it back when it is entered, so the screen can be linked and reloaded.
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy.Reports as Words
import Html exposing (Html)
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings


type alias Frame =
    { from : String, to : String, depot : Int, group : String }


type alias State =
    { frame : Frame
    , range : DateRangePicker.State
    , depot : Select.State Int
    , depots : Remote (List Api.Depot)
    }


type Msg
    = RangeMsg DateRangePicker.Msg
    | DepotMsg (Select.Msg Int)
    | GotDepots (Result Failure (List Api.Depot))


init : String -> State
init id =
    { frame = { from = "", to = "", depot = 0, group = "" }
    , range = DateRangePicker.init (id ++ "-period")
    , depot = Select.init (id ++ "-depot") |> Select.setValue (Just 0)
    , depots = Remote.NotAsked
    }


{-| The frame of an address: the period (the last 30 days when there is none), the depot and the
grouping (the page's own first one when there is none).
-}
open : Context -> String -> String -> State -> ( State, Cmd Msg )
open ctx text fallback state =
    let
        pairs =
            String.split "&" text
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ k, v ] ->
                                Just ( k, v )

                            _ ->
                                Nothing
                    )

        find key =
            List.filter (\( k, _ ) -> k == key) pairs |> List.head |> Maybe.map Tuple.second

        today =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now

        to =
            find "to" |> Maybe.andThen Date.fromIso |> Maybe.withDefault today

        from =
            find "from" |> Maybe.andThen Date.fromIso |> Maybe.withDefault (Date.addDays -29 to)

        frame =
            { from = Date.toIso from
            , to = Date.toIso to
            , depot = find "depot" |> Maybe.andThen String.toInt |> Maybe.withDefault 0
            , group = find "group" |> Maybe.withDefault fallback
            }
    in
    ( { state
        | frame = frame
        , range = DateRangePicker.setValue (Just ( from, to )) state.range
        , depot = Select.setValue (Just frame.depot) state.depot
        , depots = Remote.refresh state.depots
      }
    , Api.get "/api/depots" Api.depotsDecoder GotDepots
    )


{-| The address text of a frame: the same parameters the server takes (no depot means all).
-}
query : Frame -> String
query frame =
    String.join "&"
        (List.filterMap identity
            [ Just ("from=" ++ frame.from)
            , Just ("to=" ++ frame.to)
            , if frame.depot > 0 then
                Just ("depot=" ++ String.fromInt frame.depot)

              else
                Nothing
            , Just ("group=" ++ frame.group)
            ]
        )


type alias Step =
    { state : State, cmd : Cmd Msg, changed : Maybe Frame, failed : Maybe Failure }


{-| A step: the new state and the frame to go to when a control changed it, and a failure of the depot list.
-}
update : Msg -> State -> Step
update msg state =
    case msg of
        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner state.range

                frame =
                    state.frame

                changed =
                    case DateRangePicker.value range of
                        Just ( a, b ) ->
                            if Date.toIso a /= frame.from || Date.toIso b /= frame.to then
                                Just { frame | from = Date.toIso a, to = Date.toIso b }

                            else
                                Nothing

                        Nothing ->
                            Nothing
            in
            { state = { state | range = range }, cmd = Cmd.map RangeMsg cmd, changed = changed, failed = Nothing }

        DepotMsg inner ->
            let
                ( depot, cmd ) =
                    Select.update inner state.depot

                chosen =
                    Select.value depot |> Maybe.withDefault 0

                frame =
                    state.frame
            in
            { state = { state | depot = depot }
            , cmd = Cmd.map DepotMsg cmd
            , changed =
                if chosen /= frame.depot then
                    Just { frame | depot = chosen }

                else
                    Nothing
            , failed = Nothing
            }

        GotDepots result ->
            { state = { state | depots = Remote.settle state.depots (Result.mapError Api.failureProblem result) }
            , cmd = Cmd.none
            , changed = Nothing
            , failed =
                case result of
                    Err f ->
                        Just f

                    Ok _ ->
                        Nothing
            }


view : Context -> (Msg -> msg) -> State -> Html msg
view ctx toMsg state =
    let
        word =
            Words.word ctx.locale

        today =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now

        presets =
            [ DateRangePicker.preset (word "last30") (Date.addDays -29 today) today
            , DateRangePicker.preset (word "quarter") (Date.startOfQuarter today) today
            , DateRangePicker.preset (word "year") (Date.startOfYear today) today
            ]
    in
    Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignEnd ]
        [ DateRangePicker.view (RangeMsg >> toMsg)
            [ DateRangePicker.label (word "period")
            , DateRangePicker.presets presets
            , DateRangePicker.maxRangeDays 750
            , DateRangePicker.settings ctx.settings
            ]
            state.range
        , Select.view (DepotMsg >> toMsg)
            [ Select.label (word "depot")
            , Select.options
                (Select.option 0 (word "allDepots")
                    :: (Remote.toMaybe state.depots |> Maybe.withDefault [] |> List.map (\d -> Select.option d.id d.name))
                )
            , Select.settings ctx.settings
            ]
            state.depot
        ]
