module Api.Dashboard exposing (Day, Free, Meeting, NoRoom, Requests, RoomsNow, Site, Team, TeamMember, Weeks, count, focus, meetings, nextFree, noRoom, requests, roomsNow, sites, team, tile, weeks)

{-| `GET api/dashboard/<tile>`: one small answer for each tile, so one that fails leaves the others alone.
-}

import Api exposing (Failure)
import Json.Decode as Decode exposing (Decoder)
import Klar.Date as Date exposing (Date)
import Url.Builder as Builder


type alias Meeting =
    { calendarId : String, eventId : String, startMs : Int, endMs : Int, title : String, location : String }


type alias NoRoom =
    { count : Int, items : List Meeting }


type alias Free =
    { span : Maybe { startMs : Int, endMs : Int }, days : Int }


type alias Day =
    { date : Date, minutes : Int }


type alias Weeks =
    { items : List Day, thisWeek : String }


type alias TeamMember =
    { email : String, name : String, minutes : Int }


type alias Team =
    { items : List TeamMember, over : Int, limitMinutes : Int }


type alias RoomsNow =
    { inUse : Int, rooms : Int }


type alias Requests =
    { count : Int, oldestDays : Int, late : Bool }


type alias Site =
    { id : String, name : String, booked : Int, bookable : Int }


{-| Asks for a tile by its name in the address, in the zone the person looks from.
-}
tile : String -> String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
tile zone name decoder =
    Api.call { method = "GET", path = Builder.relative [ "api", "dashboard", name ] [ Builder.string "zone" zone ], key = Nothing, body = Nothing } decoder


count : Decoder Int
count =
    Decode.field "count" Decode.int


focus : Decoder Int
focus =
    Decode.field "minutes" Decode.int


meetings : Decoder (List Meeting)
meetings =
    Decode.field "items" (Decode.list meeting)


meeting : Decoder Meeting
meeting =
    Decode.map6 Meeting
        (Decode.field "calendarId" Decode.string)
        (Decode.field "eventId" Decode.string)
        (Decode.field "startMs" Decode.int)
        (Decode.field "endMs" Decode.int)
        (Decode.field "title" Decode.string)
        (Decode.field "location" Decode.string)


noRoom : Decoder NoRoom
noRoom =
    Decode.map2 NoRoom count meetings


nextFree : Decoder Free
nextFree =
    Decode.map2 Free
        (Decode.field "free" (Decode.nullable (Decode.map2 (\from to -> { startMs = from, endMs = to }) (Decode.field "startMs" Decode.int) (Decode.field "endMs" Decode.int))))
        (Decode.field "days" Decode.int)


weeks : Decoder Weeks
weeks =
    Decode.map2 Weeks
        (Decode.field "items" (Decode.list (Decode.map2 Day (Decode.field "date" (Decode.string |> Decode.andThen (Date.fromIso >> Maybe.map Decode.succeed >> Maybe.withDefault (Decode.fail "not a date")))) (Decode.field "minutes" Decode.int))))
        (Decode.field "thisWeek" Decode.string)


team : Decoder Team
team =
    Decode.map3 Team
        (Decode.field "items" (Decode.list (Decode.map3 TeamMember (Decode.field "email" Decode.string) (Decode.field "name" Decode.string) (Decode.field "minutes" Decode.int))))
        (Decode.field "over" Decode.int)
        (Decode.field "limitMinutes" Decode.int)


roomsNow : Decoder RoomsNow
roomsNow =
    Decode.map2 RoomsNow (Decode.field "inUse" Decode.int) (Decode.field "rooms" Decode.int)


requests : Decoder Requests
requests =
    Decode.map3 Requests count (Decode.field "oldestDays" Decode.int) (Decode.field "late" Decode.bool)


sites : Decoder (List Site)
sites =
    Decode.field "items"
        (Decode.list
            (Decode.map4 Site
                (Decode.field "id" Decode.string)
                (Decode.field "name" Decode.string)
                (Decode.field "bookedMinutes" Decode.int)
                (Decode.field "bookableMinutes" Decode.int)
            )
        )
