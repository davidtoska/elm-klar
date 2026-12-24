module Page.Booking.Offer exposing (items)

{-| What a booking page offers, in words: on the last step of the wizard and on the page of it (E1).
-}

import Api.People exposing (Hour)
import Copy.Booking as Copy
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Text as Text


items :
    Locale
    -> { r | roomName : String }
    -> { a | description : String, location : String, zone : String, windows : List Hour, minutes : Int, step : Int, before : Int, after : Int, notice : Int, daysAhead : Int, dailyCap : Int }
    -> List (DescriptionList.Item msg)
items l room page =
    [ DescriptionList.maybe (Copy.where_ l) (filled page.location)
    , DescriptionList.text (Copy.room l)
        (if room.roomName == "" then
            Copy.noRoom l

         else
            room.roomName
        )
    , DescriptionList.html (Copy.weekly l) (Layout.stack [ Layout.gap 1 ] (List.map (\line -> Layout.row [] [ Text.text line ]) (week l page.windows)))
    , DescriptionList.text (Copy.zone l) page.zone
    , DescriptionList.text (Copy.lengthOf l) (Copy.minutes l page.minutes)
    , DescriptionList.text (Copy.unitless (Copy.step l)) (Copy.minutes l page.step)
    , DescriptionList.text (Copy.unitless (Copy.before l)) (Copy.minutes l page.before)
    , DescriptionList.text (Copy.unitless (Copy.after l)) (Copy.minutes l page.after)
    , DescriptionList.text (Copy.notice l) (Copy.noticeOf l page.notice)
    , DescriptionList.text (Copy.daysAhead l) (Copy.period l page.daysAhead)
    , DescriptionList.text (Copy.limit l) (Copy.limitOf l page.dailyCap)
    , DescriptionList.maybe (Copy.description l) (filled page.description) |> DescriptionList.fullWidth
    ]


filled : String -> Maybe String
filled text =
    if text == "" then
        Nothing

    else
        Just text


{-| "Monday 09:00–11:30, 13:00–15:00", a line for each day that has hours.
-}
week : Locale -> List Hour -> List String
week l hours =
    List.filterMap
        (\day ->
            case List.filter (\hour -> hour.weekday == day) hours of
                [] ->
                    Nothing

                some ->
                    Just (Locale.weekdayLong l day ++ " " ++ String.join ", " (List.map (\hour -> hour.from ++ "–" ++ hour.to) some))
        )
        (List.range 1 7)
