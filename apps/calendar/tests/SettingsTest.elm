module SettingsTest exposing (suite)

{-| The length of a new event, the person's working hours as the grid takes them, and the week that
starts on a Sunday.
-}

import Api.Settings exposing (eventMinutes)
import Expect
import Klar.Date as Date
import Klar.TimeGrid as TimeGrid
import Page.Calendar.Narrow as Narrow
import Page.Calendar.Range as Range
import Page.Calendar.WorkingHours as WorkingHours
import Route exposing (Mode(..))
import Test exposing (Test, describe, test)
import Time


suite : Test
suite =
    describe "Settings"
        [ test "speedy meetings end early, short ones do not" <|
            \_ ->
                List.map (eventMinutes { speedy = True }) [ 15, 25, 30, 45, 60, 90 ]
                    |> Expect.equal [ 15, 25, 25, 40, 50, 80 ]
        , test "without them the length is the person's" <|
            \_ -> List.map (eventMinutes { speedy = False }) [ 15, 30, 60 ] |> Expect.equal [ 15, 30, 60 ]
        , test "unknown hours are 08:00 to 17:00 on weekdays" <|
            \_ -> WorkingHours.bounds [] |> Expect.equal { from = 8, to = 17 }
        , test "the bounds hold the earliest and the latest, in whole hours" <|
            \_ ->
                WorkingHours.bounds [ { weekday = 1, from = "09:30", to = "15:15" }, { weekday = 2, from = "10:00", to = "24:00" } ]
                    |> Expect.equal { from = 9, to = 24 }
        , test "a row shades its own weekday" <|
            \_ ->
                WorkingHours.shades [ { weekday = 7, from = "10:00", to = "12:30" } ]
                    |> Expect.equal [ { days = [ Time.Sun ], from = 600, to = 750 } ]
        , test "a month from Sunday fetches from the Sunday before its first day" <|
            \_ -> Range.fetchRange (shown 0) |> Tuple.first |> Date.toIso |> Expect.equal "2027-02-28"
        , test "a month from Monday fetches from the Monday" <|
            \_ -> Range.fetchRange (shown 1) |> Tuple.first |> Date.toIso |> Expect.equal "2027-03-01"
        , test "a week has the days there is room for" <|
            \_ -> List.map (\width -> Narrow.columns { width = width }) [ 0, 390, 479, 480, 699, 700, 1280 ] |> Expect.equal [ 7, 1, 1, 3, 3, 7, 7 ]
        ]


shown : Int -> { mode : Mode, focus : Date.Date, grid : TimeGrid.State, weekStart : Int, narrow : Narrow.Model }
shown weekStart =
    let
        focus =
            Date.fromParts 2027 3 17 |> Maybe.withDefault (Date.fromEpochDay 0)
    in
    { mode = WeekMode
    , focus = focus
    , grid = TimeGrid.init "grid" |> TimeGrid.setSpan (Range.spanOf { weekends = True, weekStart = weekStart, columns = 7 } WeekMode) |> TimeGrid.showDate focus
    , weekStart = weekStart
    , narrow = Narrow.init
    }
