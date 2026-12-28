module TimeGridNamesTest exposing (suite)

{-| The stable names and ids of the events of `Klar.TimeGrid` (its module docs,
"Stable names and ids"): applications' browser tests find events by them, so a
change here is a breaking change. Pins the id (percent-encoded key), the order of
the parts of the name, and the words of both languages, in the hours and in a month.
-}

import Expect
import Html.Attributes as Attr
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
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


monday : Date
monday =
    date 2026 12 14


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


ids : Ids String
ids =
    Ids.string


english : Settings
english =
    Settings.default |> Settings.withZone Time.utc


norwegian : Settings
norwegian =
    Settings.withLocale Locale.nb english


week : TimeGrid.State
week =
    TimeGrid.init "bookings" |> TimeGrid.showDate monday


month : TimeGrid.State
month =
    TimeGrid.init "plan" |> TimeGrid.showDate monday |> TimeGrid.setSpan (TimeGrid.month Time.Mon)


render : Settings -> List (TimeGrid.Attribute String Msg) -> List (TimeGrid.Event String) -> TimeGrid.State -> Query.Single Msg
render s attributes events current =
    TimeGrid.view GridMsg
        (TimeGrid.settings s
            :: TimeGrid.hours { from = 8, to = 12 }
            :: TimeGrid.slotMinutes 15
            :: TimeGrid.remote ids (TimeGrid.visibleRange current) (Remote.Loaded events)
            :: attributes
        )
        current
        |> Query.fromHtml


standup : List TimeGrid.EventAttribute -> TimeGrid.Event String
standup =
    TimeGrid.event "b 17" { title = "Standup", when = TimeGrid.Timed { start = utc monday 9 0, end = utc monday 9 15 } }


everyWord : List TimeGrid.EventAttribute
everyWord =
    [ TimeGrid.detail "Kari", TimeGrid.tentative, TimeGrid.declined, TimeGrid.cancelled, TimeGrid.locked, TimeGrid.pending ]


offsite : TimeGrid.Event String
offsite =
    TimeGrid.event "c" { title = "Offsite", when = TimeGrid.AllDay { from = monday, to = Date.addDays 2 monday } } [ TimeGrid.tentative ]


label : String -> S.Selector
label value =
    S.attribute (Attr.attribute "aria-label" value)


suite : Test
suite =
    describe "TimeGrid stable names and ids"
        [ test "the id is the grid's id, -event- and the percent-encoded key" <|
            \_ ->
                render english [] [ standup [] ] week
                    |> Query.findAll [ S.id "bookings-event-b%2017", S.tag "button" ]
                    |> Query.count (Expect.equal 1)
        , test "a locked event: title, day, time, read only" <|
            \_ ->
                render english [] [ standup [ TimeGrid.locked ] ] week
                    |> Query.find [ S.id "bookings-event-b%2017" ]
                    |> Query.has [ label "Standup, Monday 14 December, 09:00 to 09:15, read only" ]
        , test "the same in Norwegian" <|
            \_ ->
                render norwegian [] [ standup [ TimeGrid.locked ] ] week
                    |> Query.find [ S.id "bookings-event-b%2017" ]
                    |> Query.has [ label "Standup, mandag 14. desember, 09:00 til 09:15, skrivebeskyttet" ]
        , test "every part in its order" <|
            \_ ->
                render english [] [ standup everyWord ] week
                    |> Query.find [ S.id "bookings-event-b%2017" ]
                    |> Query.has [ label "Standup, Monday 14 December, 09:00 to 09:15, Kari, tentative, declined, cancelled, read only, saving" ]
        , test "every part in its order, in Norwegian" <|
            \_ ->
                render norwegian [] [ standup everyWord ] week
                    |> Query.find [ S.id "bookings-event-b%2017" ]
                    |> Query.has [ label "Standup, mandag 14. desember, 09:00 til 09:15, Kari, foreløpig, avslått, avlyst, skrivebeskyttet, lagrer" ]
        , test "the resource comes after the time, before the detail" <|
            \_ ->
                render english
                    [ TimeGrid.resources Ids.string [ { id = "r1", label = "Room 1" } ] ]
                    [ standup [ TimeGrid.resource Ids.string "r1", TimeGrid.detail "Kari" ] ]
                    week
                    |> Query.find [ S.id "bookings-event-b%2017" ]
                    |> Query.has [ label "Standup, Monday 14 December, 09:00 to 09:15, Room 1, Kari" ]
        , test "an all-day event over days in the hours" <|
            \_ ->
                render english [] [ offsite ] week
                    |> Query.find [ S.id "bookings-event-c" ]
                    |> Query.has [ label "Offsite, Monday 14 December to Wednesday 16 December, all day, tentative" ]
        , test "an all-day event over days in a month, both languages" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        render english [] [ offsite ] month
                            |> Query.find [ S.id "plan-event-c" ]
                            |> Query.has [ S.tag "button", label "Offsite, Monday 14 December to Wednesday 16 December, all day, tentative" ]
                    , \_ ->
                        render norwegian [] [ offsite ] month
                            |> Query.find [ S.id "plan-event-c" ]
                            |> Query.has [ label "Offsite, mandag 14. desember til onsdag 16. desember, hele dagen, foreløpig" ]
                    ]
                    ()
        ]
