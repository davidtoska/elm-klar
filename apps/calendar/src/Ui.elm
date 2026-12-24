module Ui exposing (describeTime, domId, isRecurring, nameOf, onSubmit, swatch)

{-| View helpers that several pages share.
-}

import Copy
import Gcal exposing (Event, EventTime(..))
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events
import Json.Decode as Decode
import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale exposing (Locale)
import Occurrence
import Time


{-| A form that submits to a message and does not reload the page.
-}
onSubmit : msg -> Html.Attribute msg
onSubmit msg =
    Html.Events.preventDefaultOn "submit" (Decode.succeed ( msg, True ))


{-| Text as a safe part of an element id.
-}
domId : String -> String
domId text =
    String.map
        (\c ->
            if Char.isAlphaNum c then
                c

            else
                '-'
        )
        text


{-| A person by name and address, or by the address alone when there is no name.
-}
nameOf : String -> String -> String
nameOf displayName email =
    if displayName == "" || String.toLower displayName == String.toLower email then
        email

    else
        displayName ++ " <" ++ email ++ ">"


{-| A start for people. A time with an offset ("Z" from a file) is shown in the
local zone; a time in another named zone says which.
-}
describeTime : Locale -> { a | zone : Time.Zone, zoneName : String } -> EventTime -> String
describeTime locale env time =
    case time of
        AllDay date ->
            Copy.allDay locale (Format.dateLong locale date)

        Timed t ->
            if t.offset == "Z" then
                let
                    posix =
                        Time.millisToPosix ((Date.toEpochDay t.date * 1440 + t.minute) * 60000)
                in
                Format.dateLong locale (Date.fromPosix env.zone posix)
                    ++ " "
                    ++ Occurrence.clock (Time.toHour env.zone posix * 60 + Time.toMinute env.zone posix)

            else
                Format.dateLong locale t.date
                    ++ " "
                    ++ Occurrence.clock t.minute
                    ++ (if t.offset == "" && t.timeZone /= "" && t.timeZone /= env.zoneName then
                            " (" ++ t.timeZone ++ ")"

                        else
                            ""
                       )


{-| Whether an event repeats.
-}
isRecurring : Event -> Bool
isRecurring event =
    List.any (String.startsWith "RRULE") event.recurrence


{-| The color of a calendar beside its name.
KLAR GAP: neither a checkbox nor a list row has a color of its own.
-}
swatch : String -> Html msg
swatch color =
    Html.span
        [ Attr.style "flex" "none"
        , Attr.style "width" "12px"
        , Attr.style "height" "12px"
        , Attr.style "border-radius" "3px"
        , Attr.style "background" color
        , Attr.attribute "aria-hidden" "true"
        ]
        []
