module Page.Calendar.View exposing (periodTitle, view, viewSidebar)

{-| What the calendar page draws: the page itself (the header with its view switch, the
grid or the agenda) and the parts of the sidebar that belong to it (the create button,
the mini month, the lists of calendars).
-}

import Agenda
import Api
import Context exposing (Context)
import Gcal exposing (AccessRole(..), CalendarEntry)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Checkbox as Checkbox
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote(..))
import Klar.SegmentedControl as SegmentedControl
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
import Page.Calendar as Page exposing (Model, Msg(..))
import Route exposing (Mode(..), modeKey)
import Time
import Ui exposing (domId)



-- SIDEBAR


{-| The create button, the mini month and the lists of calendars, for the sidebar
below the side navigation.
-}
viewSidebar :
    { toMsg : Msg -> msg, onNewCalendar : msg, onSettings : CalendarEntry -> msg }
    -> Date
    -> Model
    -> List (Html msg)
viewSidebar config today model =
    let
        calendars =
            Page.entries model

        mine =
            List.filter (\c -> c.accessRole == Owner) calendars

        others =
            List.filter (\c -> c.accessRole /= Owner) calendars
    in
    [ Button.view [ Button.primary, Button.block, Button.icon Icon.plus, Button.onClick (config.toMsg OpenNew), Button.id "create-event-side" ] "Create event"
    , Calendar.view (config.toMsg << MiniMsg) [ Calendar.ariaLabel "Go to date", Calendar.size Theme.Small ] (Calendar.setToday today model.mini)
    , calendarSection config
        "My calendars"
        (Just (Button.iconOnly [ Button.ghost, Button.small, Button.onClick config.onNewCalendar, Button.id "new-calendar" ] Icon.plus "New calendar"))
        mine
    , if List.isEmpty others then
        Html.text ""

      else
        calendarSection config "Other calendars" Nothing others
    ]


calendarSection : { a | toMsg : Msg -> msg, onSettings : CalendarEntry -> msg } -> String -> Maybe (Html msg) -> List CalendarEntry -> Html msg
calendarSection config title action list =
    Html.section [ Attr.attribute "aria-label" title ]
        [ Layout.row [ Layout.alignCenter, Layout.justifyBetween ]
            [ Text.overline title, Maybe.withDefault (Html.text "") action ]
        , Layout.stack [ Layout.gap 1 ] (List.map (calendarRow config) list)
        ]


calendarRow : { a | toMsg : Msg -> msg, onSettings : CalendarEntry -> msg } -> CalendarEntry -> Html msg
calendarRow config entry =
    -- KLAR GAP: a checkbox has no color of its own, so a swatch stands beside it
    Layout.row [ Layout.alignCenter, Layout.gap 2 ]
        [ Html.span
            [ Attr.style "flex" "none"
            , Attr.style "width" "12px"
            , Attr.style "height" "12px"
            , Attr.style "border-radius" "3px"
            , Attr.style "background" entry.backgroundColor
            , Attr.attribute "aria-hidden" "true"
            ]
            []
        , Html.div [ Attr.style "flex" "1", Attr.style "min-width" "0" ]
            [ Checkbox.view
                [ Checkbox.checked entry.selected
                , Checkbox.onCheck (config.toMsg << ToggleCalendar entry)
                , Checkbox.label entry.summary
                , Checkbox.id ("show-" ++ domId entry.id)
                ]
            ]
        , Button.iconOnly
            [ Button.ghost
            , Button.small
            , Button.onClick (config.onSettings entry)
            , Button.id ("calendar-settings-" ++ domId entry.id)
            ]
            Icon.settings
            ("Settings and sharing for " ++ entry.summary)
        ]



-- PAGE


periodTitle : Model -> String
periodTitle model =
    let
        ( from, to ) =
            Page.visibleRange model

        last =
            Date.addDays -1 to

        monthYear d =
            Occurrence.monthName (Date.month d) ++ " " ++ String.fromInt (Date.year d)
    in
    case model.mode of
        DayMode ->
            Format.dateLong Locale.en model.focus

        MonthMode ->
            monthYear model.focus

        _ ->
            if Date.month from == Date.month last then
                String.fromInt (Date.day from) ++ " – " ++ String.fromInt (Date.day last) ++ " " ++ monthYear last

            else if Date.year from == Date.year last then
                String.fromInt (Date.day from) ++ " " ++ Occurrence.monthName (Date.month from) ++ " – " ++ String.fromInt (Date.day last) ++ " " ++ monthYear last

            else
                String.fromInt (Date.day from) ++ " " ++ monthYear from ++ " – " ++ String.fromInt (Date.day last) ++ " " ++ monthYear last


{-| The events of the grid: the occurrences of the period, with the move being
saved drawn as a draft in place of its occurrence.
-}
gridEvents : Time.Zone -> Model -> List Occurrence -> List (TimeGrid.Event String)
gridEvents zone model occurrences =
    case model.moving of
        Just m ->
            TimeGrid.event m.occurrence.key { title = Occurrence.title m.occurrence, when = m.when } [ TimeGrid.pending, TimeGrid.locked ]
                :: List.filterMap
                    (\o ->
                        if o.key == m.occurrence.key then
                            Nothing

                        else
                            Just (Occurrence.toGridEvent zone o)
                    )
                    occurrences

        Nothing ->
            List.map (Occurrence.toGridEvent zone) occurrences


view : Context -> Model -> Html Msg
view ctx model =
    let
        ( from, to ) =
            Page.visibleRange model

        occurrences =
            Occurrence.between (Page.entries model) model.events from to

        -- The events of every shown calendar. A calendar whose events failed is said in the
        -- alert above the grid (with Try again); the others are drawn.
        loaded =
            case Remote.toMaybe model.calendars of
                Just _ ->
                    Loaded (gridEvents ctx.zone model occurrences)

                Nothing ->
                    Loading

        previousLabel =
            case model.mode of
                DayMode ->
                    "Previous day"

                WorkWeekMode ->
                    "Previous week"

                WeekMode ->
                    "Previous week"

                MonthMode ->
                    "Previous month"

                AgendaMode ->
                    "Previous 30 days"

        nextLabel =
            String.replace "Previous" "Next" previousLabel
    in
    Layout.stack [ Layout.gap 3 ]
        [ PageHeader.view
            [ PageHeader.title (periodTitle model)
            , PageHeader.actions
                [ Button.view [ Button.onClick GoToday ] "Today"
                , Button.iconOnly [ Button.ghost, Button.onClick GoPrevious ] Icon.chevronLeft previousLabel
                , Button.iconOnly [ Button.ghost, Button.onClick GoNext ] Icon.chevronRight nextLabel
                , SegmentedControl.view
                    [ SegmentedControl.options
                        [ SegmentedControl.option "day" "Day"
                        , SegmentedControl.option "workweek" "Work week"
                        , SegmentedControl.option "week" "Week"
                        , SegmentedControl.option "month" "Month"
                        , SegmentedControl.option "agenda" "Agenda"
                        ]
                    , SegmentedControl.selected (modeKey model.mode)
                    , SegmentedControl.onChange SetMode
                    , SegmentedControl.label "View"
                    , SegmentedControl.labelHidden
                    ]
                , Button.view [ Button.primary, Button.icon Icon.plus, Button.onClick OpenNew, Button.id "create-event" ] "Create"
                ]
            ]
        , case model.eventsProblem of
            Just problem ->
                Alert.view
                    [ Alert.tone Theme.Danger
                    , Alert.title "Some events could not be loaded"
                    , Alert.actions [ Button.view [ Button.small, Button.onClick Retry ] "Try again" ]
                    ]
                    (Api.message problem)

            Nothing ->
                Html.text ""
        , case model.calendars of
            Failed problem ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title "Your calendars could not be loaded", Alert.actions [ Button.view [ Button.small, Button.onClick Retry ] "Try again" ] ] (Api.message problem)

            _ ->
                case model.mode of
                    AgendaMode ->
                        Agenda.view { today = ctx.today, onOpen = OpenOccurrence } from 30 occurrences

                    _ ->
                        let
                            ( fetchFrom, fetchTo ) =
                                Page.fetchRange model
                        in
                        -- KLAR GAP: TimeGrid has no onDayOpen (a day header or a month day that opens
                        -- the day, or creates on it); the mini month beside the grid is the day chooser.
                        TimeGrid.view GridMsg
                            [ TimeGrid.ariaLabel ("Calendar, " ++ periodTitle model)
                            , TimeGrid.settings ctx.settings
                            , TimeGrid.remote Occurrence.ids { from = fetchFrom, to = Date.addDays -1 fetchTo } loaded
                            , TimeGrid.slotMinutes 30
                            , TimeGrid.maxHeight 640
                            , TimeGrid.workingHours [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 8 * 60, to = 17 * 60 } ]
                            , TimeGrid.onOpen OpenGridEvent
                            , TimeGrid.onRetry Retry
                            ]
                            model.grid
        ]
