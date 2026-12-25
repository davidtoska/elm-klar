module Page.TimetableDay exposing (Config, emptyGrid, view)

{-| The day by room of the timetable (S8): the building and rooms to show, then the calendar and
the grid. On a phone the grid has no room columns (one day of the building) and the lessons
follow as a list. The screen's model stays in `Page.Timetable`; this module gets what it draws
and the messages it raises.
-}

import Api.Catalogue exposing (Room)
import Api.Timetable exposing (Lesson)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TimeGrid as TimeGrid
import Page.TimetableLesson as Lesson exposing (text)
import Timetable


{-| The grid on an ISO date, before anything has been done in it. The page starts it over when a move is over:
what the live region said of the drop ("Moved to ...") does not stand after the lesson went back.
-}
emptyGrid : String -> TimeGrid.State
emptyGrid date =
    TimeGrid.init "timetable"
        |> TimeGrid.setSpan TimeGrid.day
        |> (Date.fromIso date |> Maybe.map TimeGrid.showDate |> Maybe.withDefault identity)


type alias Config msg =
    { context : Context
    , calendar : Html msg
    , grid : TimeGrid.State
    , buildingSelect : Select.State String
    , buildingNames : List String
    , building : String
    , roomsLoaded : Bool
    , shownRooms : List Room
    , pager : List (Html msg)
    , lessons : Remote (List Lesson)
    , date : String
    , writable : Bool
    , pending : Maybe ( Int, TimeGrid.Event Int )
    , onGrid : TimeGrid.Msg -> msg
    , onBuilding : Select.Msg String -> msg
    , onOpen : Int -> msg
    , onRetry : msg
    }


view : Config msg -> List (Html msg)
view config =
    let
        context =
            config.context

        settings =
            context.settings

        locale =
            Settings.locale settings

        zone =
            Settings.zone settings

        inBuilding =
            Remote.map (List.filter (\l -> l.building == config.building && l.date == config.date)) config.lessons

        -- the grid has the columns of one page of rooms: it gets the lessons of those rooms only
        inShownRooms =
            if narrow then
                inBuilding

            else
                Remote.map (List.filter (\l -> List.any (\r -> r.code == l.room) config.shownRooms)) inBuilding

        events =
            Remote.map (withDraft config.pending (Timetable.event zone)) inShownRooms

        range =
            Maybe.map2 (\a b -> { from = a, to = b }) (Date.fromIso config.date) (Date.fromIso config.date)
                |> Maybe.withDefault { from = Date.fromEpochDay 0, to = Date.fromEpochDay 0 }

        narrow =
            context.narrow

        grid =
            TimeGrid.view config.onGrid
                ([ TimeGrid.ariaLabel (text locale "Timeplan, dag etter rom" "Timetable, day by room")
                 , TimeGrid.settings settings
                 , TimeGrid.readOnly (not config.writable)
                 , TimeGrid.remote Timetable.lessonIds range events
                 , TimeGrid.hours { from = 8, to = 15 }
                 , TimeGrid.slotMinutes 15
                 , TimeGrid.onOpen config.onOpen
                 , TimeGrid.onRetry config.onRetry
                 ]
                    ++ (if narrow then
                            []

                        else
                            [ TimeGrid.resources Timetable.roomIds (List.map (\r -> { id = r.code, label = r.code }) config.shownRooms) ]
                       )
                )
                config.grid
    in
    [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
        (Select.view config.onBuilding
            [ Select.label (text locale "Bygg" "Building")
            , Select.options (List.map (\b -> Select.option b b) config.buildingNames)
            , Select.settings settings
            ]
            config.buildingSelect
            :: (if narrow then
                    []

                else
                    config.pager
               )
        )
    , if config.roomsLoaded && List.isEmpty config.shownRooms then
        EmptyState.view [ EmptyState.title (text locale "Ingen rom i dette bygget" "No rooms in this building"), EmptyState.settings settings ]

      else
        Html.text ""
    , if narrow then
        Layout.stack [ Layout.gap 3 ]
            [ config.calendar
            , Lesson.lessonList settings inBuilding
            , grid
            ]

      else
        Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignStart ]
            [ config.calendar
            , Layout.stack [ Layout.gap 2, Layout.grow ] [ grid ]
            ]
    ]


{-| The events of the lessons, with the lesson of a draft left out and its draft put in.
-}
withDraft : Maybe ( Int, TimeGrid.Event Int ) -> (Lesson -> Maybe (TimeGrid.Event Int)) -> List Lesson -> List (TimeGrid.Event Int)
withDraft pending toEvent lessons =
    case pending of
        Just ( id, draft ) ->
            List.filterMap toEvent (List.filter (\l -> l.id /= id) lessons) ++ [ draft ]

        Nothing ->
            List.filterMap toEvent lessons
