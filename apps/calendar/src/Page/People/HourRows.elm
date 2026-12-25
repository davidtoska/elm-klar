module Page.People.HourRows exposing (Fields, Values, hourOf, put, spec, view)

{-| Rows of working hours in a form: the weekday, from and to. A person's own hours and the
organisation's are written in the same rows.
-}

import Api.People exposing (Hour)
import Context exposing (Context)
import Copy.People as Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.TimePicker as TimePicker


type alias Fields =
    { day : Form.Field (Maybe Int), from : Form.Field (Maybe TimePicker.Time), to : Form.Field (Maybe TimePicker.Time) }


type alias Values =
    { day : Int, from : TimePicker.Time, to : TimePicker.Time }


{-| The keys of the fields are the English words, whatever the language is.
-}
spec : String -> Spec.Spec (Form.Rows Fields) (List Values)
spec serverKey =
    Spec.rows { label = "Working hours", item = Copy.hourRow }
        (Spec.define "hour" Fields Values
            |> Spec.with (Spec.choice Ids.int "Day" |> Spec.label Copy.day |> Spec.required |> Spec.initial (Just 1) |> Spec.serverKey "weekday")
            |> Spec.with (Spec.time "From" |> Spec.label Copy.from |> Spec.required |> Spec.serverKey "from")
            |> Spec.with (Spec.time "To" |> Spec.label Copy.to |> Spec.required |> Spec.serverKey "to")
            |> Spec.build
        )
        |> Spec.label Copy.hours
        |> Spec.atMost 21
        |> Spec.serverKey serverKey


{-| A stored stretch in its row, for `Form.fillRows`.
-}
put : Hour -> Fields -> Form.State step -> Form.State step
put hour row =
    Form.set row.day (Just hour.weekday)
        >> Form.set row.from (timeOf hour.from)
        >> Form.set row.to (timeOf hour.to)


{-| "24:00" is the 00:00 that ends the day.
-}
timeOf : String -> Maybe TimePicker.Time
timeOf text =
    case String.split ":" text |> List.map String.toInt of
        [ Just hour, Just minute ] ->
            Just { hour = modBy 24 hour, minute = minute }

        _ ->
            Nothing


hourOf : Values -> Hour
hourOf row =
    { weekday = row.day
    , from = TimePicker.toString row.from
    , to =
        if row.to == { hour = 0, minute = 0 } then
            "24:00"

        else
            TimePicker.toString row.to
    }


view : Context -> Form.View msg -> Form.Field (Form.Rows Fields) -> Form.State step -> List (Html msg)
view ctx v hours state =
    let
        l =
            Context.locale ctx

        days =
            Remote.Loaded (List.map (\n -> Select.option n (Locale.weekdayLong l n)) (List.range 1 7))

        row position fields =
            Layout.row [ Layout.gap 2, Layout.alignEnd ]
                [ -- The fields stand in line at the top, so a message under one of them moves none of the others.
                  Layout.row [ Layout.gap 2, Layout.alignStart, Layout.wrap ]
                    [ Layout.stack [ Layout.width 160 ] [ Form.select v fields.day days [] ]
                    , Form.timePicker v fields.from [ TimePicker.settings ctx.settings ]
                    , Form.timePicker v fields.to [ TimePicker.settings ctx.settings ]
                    ]
                , Form.removeRow v hours position []
                ]
    in
    [ Layout.stack [ Layout.gap 3 ] (List.indexedMap row (Form.rowFields hours state))
    , Form.addRow v hours [ Button.icon Icon.plus ] (Copy.addHours l)
    ]
