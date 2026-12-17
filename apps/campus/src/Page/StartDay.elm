module Page.StartDay exposing (view)

{-| The cards of a teacher's start page that come from `/api/my-day` (S21): the lessons of the
day, the sections the office returned, assessments waiting for scores and the homeroom card.
-}

import Api.Attendance exposing (DayLesson, Homeroom, MyDay, Pupil, ToGrade)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.TimetableLesson exposing (longDate, text)
import Route
import Timetable


{-| The cards, empty for anyone but a teacher. `retry` is the message of the list's retry button.
-}
view : Context -> msg -> Remote MyDay -> Html msg
view context retry day =
    if context.role /= "teacher" then
        Html.text ""

    else
        Layout.stack [ Layout.gap 4 ]
            [ dayCard context retry day
            , toGradeCard context retry day
            , homeroomCard context retry day
            ]


dayCard : Context -> msg -> Remote MyDay -> Html msg
dayCard context retry day =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (text locale "Min dag" "My day"), Card.headingLevel 2 ]
        [ returnedNotes context day
        , ListItem.viewRemote
            [ ListItem.ariaLabel (text locale "Min dag" "My day")
            , ListItem.listId "my-day"
            , ListItem.onRetry retry
            , ListItem.settings context.settings
            ]
            (Remote.map (\d -> List.map (lessonItem context d) d.items) day)
        ]


lessonItem : Context -> MyDay -> DayLesson -> ( String, Html msg )
lessonItem context day l =
    let
        locale =
            Settings.locale context.settings

        status =
            case l.state of
                "taken" ->
                    text locale "Ført" "Register taken"

                "missing" ->
                    if day.today then
                        text locale "Ikke ført" "Register not taken"

                    else
                        text locale "Mangler ført" "Register outstanding"

                _ ->
                    text locale "Senere" "Later"
    in
    ( String.fromInt l.id
    , ListItem.view
        [ ListItem.secondary (longDate locale l.date ++ " · " ++ l.room ++ " · " ++ status)
        , ListItem.href (Route.href (Route.Register l.id))
        , ListItem.meta (Timetable.clock l.startsMin)
        ]
        l.section
    )


{-| The sections the office returned, with its note, so the teacher sees them where the day starts.
-}
returnedNotes : Context -> Remote MyDay -> Html msg
returnedNotes context day =
    let
        locale =
            Settings.locale context.settings
    in
    case Remote.toMaybe day |> Maybe.map .returned |> Maybe.withDefault [] of
        [] ->
            Html.text ""

        sections ->
            Layout.stack [ Layout.gap 2 ]
                (List.map
                    (\r ->
                        Alert.viewWith [ Alert.id ("returned-" ++ String.fromInt r.sectionId), Alert.tone Theme.Warning, Alert.settings context.settings ]
                            [ ListKit.link context.settings (Route.Gradebook r.sectionId) r.name
                            , Text.text (text locale " er returnert av kontoret: " " was returned by the office: " ++ r.note)
                            ]
                    )
                    sections
                )


toGradeCard : Context -> msg -> Remote MyDay -> Html msg
toGradeCard context retry day =
    let
        locale =
            Settings.locale context.settings

        title =
            text locale "Til vurdering" "To grade"

        item : ToGrade -> ( String, Html msg )
        item g =
            ( String.fromInt g.assessmentId
            , ListItem.view
                [ ListItem.secondary (g.section ++ " · " ++ text locale "frist " "due " ++ longDate locale g.due)
                , ListItem.href (Route.href (Route.Gradebook g.sectionId))
                , ListItem.meta (String.fromInt g.open ++ text locale " uten poeng" " ungraded")
                ]
                g.title
            )
    in
    Html.div [ Html.Attributes.id "to-grade-card" ]
        [ Card.view [ Card.title title, Card.headingLevel 2 ]
            [ ListItem.viewRemote
                [ ListItem.ariaLabel title
                , ListItem.listId "to-grade"
                , ListItem.onRetry retry
                , ListItem.settings context.settings
                ]
                (Remote.map (\d -> List.map item d.toGrade) day)
            ]
        ]


{-| For a homeroom teacher: who is absent today and who is near the limit of absence. Nothing for a
teacher who leads no group.
-}
homeroomCard : Context -> msg -> Remote MyDay -> Html msg
homeroomCard context _ day =
    let
        locale =
            Settings.locale context.settings

        pupils : List Pupil -> Html msg
        pupils list =
            if List.isEmpty list then
                Text.secondary (text locale "Ingen" "None")

            else
                Layout.row [ Layout.gap 3, Layout.wrap ]
                    (List.map (\p -> ListKit.link context.settings (Route.StudentDetail p.studentId) p.name) list)

        group : Homeroom -> Html msg
        group h =
            Layout.stack [ Layout.gap 2 ]
                [ Text.strong (text locale "Klasse " "Group " ++ h.group)
                , Text.secondary (text locale "Borte i dag" "Absent today")
                , pupils h.absent
                , Text.secondary (text locale "Nær fraværsgrensen" "Near the absence limit")
                , pupils h.near
                ]
    in
    case Remote.toMaybe day |> Maybe.map .homeroom |> Maybe.withDefault [] of
        [] ->
            Html.text ""

        groups ->
            Card.view [ Card.title (text locale "Min klasse" "My homeroom"), Card.headingLevel 2 ]
                [ Html.div [ Html.Attributes.id "my-homeroom" ] [ Layout.stack [ Layout.gap 4 ] (List.map group groups) ] ]
