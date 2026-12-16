module Page.SectionMeetings exposing (view)

{-| The Meetings tab of a section (S8): the weekly slots with their room and since when.
-}

import Api.Timetable exposing (Meeting)
import Html exposing (Html)
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Timetable
import Ui


view : Settings -> List Meeting -> Html msg
view settings meetings =
    let
        locale =
            Settings.locale settings

        say nb en =
            Locale.pick locale { nb = nb, en = en }

        since m =
            say "fra " "from "
                ++ Ui.date settings m.effectiveFrom
                ++ (if String.isEmpty m.effectiveTo then
                        ""

                    else
                        say " til " " to " ++ Ui.date settings m.effectiveTo
                   )
    in
    if List.isEmpty meetings then
        EmptyState.view
            [ EmptyState.title (say "Ingen faste timer" "No weekly meetings")
            , EmptyState.description (say "Gruppen har ingen plassert time i timeplanen." "This section has no slot in the timetable.")
            , EmptyState.settings settings
            ]

    else
        DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings settings ]
            (List.map
                (\m ->
                    DescriptionList.text
                        (Locale.weekdayLong locale m.weekday ++ " " ++ Timetable.clock m.startsMin ++ "–" ++ Timetable.clock m.endsMin)
                        ((if m.room == "" then
                            "–"

                          else
                            m.room
                         )
                            ++ " · "
                            ++ since m
                        )
                )
                meetings
            )
