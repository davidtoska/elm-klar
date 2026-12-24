module Page.Calendar.View exposing (periodTitle, view, viewSidebar)

{-| What the calendar page draws: the page itself (the header with its view switch, the
grid or the agenda) and the parts of the sidebar that belong to it (the create button,
the mini month, the lists of calendars).
-}

import Agenda
import Api
import Api.Occurrences as Served
import Context exposing (Context)
import Copy.Search
import Dict
import Gcal exposing (AccessRole(..), CalendarEntry)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Checkbox as Checkbox
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote(..))
import Klar.SegmentedControl as SegmentedControl
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
import Page.Calendar as Page exposing (Model, Msg(..))
import Page.Calendar.Choices as Choices
import Page.Calendar.Menu as RowMenu
import Page.Calendar.Range as Range
import Route exposing (Mode(..), modeKey)
import Time
import Ui exposing (domId)



-- SIDEBAR


{-| The create button, the mini month and the lists of calendars, for the sidebar
below the side navigation.
-}
viewSidebar :
    { toMsg : Msg -> msg, onNewCalendar : msg, onSettings : CalendarEntry -> msg, mayCreate : Bool }
    -> Date
    -> Time.Zone
    -> Model
    -> List (Html msg)
viewSidebar config today zone model =
    let
        calendars =
            Page.entries model

        mine =
            List.filter (\c -> c.accessRole == Owner) calendars

        others =
            List.filter (\c -> c.accessRole /= Owner) calendars
    in
    [ if config.mayCreate then
        Button.view [ Button.primary, Button.block, Button.icon Icon.plus, Button.onClick (config.toMsg OpenNew), Button.id "create-event-side" ] "Create event"

      else
        Html.text ""
    , Calendar.view (config.toMsg << MiniMsg)
        [ Calendar.ariaLabel "Go to date"
        , Calendar.size Theme.Small
        , Calendar.weekNumbers
        , Calendar.markers (dayMarkers model)
        ]
        (Calendar.setToday today model.mini)
    , if model.mode == MonthMode then
        dayList config zone model

      else
        Html.text ""
    , calendarSection config
        "My calendars"
        (Just (Button.iconOnly [ Button.ghost, Button.small, Button.onClick config.onNewCalendar, Button.id "new-calendar" ] Icon.plus "New calendar"))
        mine
    , if List.isEmpty others then
        Html.text ""

      else
        calendarSection config "Other calendars" Nothing others
    ]


{-| The number of occurrences of each day the server counted, as marks on the mini month.
-}
dayMarkers : Model -> List Calendar.Marker
dayMarkers model =
    Dict.toList model.days
        |> List.filterMap
            (\( iso, n ) ->
                Date.fromIso iso
                    |> Maybe.map (\day -> Calendar.dot day Theme.Info (String.fromInt n ++ " events"))
            )


shortDate : Date -> String
shortDate date =
    String.fromInt (Date.day date) ++ " " ++ String.left 3 (Occurrence.monthName (Date.month date))


{-| In the month span the grid is read-only: the day chosen in the mini month lists its
events here, with a button that makes a new one on that day.
-}
dayList : { a | toMsg : Msg -> msg } -> Time.Zone -> Model -> Html msg
dayList config zone model =
    let
        start =
            Date.toEpochDay model.focus * 1440

        ofDay =
            Page.occurrences zone model
                |> List.filter (Occurrence.covers start (start + 1440))
                |> List.sortBy (\o -> ( o.start, o.event.summary ))

        row o =
            ListItem.view
                [ ListItem.meta (Occurrence.timeRange o)
                , ListItem.onClick (config.toMsg (OpenOccurrence o))
                , ListItem.id ("day-" ++ Agenda.openerId o)
                ]
                (Occurrence.title o)
    in
    Html.section [ Attr.attribute "aria-label" ("Events on " ++ shortDate model.focus), Attr.id "day-events" ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Text.overline (shortDate model.focus)
            , if List.isEmpty ofDay then
                Text.muted "Nothing planned"

              else
                ListItem.list [ ListItem.bordered, ListItem.ariaLabel ("Events on " ++ shortDate model.focus) ] (List.map row ofDay)
            , Button.view [ Button.onClick (config.toMsg OpenNew), Button.block, Button.icon Icon.plus, Button.id "create-on-day" ] ("New event on " ++ shortDate model.focus)
            ]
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


{-| One line under the title when the person set a second zone: "Oslo 14:00 = New York 08:00".
-}
secondZoneLine : Context -> Model -> Html Msg
secondZoneLine ctx model =
    case model.second of
        Just ( name, zone ) ->
            Text.muted (cityOf ctx.zoneName ++ " " ++ clockIn ctx.zone ctx.now ++ " = " ++ cityOf name ++ " " ++ clockIn zone ctx.now)
                |> (\line -> Html.div [ Attr.id "second-zone" ] [ line ])

        Nothing ->
            Html.text ""


cityOf : String -> String
cityOf name =
    String.split "/" name |> List.reverse |> List.head |> Maybe.withDefault name |> String.replace "_" " "


clockIn : Time.Zone -> Time.Posix -> String
clockIn zone now =
    Occurrence.clock (Time.toHour zone now * 60 + Time.toMinute zone now)


{-| A Google calendar whose last synchronisations failed: said above the grid, with the
button that asks the server to try again now, while the rest of the grid is drawn.
-}
staleAlert : Context -> Served.Stale -> Html Msg
staleAlert ctx stale =
    Alert.view
        [ Alert.tone Theme.Warning
        , Alert.title
            (stale.summary
                ++ (if stale.lastSyncMs > 0 then
                        ": last synchronised " ++ clockIn ctx.zone (Time.millisToPosix stale.lastSyncMs)

                    else
                        ": not synchronised yet"
                   )
            )
        , Alert.actions [ Button.view [ Button.small, Button.onClick SyncNow, Button.id ("sync-now-" ++ domId stale.calendarId) ] "Sync now" ]
        ]
        stale.failure


periodTitle : Model -> String
periodTitle model =
    let
        ( from, to ) =
            Range.visibleRange model

        last =
            Date.addDays -1 to

        monthYear d =
            Occurrence.monthName (Date.month d) ++ " " ++ String.fromInt (Date.year d)
    in
    case model.mode of
        DayMode ->
            Format.dateLong Locale.en model.focus ++ weekText model.focus

        MonthMode ->
            monthYear model.focus

        _ ->
            (if Date.month from == Date.month last then
                String.fromInt (Date.day from) ++ " – " ++ String.fromInt (Date.day last) ++ " " ++ monthYear last

             else if Date.year from == Date.year last then
                String.fromInt (Date.day from) ++ " " ++ Occurrence.monthName (Date.month from) ++ " – " ++ String.fromInt (Date.day last) ++ " " ++ monthYear last

             else
                String.fromInt (Date.day from) ++ " " ++ monthYear from ++ " – " ++ String.fromInt (Date.day last) ++ " " ++ monthYear last
            )
                ++ weekText from


weekText : Date -> String
weekText date =
    " · Week " ++ String.fromInt (Date.isoWeek date)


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
            Range.visibleRange model

        occurrences =
            Page.occurrences ctx.zone model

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
                , Choices.view ctx model.choices |> Html.map ChoicesMsg
                , if List.member "calendar.write" ctx.permissions then
                    Button.view [ Button.primary, Button.icon Icon.plus, Button.onClick OpenNew, Button.id "create-event" ] "Create"

                  else
                    Html.text ""
                ]
            ]
        , secondZoneLine ctx model
        , outsideHoursLine ctx model occurrences
        , Layout.stack [ Layout.gap 2 ] (List.map (staleAlert ctx) model.stale)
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
        , ContextMenu.view ContextMsg
            [ ContextMenu.ariaLabel "Event actions", ContextMenu.settings ctx.settings ]
            (\key ->
                case List.filter (\o -> o.key == key) occurrences of
                    occ :: _ ->
                        RowMenu.items { open = OpenOccurrence, openPage = OpenPage, reply = Reply, delete = DeleteOccurrence } occ

                    [] ->
                        []
            )
            model.context
        , case model.calendars of
            Failed problem ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title "Your calendars could not be loaded", Alert.actions [ Button.view [ Button.small, Button.onClick Retry ] "Try again" ] ] (Api.message problem)

            _ ->
                case model.mode of
                    AgendaMode ->
                        Agenda.view { today = ctx.today, onOpen = OpenOccurrence, onMore = LoadMore, toContext = ContextMsg, context = model.context } from (30 * (1 + model.more)) occurrences

                    _ ->
                        let
                            ( fetchFrom, fetchTo ) =
                                Range.fetchRange model
                        in
                        TimeGrid.view GridMsg
                            ([ TimeGrid.ariaLabel ("Calendar, " ++ periodTitle model)
                             , TimeGrid.settings ctx.settings
                             , TimeGrid.remote Occurrence.ids { from = fetchFrom, to = Date.addDays -1 fetchTo } loaded
                             , TimeGrid.slotMinutes model.choices.value.slotMinutes
                             , TimeGrid.maxHeight 640
                             , TimeGrid.workingHours [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = Choices.workFrom * 60, to = Choices.workTo * 60 } ]
                             , TimeGrid.onOpen OpenGridEvent
                             , TimeGrid.onOpenDay GoDay
                             , TimeGrid.onRetry Retry
                             ]
                                ++ (if model.choices.value.workingHoursOnly then
                                        [ TimeGrid.hours { from = Choices.workFrom, to = Choices.workTo } ]

                                    else
                                        []
                                   )
                            )
                            model.grid
        ]


{-| With "Working hours only" the grid draws nothing outside them, so the page says how many
events that leaves out.
-}
outsideHoursLine : Context -> Model -> List Occurrence -> Html msg
outsideHoursLine ctx model occurrences =
    let
        range =
            TimeGrid.visibleRange model.grid

        minuteOf wall =
            modBy 1440 wall

        outside occ =
            not occ.allDay
                && (occ.end - occ.start < 1440)
                && (Date.compare occ.date range.from /= LT)
                && (Date.compare occ.date range.to /= GT)
                && (minuteOf occ.start >= Choices.workTo * 60 || (occ.start // 1440 == occ.end // 1440 && minuteOf occ.end <= Choices.workFrom * 60))

        hidden =
            List.length (List.filter outside occurrences)
    in
    if model.choices.value.workingHoursOnly && List.member model.mode [ DayMode, WorkWeekMode, WeekMode ] && hidden > 0 then
        Text.muted (Copy.Search.hiddenByHours (Context.locale ctx) hidden)

    else
        Html.text ""
