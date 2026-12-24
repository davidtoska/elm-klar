module Api.Sla exposing (Calendar, Holiday, Period, Plan, Target, calendar, calendars, encodeCalendar, encodePlan, plan, plans, recalculated)

{-| The SLA administration on the wire: plans with their targets, and calendars with
weekly hours and holidays. Every write carries the version it was made from.
-}

import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Date as Date exposing (Date)


{-| The targets of one priority, in business minutes of the plan's calendar.
-}
type alias Target =
    { priority : String, first : Int, next : Int, resolution : Int }


{-| `matchPlan` is an organisation plan or empty, `matchQueue` a queue or nothing: both
empty match every ticket.
-}
type alias Plan =
    { id : Int
    , name : String
    , calendarId : Int
    , calendarName : String
    , matchPlan : String
    , matchQueue : Maybe Int
    , active : Bool
    , version : Int
    , targets : List Target
    }


{-| One opening period of a weekday (1 is Monday), in minutes after midnight; 1440 is the
midnight that ends the day.
-}
type alias Period =
    { weekday : Int, open : Int, close : Int }


type alias Holiday =
    { date : Date, name : String }


type alias Calendar =
    { id : Int, name : String, zone : String, version : Int, hours : List Period, holidays : List Holiday }


plan : Decoder Plan
plan =
    D.map8 (\id name calendarId calendarName matchPlan matchQueue active version -> Plan id name calendarId calendarName matchPlan matchQueue active version)
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "calendarId" D.int)
        (D.field "calendarName" D.string)
        (D.field "matchPlan" D.string)
        (D.field "matchQueueId" (D.nullable D.int))
        (D.field "active" D.bool)
        (D.field "version" D.int)
        |> D.andThen (\make -> D.map make (D.field "targets" (D.list target)))


target : Decoder Target
target =
    D.map4 Target
        (D.field "priority" D.string)
        (D.field "firstResponseMinutes" D.int)
        (D.field "nextResponseMinutes" D.int)
        (D.field "resolutionMinutes" D.int)


plans : Decoder (List Plan)
plans =
    D.field "items" (D.list plan)


calendar : Decoder Calendar
calendar =
    D.map6 Calendar
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "zone" D.string)
        (D.field "version" D.int)
        (D.field "hours" (D.list (D.map3 Period (D.field "weekday" D.int) (D.field "openMinute" D.int) (D.field "closeMinute" D.int))))
        (D.field "holidays" (D.list (D.map2 Holiday (D.field "date" date) (D.field "name" D.string))))


date : Decoder Date
date =
    D.string
        |> D.andThen
            (\text ->
                case Date.fromIso text of
                    Just day ->
                        D.succeed day

                    Nothing ->
                        D.fail ("not a date: " ++ text)
            )


calendars : Decoder (List Calendar)
calendars =
    D.field "items" (D.list calendar)


{-| How many active tickets a recalculation covered, and how many it moved.
-}
recalculated : Decoder { active : Int, changed : Int }
recalculated =
    D.map2 (\active changed -> { active = active, changed = changed }) (D.field "active" D.int) (D.field "changed" D.int)


encodePlan : Plan -> E.Value
encodePlan p =
    E.object
        [ ( "name", E.string p.name )
        , ( "calendarId", E.int p.calendarId )
        , ( "matchPlan", E.string p.matchPlan )
        , ( "matchQueueId", p.matchQueue |> Maybe.map E.int |> Maybe.withDefault E.null )
        , ( "active", E.bool p.active )
        , ( "version", E.int p.version )
        , ( "targets"
          , E.list
                (\t ->
                    E.object
                        [ ( "priority", E.string t.priority )
                        , ( "firstResponseMinutes", E.int t.first )
                        , ( "nextResponseMinutes", E.int t.next )
                        , ( "resolutionMinutes", E.int t.resolution )
                        ]
                )
                p.targets
          )
        ]


encodeCalendar : { hours : List Period, holidays : List Holiday, version : Int } -> E.Value
encodeCalendar c =
    E.object
        [ ( "hours", E.list (\h -> E.object [ ( "weekday", E.int h.weekday ), ( "openMinute", E.int h.open ), ( "closeMinute", E.int h.close ) ]) c.hours )
        , ( "holidays", E.list (\h -> E.object [ ( "date", E.string (Date.toIso h.date) ), ( "name", E.string h.name ) ]) c.holidays )
        , ( "version", E.int c.version )
        ]
