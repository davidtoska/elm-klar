module Api.Settings exposing (Personal, Settings, decoder, eventMinutes, fetch, personal, save)

{-| A person's own settings (N19b): read with the session, saved with `PUT api/settings`. The
"View" menu of the calendar saves its own part of the same record.
-}

import Api exposing (Failure)
import Api.People exposing (Hour)
import Api.Write exposing (Request)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode


{-| `zone` is empty when the page follows the clock of the device, `second` when there is no
second zone. `weekStart` is 0 for Sunday and 1 for Monday.
-}
type alias Settings =
    { zone : String
    , weekStart : Int
    , minutes : Int
    , view : String
    , second : String
    , reminder : Int
    , version : Int
    }


{-| What the rest of the app needs to know: the settings, the person's working hours, and
whether the organisation shortens new events.
-}
type alias Personal =
    { settings : Settings, hours : List Hour, speedy : Bool }


decoder : Decoder Settings
decoder =
    Decode.map7 Settings
        (Decode.map2
            (\chosen name ->
                if chosen then
                    name

                else
                    ""
            )
            (Decode.field "zoneChosen" Decode.bool)
            (Decode.field "zone" Decode.string)
        )
        (Decode.field "weekStart" Decode.int)
        (Decode.field "defaultMinutes" Decode.int)
        (Decode.field "defaultView" Decode.string)
        (Decode.field "secondZone" Decode.string)
        (Decode.field "reminderMinutes" Decode.int)
        (Decode.field "version" Decode.int)


personal : Decoder Personal
personal =
    Decode.map3 Personal
        (Decode.field "settings" decoder)
        (Decode.field "workingHours"
            (Decode.list (Decode.map3 Hour (Decode.field "weekday" Decode.int) (Decode.field "from" Decode.string) (Decode.field "to" Decode.string)))
        )
        (Decode.at [ "org", "speedyMeetings" ] Decode.bool)


fetch : (Result Failure Personal -> msg) -> Cmd msg
fetch =
    Api.call { method = "GET", path = "api/session", key = Nothing, body = Nothing } personal


save : Settings -> Request Settings
save settings =
    { method = "PUT"
    , path = "api/settings"
    , body =
        Encode.object
            [ ( "zone", Encode.string settings.zone )
            , ( "weekStart", Encode.int settings.weekStart )
            , ( "defaultMinutes", Encode.int settings.minutes )
            , ( "defaultView", Encode.string settings.view )
            , ( "secondZone", Encode.string settings.second )
            , ( "reminderMinutes", Encode.int settings.reminder )
            , ( "version", Encode.int settings.version )
            ]
    , decoder = decoder
    }


{-| How long a new event is. Speedy meetings end 5 minutes early, and 10 when they are longer than
three quarters of an hour, so 30 is 25 and 60 is 50.
-}
eventMinutes : { a | speedy : Bool } -> Int -> Int
eventMinutes { speedy } minutes =
    if not speedy || minutes < 30 then
        minutes

    else if minutes <= 45 then
        minutes - 5

    else
        minutes - 10
