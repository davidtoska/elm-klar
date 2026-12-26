module Page.EventEdit.Choices exposing (calendarAndColor, visibility)

{-| The fields of the event editor that are chosen from a short list.
-}

import Context exposing (Context)
import Copy.Calendar as Copy
import Copy.Schedule
import Event.Options as Options
import Gcal
import Html exposing (Html)
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Remote as Remote
import Klar.Select as Select
import Page.EventEdit.Fields exposing (fields)


{-| A new event goes to a calendar the person may write in; a stored one stays where it is.
-}
calendarAndColor : Context -> Bool -> Form.View msg -> Html msg
calendarAndColor ctx isNew bound =
    let
        l =
            Context.locale ctx

        calendars =
            if List.isEmpty ctx.calendars then
                Remote.Loading

            else if isNew then
                Remote.Loaded (Options.calendars (List.filter Gcal.canEdit ctx.calendars))

            else
                Remote.Loaded (Options.calendars ctx.calendars)
    in
    FormLayout.grid 2
        [ Form.select bound
            fields.calendar
            calendars
            (Select.valueText identity
                :: (if isNew then
                        []

                    else
                        [ Select.disabled True, Select.hint (Copy.stays l) ]
                   )
            )
        , Form.select bound fields.color (Remote.Loaded (Options.colors l)) []
        ]


visibility : Context -> Form.View msg -> Html msg
visibility ctx bound =
    Form.select bound
        fields.visibility
        (Remote.Loaded
            (List.map (\key -> Select.option key (Copy.Schedule.visibilityName (Context.locale ctx) key)) [ "default", "public", "private" ])
        )
        []
