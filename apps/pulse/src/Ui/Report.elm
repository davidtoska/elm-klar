module Ui.Report exposing
    ( Msg
    , Period
    , csvHref
    , init
    , problemOf
    , replace
    , tile
    , update
    , view
    , withProblem
    , withRange
    )

{-| The frame the two reports share (X10): a `DateRangePicker` with four quick choices whose range lives in
the address (`?from=2026-11-14&to=2026-12-13`), a refusal of the server shown at the picker, the CSV address
of the same range, and the tile.
-}

import Context exposing (Out(..))
import Copy.Reports as Copy
import Dict
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat


type alias Period =
    { picker : DateRangePicker.State
    , asked : Maybe ( String, String )
    , problem : Maybe String
    }


type Msg
    = PickerMsg DateRangePicker.Msg


param : String -> String -> Maybe String
param name query =
    String.split "&" (String.dropLeft (String.length (String.filter ((==) '?') (String.left 1 query))) query)
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    [ key, value ] ->
                        if key == name then
                            Just value

                        else
                            Nothing

                    _ ->
                        Nothing
            )
        |> List.head


{-| An address with the start after the end means the same period the other way round: the picker shows its days in
order, so the report must be asked for them in order too.
-}
ordered : String -> String -> ( String, String )
ordered from to =
    case Maybe.map2 Date.compare (Date.fromIso from) (Date.fromIso to) of
        Just GT ->
            ( to, from )

        _ ->
            ( from, to )


{-| The period of an address, or the last 30 days when the address names none.
-}
init : String -> Settings -> String -> Period
init id settings query =
    let
        today =
            Settings.today settings

        asked =
            case ( param "from" query, param "to" query ) of
                ( Just from, Just to ) ->
                    Just (ordered from to)

                _ ->
                    Maybe.map (\d -> ( Date.toIso (Date.addDays -29 d), Date.toIso d )) today

        picked =
            asked
                |> Maybe.andThen (\( f, t ) -> Maybe.map2 Tuple.pair (Date.fromIso f) (Date.fromIso t))
    in
    { picker = DateRangePicker.setValue picked (DateRangePicker.init id)
    , asked = asked
    , problem = Nothing
    }


withProblem : Maybe String -> Period -> Period
withProblem problem period =
    { period | problem = problem }


{-| The range was changed by the person: the third value says a new answer is wanted.
-}
update : Settings -> Msg -> Period -> ( Period, Cmd Msg, Bool )
update settings (PickerMsg inner) period =
    let
        ( picker, cmd ) =
            DateRangePicker.update inner (DateRangePicker.setLimits (limits settings) period.picker)

        before =
            DateRangePicker.value period.picker

        after =
            DateRangePicker.value picker
    in
    case after of
        Just ( from, to ) ->
            if after /= before then
                ( { picker = picker, asked = Just ( Date.toIso from, Date.toIso to ), problem = Nothing }, Cmd.map PickerMsg cmd, True )

            else
                ( { period | picker = picker }, Cmd.map PickerMsg cmd, False )

        Nothing ->
            ( { period | picker = picker }, Cmd.map PickerMsg cmd, False )


rangeText : Period -> String
rangeText period =
    case period.asked of
        Just ( from, to ) ->
            "from=" ++ from ++ "&to=" ++ to

        Nothing ->
            ""


{-| The CSV address of the same range, for a link (the API prefix included).
-}
csvHref : String -> Period -> String
csvHref path period =
    "/api" ++ withRange (path ++ "/export.csv") period


{-| A path with the range of the period (`?from=..&to=..`), as the server reads it.
-}
withRange : String -> Period -> String
withRange path period =
    path ++ queryPart period


queryPart : Period -> String
queryPart period =
    if period.asked == Nothing then
        ""

    else
        "?" ++ rangeText period


{-| The address of the page for this range, to put in the address bar.
-}
replace : String -> Period -> List Out
replace path period =
    if period.asked == Nothing then
        []

    else
        [ Replace (path ++ "?" ++ rangeText period) ]


limits : Settings -> List (DateRangePicker.Attribute msg)
limits settings =
    List.filterMap identity
        [ Just (DateRangePicker.settings settings)
        , Maybe.map DateRangePicker.max (Settings.today settings)
        , Just (DateRangePicker.presets (presets settings))
        ]


presets : Settings -> List DateRangePicker.Preset
presets settings =
    let
        l =
            Settings.locale settings
    in
    case Settings.today settings of
        Nothing ->
            []

        Just today ->
            [ DateRangePicker.preset (Copy.preset7 l) (Date.addDays -6 today) today
            , DateRangePicker.preset (Copy.preset30 l) (Date.addDays -29 today) today
            , DateRangePicker.preset (Copy.preset90 l) (Date.addDays -89 today) today
            , DateRangePicker.preset (Copy.preset12Months l) (Date.addDays 1 (Date.addMonths -12 today)) today
            ]


view : Settings -> Period -> Html Msg
view settings period =
    DateRangePicker.view PickerMsg
        (DateRangePicker.label (Copy.periodLabel (Settings.locale settings))
            :: DateRangePicker.errorMaybe period.problem
            :: limits settings
        )
        period.picker


{-| One tile of the row above a report's chart.
-}
tile : Settings -> String -> String -> Stat.Attribute msg -> Html msg
tile settings id label content =
    Stat.view [ Stat.id id, Stat.label label, content, Stat.settings settings ]


{-| What the server said about the range (a 422 names `from`), to show at the picker.
-}
problemOf : Remote.Problem -> Maybe String
problemOf failure =
    case Dict.get "from" (KlarApi.fields failure) of
        Just message ->
            Just message

        Nothing ->
            Dict.get "to" (KlarApi.fields failure)
