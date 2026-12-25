module Page.Calendar.View exposing (inSidebar, listsDrawer, periodTitle, view, viewSidebar)

{-| What the calendar page draws: the page itself (the header with its view switch, the
grid or the agenda) and the parts of the sidebar that belong to it (the create button,
the mini month, the lists of calendars).
-}

import Agenda
import Api
import Api.Occurrences as Served
import Context exposing (Context)
import Copy.Calendar as Copy
import Copy.Search
import Copy.Views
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
import Klar.Drawer as Drawer
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote(..))
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
import Page.Calendar as Page exposing (Model, Msg(..))
import Page.Calendar.Choices as Choices
import Page.Calendar.Colleague as Colleague
import Page.Calendar.Menu as RowMenu
import Page.Calendar.Narrow as Narrow
import Page.Calendar.Range as Range
import Page.Calendar.State as State
import Page.Calendar.WorkingHours as WorkingHours
import Route exposing (Mode(..), modeKey)
import Time
import Ui exposing (domId)



-- SIDEBAR


{-| The create button, the mini month and the lists of calendars, for the sidebar
below the side navigation.
-}
viewSidebar :
    Context
    -> { toMsg : Msg -> msg, onNewCalendar : msg, onSettings : CalendarEntry -> msg, mayCreate : Bool }
    -> Model
    -> List (Html msg)
viewSidebar ctx config model =
    let
        l =
            Context.locale ctx

        calendars =
            State.entries model

        mine =
            List.filter (\c -> c.accessRole == Owner) calendars

        others =
            List.filter (\c -> c.accessRole /= Owner) calendars
    in
    [ if config.mayCreate then
        Button.view [ Button.settings ctx.settings, Button.primary, Button.block, Button.icon Icon.plus, Button.onClick (config.toMsg OpenNew), Button.id "create-event-side" ] (Copy.createEvent l)

      else
        Html.text ""
    , Calendar.view (config.toMsg << MiniMsg)
        [ Calendar.settings ctx.settings
        , Calendar.ariaLabel (Copy.goToDate l)
        , Calendar.size Theme.Small
        , Calendar.weekNumbers
        , Calendar.markers (dayMarkers l model)
        ]
        (Calendar.setToday ctx.today model.mini)
    , if model.mode == MonthMode then
        dayList ctx config model

      else
        Html.text ""
    , calendarSection ctx
        config
        (Copy.myCalendars l)
        (if Context.mayWrite ctx then
            Just (Button.iconOnly [ Button.ghost, Button.small, Button.onClick config.onNewCalendar, Button.id "new-calendar" ] Icon.plus (Copy.newCalendar l))

         else
            Nothing
        )
        mine
    , if List.isEmpty others then
        Html.text ""

      else
        calendarSection ctx config (Copy.otherCalendars l) Nothing others
    , Html.map (ColleagueMsg >> config.toMsg) (Colleague.view ctx model.colleague)
    ]


{-| Whether the sidebar draws them; a small window has them in a drawer of the calendar page.
-}
inSidebar : Model -> Bool
inSidebar model =
    not (Narrow.isNarrow model.narrow)


{-| The mini month and the lists of calendars beside a calendar on a small window.
-}
listsDrawer :
    Context
    -> { toMsg : Msg -> msg, onNewCalendar : msg, onSettings : CalendarEntry -> msg, mayCreate : Bool }
    -> Model
    -> Overlay.Overlay msg
listsDrawer ctx config model =
    let
        { drawer, toMsg } =
            Narrow.state model.narrow
    in
    Drawer.view (toMsg >> NarrowMsg >> config.toMsg)
        [ Drawer.left, Drawer.small, Drawer.settings ctx.settings ]
        drawer
        (Copy.Views.calendarsAndDates (Context.locale ctx))
        [ Layout.stack [ Layout.gap 4 ] (viewSidebar ctx { config | mayCreate = False } model) ]


{-| The number of occurrences of each day the server counted, as marks on the mini month.
-}
dayMarkers : Locale -> Model -> List Calendar.Marker
dayMarkers l model =
    Dict.toList model.days
        |> List.filterMap
            (\( iso, n ) ->
                Date.fromIso iso
                    |> Maybe.map (\day -> Calendar.dot day Theme.Info (Copy.eventCount l n))
            )


{-| In the month span the grid is read-only: the day chosen in the mini month lists its
events here, with a button that makes a new one on that day.
-}
dayList : Context -> { a | toMsg : Msg -> msg } -> Model -> Html msg
dayList ctx config model =
    let
        l =
            Context.locale ctx

        start =
            Date.toEpochDay model.focus * 1440

        ofDay =
            State.occurrences ctx.zone model
                |> List.filter (Occurrence.covers start (start + 1440))
                |> List.sortBy (\o -> ( o.start, o.event.summary ))

        row o =
            ListItem.view
                [ ListItem.meta (Occurrence.timeRange l o)
                , ListItem.onClick (config.toMsg (OpenOccurrence o))
                , ListItem.id ("day-" ++ Agenda.openerId o)
                ]
                (Occurrence.title l o)
    in
    Html.section [ Attr.attribute "aria-label" (Copy.eventsOn l (Format.dateShort l model.focus)), Attr.id "day-events" ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Text.overline (Format.dateShort l model.focus)
            , if List.isEmpty ofDay then
                Text.muted (Copy.agendaEmpty l)

              else
                ListItem.list [ ListItem.bordered, ListItem.ariaLabel (Copy.eventsOn l (Format.dateShort l model.focus)) ] (List.map row ofDay)
            , if Context.mayWrite ctx then
                Button.view [ Button.settings ctx.settings, Button.onClick (config.toMsg (OpenNewOn model.focus)), Button.block, Button.icon Icon.plus, Button.id "create-on-day" ] (Copy.newEventOn l (Format.dateShort l model.focus))

              else
                Html.text ""
            ]
        ]


calendarSection : Context -> { a | toMsg : Msg -> msg, onSettings : CalendarEntry -> msg } -> String -> Maybe (Html msg) -> List CalendarEntry -> Html msg
calendarSection ctx config title action list =
    Html.section [ Attr.attribute "aria-label" title ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Layout.row [ Layout.alignCenter, Layout.justifyBetween ]
                [ Text.overline title, Maybe.withDefault (Html.text "") action ]
            , Layout.stack [ Layout.gap 1 ] (List.map (calendarRow ctx config) list)
            ]
        ]


calendarRow : Context -> { a | toMsg : Msg -> msg, onSettings : CalendarEntry -> msg } -> CalendarEntry -> Html msg
calendarRow ctx config entry =
    let
        l =
            Context.locale ctx
    in
    -- A long name takes two lines: the mark, the checkbox and the gear stay at the first.
    Layout.row [ Layout.alignBaseline, Layout.gap 2 ]
        [ Ui.swatch entry.backgroundColor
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
            (Copy.settingsFor l entry.summary)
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
    let
        l =
            Context.locale ctx
    in
    Alert.view
        [ Alert.settings ctx.settings
        , Alert.tone Theme.Warning
        , Alert.title
            (stale.summary
                ++ (if stale.lastSyncMs > 0 then
                        Copy.lastSynchronised l ++ clockIn ctx.zone (Time.millisToPosix stale.lastSyncMs)

                    else
                        Copy.notSynchronised l
                   )
            )
        , Alert.actions [ Button.view [ Button.settings ctx.settings, Button.small, Button.onClick SyncNow, Button.id ("sync-now-" ++ domId stale.calendarId) ] (Copy.syncNow l) ]
        ]
        stale.failure


periodTitle : Locale -> Model -> String
periodTitle l model =
    let
        ( from, to ) =
            Range.visibleRange model

        last =
            Date.addDays -1 to

        monthYear d =
            monthName l d ++ " " ++ String.fromInt (Date.year d)

        dayTitle day =
            Format.dateLong l day ++ weekText l day
    in
    case model.mode of
        DayMode ->
            dayTitle model.focus

        MonthMode ->
            monthYear model.focus

        _ ->
            if from == last then
                dayTitle from

            else
                (if Date.month from == Date.month last then
                    Copy.dayOf l (Date.day from) ++ " – " ++ Copy.dayOf l (Date.day last) ++ " " ++ monthYear last

                 else if Date.year from == Date.year last then
                    Copy.dayOf l (Date.day from) ++ " " ++ monthName l from ++ " – " ++ Copy.dayOf l (Date.day last) ++ " " ++ monthYear last

                 else
                    Copy.dayOf l (Date.day from) ++ " " ++ monthYear from ++ " – " ++ Copy.dayOf l (Date.day last) ++ " " ++ monthYear last
                )
                    ++ weekText l (Date.addDays 3 from)


weekText : Locale -> Date -> String
weekText l date =
    " · " ++ Copy.Views.week l ++ " " ++ String.fromInt (Date.isoWeek date)


{-| The whole name of the month a date is in, as `Klar.Format` writes it in a long date.
-}
monthName : Locale -> Date -> String
monthName l date =
    Copy.monthName l (Date.month date)


{-| The events of the grid: the occurrences of the period, with the move being
saved drawn as a draft in place of its occurrence.
-}
gridEvents : Locale -> Time.Zone -> Model -> List Occurrence -> List (TimeGrid.Event String)
gridEvents l zone model occurrences =
    case model.moving of
        Just m ->
            TimeGrid.event m.occurrence.key { title = Occurrence.title l m.occurrence, when = m.when } [ TimeGrid.pending, TimeGrid.locked, TimeGrid.keepInSight ]
                :: List.filterMap
                    (\o ->
                        if o.key == m.occurrence.key then
                            Nothing

                        else
                            Just (Occurrence.toGridEvent l zone o)
                    )
                    occurrences

        Nothing ->
            List.map (Occurrence.toGridEvent l zone) occurrences


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx

        ( from, to ) =
            Range.visibleRange model

        occurrences =
            State.occurrences ctx.zone model

        -- The events of every shown calendar. A calendar whose events failed is said in the
        -- alert above the grid (with Try again); the others are drawn.
        loaded =
            if answered then
                Loaded (gridEvents l ctx.zone model occurrences ++ Colleague.events l model.colleague)

            else
                Loading

        -- Until the first answer nobody knows whether the period is empty, so the page does not say so.
        -- An agenda needs its own 30 days; the grid compares the dates itself.
        answered =
            Remote.toMaybe model.calendars
                /= Nothing
                && (model.eventsProblem
                        /= Nothing
                        || (if model.mode == AgendaMode then
                                model.held == Just (Range.fetchRange model)

                            else
                                model.held /= Nothing
                           )
                   )

        previousLabel =
            case model.mode of
                DayMode ->
                    Copy.Views.previousDay l

                WorkWeekMode ->
                    previousWeek

                WeekMode ->
                    previousWeek

                MonthMode ->
                    Copy.Views.previousMonth l

                AgendaMode ->
                    Copy.Views.previousDays l

        nextLabel =
            case model.mode of
                DayMode ->
                    Copy.Views.nextDay l

                MonthMode ->
                    Copy.Views.nextMonth l

                AgendaMode ->
                    Copy.Views.nextDays l

                _ ->
                    case columns of
                        1 ->
                            Copy.Views.nextDay l

                        3 ->
                            Copy.Views.nextThree l

                        _ ->
                            Copy.Views.nextWeek l

        columns =
            Narrow.columns model.narrow

        previousWeek =
            case columns of
                1 ->
                    Copy.Views.previousDay l

                3 ->
                    Copy.Views.previousThree l

                _ ->
                    Copy.Views.previousWeek l

        -- The spans this window has room for. A week that shows one day is that day.
        ( weeks, shown ) =
            case ( columns, List.member model.mode [ WeekMode, WorkWeekMode ] ) of
                ( 1, True ) ->
                    ( [], "day" )

                ( 1, False ) ->
                    ( [], modeKey model.mode )

                ( 3, True ) ->
                    ( [ SegmentedControl.option "week" (Copy.Views.threeDays l) ], "week" )

                ( 3, False ) ->
                    ( [ SegmentedControl.option "week" (Copy.Views.threeDays l) ], modeKey model.mode )

                _ ->
                    ( [ SegmentedControl.option "workweek" (Copy.Views.workWeek l), SegmentedControl.option "week" (Copy.Views.week l) ], modeKey model.mode )
    in
    Layout.stack [ Layout.gap 3 ]
        [ PageHeader.view
            [ PageHeader.title (periodTitle l model)
            , PageHeader.actions
                [ if inSidebar model then
                    Html.text ""

                  else
                    Button.iconOnly [ Button.settings ctx.settings, Button.onClick OpenLists, Button.id Narrow.opener ] Icon.calendar (Copy.Views.calendarsAndDates l)
                , Button.view [ Button.settings ctx.settings, Button.onClick GoToday ] (Copy.Views.today l)
                , Button.iconOnly [ Button.ghost, Button.onClick GoPrevious ] Icon.chevronLeft previousLabel
                , Button.iconOnly [ Button.ghost, Button.onClick GoNext ] Icon.chevronRight nextLabel
                , SegmentedControl.view
                    [ SegmentedControl.settings ctx.settings
                    , SegmentedControl.options
                        (SegmentedControl.option "day" (Copy.Views.day l) :: weeks ++ [ SegmentedControl.option "month" (Copy.Views.month l), SegmentedControl.option "agenda" (Copy.Views.agenda l) ])
                    , SegmentedControl.selected shown
                    , SegmentedControl.onChange SetMode
                    , SegmentedControl.label (Copy.Views.view l)
                    , SegmentedControl.labelHidden
                    ]
                , Choices.view ctx model.choices |> Html.map ChoicesMsg
                , if Context.mayWrite ctx then
                    Button.view [ Button.settings ctx.settings, Button.primary, Button.icon Icon.plus, Button.onClick OpenNew, Button.id "create-event" ] (Copy.create l)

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
                    [ Alert.settings ctx.settings
                    , Alert.tone Theme.Danger
                    , Alert.title (Copy.someFailed l)
                    , Alert.actions [ Button.view [ Button.settings ctx.settings, Button.small, Button.onClick Retry ] (Copy.tryAgain l) ]
                    ]
                    (Api.message l problem)

            Nothing ->
                Html.text ""
        , ContextMenu.view ContextMsg
            [ ContextMenu.ariaLabel (Copy.actions l), ContextMenu.settings ctx.settings ]
            (\key ->
                case List.filter (\o -> o.key == key) occurrences of
                    occ :: _ ->
                        RowMenu.items { locale = l, mayWrite = Context.mayWrite ctx } { open = OpenOccurrence, openPage = OpenPage, reply = Reply, delete = DeleteOccurrence } occ

                    [] ->
                        []
            )
            model.context
        , case model.calendars of
            Failed problem ->
                Alert.view [ Alert.settings ctx.settings, Alert.tone Theme.Danger, Alert.title (Copy.calendarsFailed l), Alert.actions [ Button.view [ Button.settings ctx.settings, Button.small, Button.onClick Retry ] (Copy.tryAgain l) ] ] (Api.message l problem)

            _ ->
                case model.mode of
                    AgendaMode ->
                        Layout.stack []
                            (RemoteView.view [ RemoteView.settings ctx.settings ]
                                loaded
                                (\_ -> [ Agenda.view ctx { onOpen = OpenOccurrence, onMore = LoadMore, toContext = ContextMsg, context = model.context } from (30 * (1 + model.more)) occurrences ])
                            )

                    _ ->
                        let
                            ( fetchFrom, fetchTo ) =
                                Maybe.withDefault (Range.fetchRange model) model.held
                        in
                        TimeGrid.view GridMsg
                            ([ TimeGrid.ariaLabel (Copy.calendar l ++ ", " ++ periodTitle l model)
                             , TimeGrid.settings ctx.settings
                             , TimeGrid.remote Occurrence.ids { from = fetchFrom, to = Date.addDays -1 fetchTo } loaded
                             , TimeGrid.slotMinutes model.choices.value.slotMinutes
                             , TimeGrid.maxHeight 640
                             , TimeGrid.workingHours (WorkingHours.shades model.hours)
                             , TimeGrid.readOnly (not (Context.mayWrite ctx))
                             , TimeGrid.onOpen OpenGridEvent
                             , TimeGrid.onOpenDay GoDay
                             , TimeGrid.onRetry Retry
                             ]
                                ++ (if model.choices.value.workingHoursOnly then
                                        [ TimeGrid.hours (WorkingHours.bounds model.hours) ]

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

        work =
            WorkingHours.bounds model.hours

        minuteOf wall =
            modBy 1440 wall

        outside occ =
            not occ.allDay
                && (occ.end - occ.start < 1440)
                && (Date.compare occ.date range.from /= LT)
                && (Date.compare occ.date range.to /= GT)
                && (minuteOf occ.start >= work.to * 60 || (occ.start // 1440 == occ.end // 1440 && minuteOf occ.end <= work.from * 60))

        hidden =
            List.length (List.filter outside occurrences)
    in
    if model.choices.value.workingHoursOnly && List.member model.mode [ DayMode, WorkWeekMode, WeekMode ] && hidden > 0 then
        Text.muted (Copy.Search.hiddenByHours (Context.locale ctx) hidden)

    else
        Html.text ""
