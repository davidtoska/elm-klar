module TimeGridOutsideTest exposing (suite)

{-| The time grid draws no toolbar in any span: the application's own buttons call
`showPrevious`, `showNext` and `showDate`, and the grid shows the period they set
(the month's grid is named with its month).
-}

import Expect
import Html.Attributes as Attr
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S
import Time


type Msg
    = GridMsg TimeGrid.Msg


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


settings : Settings
settings =
    Settings.default
        |> Settings.withZone Time.utc
        |> Settings.withNow (Time.millisToPosix (Date.toEpochDay (date 2026 3 4) * 86400000))


grid : TimeGrid.Span -> TimeGrid.State
grid span =
    TimeGrid.init "plan" |> TimeGrid.showDate (date 2026 3 4) |> TimeGrid.setSpan span


render : TimeGrid.State -> Query.Single Msg
render current =
    TimeGrid.view GridMsg
        [ TimeGrid.settings settings
        , TimeGrid.ariaLabel "Plan"
        , TimeGrid.remote Ids.string (TimeGrid.visibleRange current) (Remote.Loaded [])
        ]
        current
        |> Query.fromHtml


monthName : TimeGrid.State -> Expect.Expectation
monthName current =
    render current
        |> Query.find [ S.attribute (Attr.attribute "role" "grid") ]
        |> Query.has [ S.attribute (Attr.attribute "aria-label" "Plan, April 2026") ]


suite : Test
suite =
    describe "Klar.TimeGrid driven from outside"
        [ describe "no toolbar"
            (List.map
                (\( name, span ) ->
                    test ("an empty " ++ name ++ " draws no button") <|
                        \_ ->
                            render (grid span)
                                |> Query.findAll [ S.tag "button" ]
                                |> Query.count (Expect.equal 0)
                )
                [ ( "day", TimeGrid.day ), ( "week", TimeGrid.week Time.Mon ), ( "month", TimeGrid.month Time.Mon ) ]
            )
        , describe "the month the application sets"
            [ test "showNext shows the next month" <|
                \_ -> monthName (TimeGrid.showNext (grid (TimeGrid.month Time.Mon)))
            , test "showDate shows the month of the date" <|
                \_ -> monthName (TimeGrid.showDate (date 2026 4 20) (grid (TimeGrid.month Time.Mon)))
            , test "showPrevious goes back by a month" <|
                \_ ->
                    TimeGrid.showDate (date 2026 5 31) (grid (TimeGrid.month Time.Mon))
                        |> TimeGrid.showPrevious
                        |> monthName
            ]
        ]
