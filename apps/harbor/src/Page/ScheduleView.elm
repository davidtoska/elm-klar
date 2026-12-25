module Page.ScheduleView exposing (overlays, view)

{-| The schedule on the screen (H29): the toolbar, the utilisation, the calendar and the backlog at the left, the grid at the right, and the booking dialog.
-}

import Api.Schedule as Schedule exposing (Booking, Job, Plan, Resource)
import Context exposing (Context)
import Copy.Schedule as T
import Dict
import Html exposing (Html)
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Splitter as Splitter
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toast as Toast
import Page.ScheduleForm as ScheduleForm exposing (Target(..))
import Page.ScheduleModel exposing (Model, Msg(..), Span(..), action, jobs, manages, resources, shownResources, slot)
import Time


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        locale =
            ctx.locale

        button attributes =
            Button.view (Button.settings ctx.settings :: attributes)

        moving =
            Maybe.map (action >> (==) "rebook") model.form |> Maybe.withDefault False
    in
    [ Modal.view ModalMsg
        [ Modal.settings ctx.settings
        , Modal.busy model.busy
        , Modal.small
        , Modal.onRequestClose CloseDialog
        , Modal.footerStart
            (if moving then
                [ button [ Button.danger, Button.id "booking-cancel", Button.ariaDisabled model.busy, Button.onClick CancelBooking ] (T.cancelBooking locale) ]

             else
                []
            )
        , Modal.footer
            [ button [ Button.secondary, Button.disabled model.busy, Button.onClick CloseDialog ] (T.close locale)
            , button [ Button.primary, Button.id "booking-save", Button.loading model.busy, Button.onClick Save ] (T.save locale)
            ]
        ]
        model.modal
        (if moving then
            T.moveBooking locale

         else
            T.scheduleWork locale
        )
        [ Maybe.map (ScheduleForm.view ctx (jobs model) (resources model)) model.form |> Maybe.map (Html.map FormMsg) |> Maybe.withDefault (Html.text "") ]
    , Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toast
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (T.schedule locale)
            , PageHeader.subtitle
                (if manages ctx then
                    T.intro locale

                 else
                    T.introRead locale
                )
            ]
        , toolbar ctx model
        , utilisation ctx model
        , Splitter.view SplitMsg
            [ Splitter.height 760, Splitter.stackBelow 760, Splitter.stackedAsContent, Splitter.settings ctx.settings ]
            model.split
            [ Splitter.pane (T.toSchedule locale) (aside ctx model) |> Splitter.minPixels 270
            , Splitter.pane (T.plan locale) (gridView ctx model) |> Splitter.minPixels 420
            ]
        ]


toolbar : Context -> Model -> Html Msg
toolbar ctx model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        range =
            TimeGrid.visibleRange model.grid

        period =
            case ( model.span, model.day ) of
                ( Day, Just day ) ->
                    Format.dateLong locale day

                _ ->
                    Format.date locale range.from ++ " – " ++ Format.date locale range.to
    in
    Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignEnd ]
        [ Layout.row [ Layout.gap 1 ]
            [ Button.iconOnly [ Button.secondary, Button.id "schedule-previous", Button.onClick (Step -1), Button.settings settings ] Icon.chevronLeft (T.previous locale)
            , Button.view [ Button.secondary, Button.id "schedule-today", Button.onClick GoToday, Button.settings settings ] (T.today locale)
            , Button.iconOnly [ Button.secondary, Button.id "schedule-next", Button.onClick (Step 1), Button.settings settings ] Icon.chevronRight (T.next locale)
            ]
        , SegmentedControl.view
            [ SegmentedControl.id "schedule-span"
            , SegmentedControl.label (T.span locale)
            , SegmentedControl.options
                [ SegmentedControl.option Day (T.day locale)
                , SegmentedControl.option WorkWeek (T.workWeek locale)
                , SegmentedControl.option Month (T.month locale)
                ]
            , SegmentedControl.selected model.span
            , SegmentedControl.onChange SetSpan
            , SegmentedControl.settings settings
            ]
        , MultiSelect.view ShownMsg
            [ MultiSelect.label (T.resources locale)
            , MultiSelect.options (List.map (\r -> Select.option r.id r.name) (resources model))
            , MultiSelect.placeholder (String.join ", " (List.map .name (shownResources model)))
            , MultiSelect.maxSelected 8
            , MultiSelect.maxVisibleChips 2
            , MultiSelect.clearable
            , MultiSelect.settings settings
            ]
            model.shown
        , Text.paragraph period
        ]


{-| Booked against working hours of the shown teams, for the days the grid shows.
-}
utilisation : Context -> Model -> Html Msg
utilisation ctx model =
    let
        locale =
            ctx.locale

        hours minutes =
            Format.decimalUpTo locale 1 (toFloat minutes / 60)

        share r =
            if r.available == 0 then
                Format.percent locale 0 0

            else
                Format.percent locale 0 (toFloat r.booked / toFloat r.available)
    in
    case shownResources model of
        [] ->
            Html.text ""

        shown ->
            Stat.row
                (List.map
                    (\r ->
                        Stat.view
                            [ Stat.id ("utilisation-" ++ r.id)
                            , Stat.label r.name
                            , Stat.value (hours r.booked)
                            , Stat.unit (T.hoursUnit locale)
                            , Stat.caption (T.ofHours locale (hours r.available) (share r))
                            , Stat.size Theme.Small
                            , Stat.settings ctx.settings
                            ]
                    )
                    shown
                )


aside : Context -> Model -> Html Msg
aside ctx model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 4, Layout.padding 2 ]
        [ Calendar.view CalendarMsg
            [ Calendar.ariaLabel (T.calendar locale)
            , Calendar.remote (Remote.map (dots ctx) model.dots)
            , Calendar.onRetry RetryAside
            , Calendar.settings ctx.settings
            ]
            model.calendar
        , Text.subheading (T.toSchedule locale)
        , ListItem.viewRemote
            [ ListItem.ariaLabel (T.toSchedule locale)
            , ListItem.listId "schedule-backlog"
            , ListItem.onRetry RetryAside
            , ListItem.emptyState [ EmptyState.title (T.nothingWaits locale), EmptyState.description (T.nothingWaitsHint locale) ]
            , ListItem.settings ctx.settings
            ]
            (Remote.map (List.map (\job -> ( job.id, jobRow ctx model job ))) model.backlog)
        , case jobs model |> List.filter (\j -> Just j.id == model.chosen) |> List.head of
            Just job ->
                -- A row has room for one line; the chosen job says all of it.
                Text.paragraph (about locale job)

            Nothing ->
                Html.text ""
        ]


dots : Context -> List Booking -> List Calendar.Marker
dots ctx bookings =
    List.foldl (\b -> Dict.update (Date.fromPosix (Settings.zone ctx.settings) b.start |> Date.toIso) (Maybe.withDefault 0 >> (+) 1 >> Just)) Dict.empty bookings
        |> Dict.toList
        |> List.filterMap (\( day, count ) -> Date.fromIso day |> Maybe.map (\date -> Calendar.dot date Theme.Info (T.onDay ctx.locale count)))


about : Locale -> Job -> String
about locale job =
    [ job.customer
    , job.site
    , job.city
    , job.orderNumber
    , T.perHours locale job.hours
    , if job.access == "" then
        ""

      else
        T.access locale job.access
    , Date.fromIso job.earliest |> Maybe.map (Format.date locale >> T.earliest locale) |> Maybe.withDefault ""
    ]
        |> List.filter ((/=) "")
        |> String.join " · "


jobRow : Context -> Model -> Job -> Html Msg
jobRow ctx model job =
    let
        locale =
            ctx.locale
    in
    ListItem.view
        (ListItem.secondary (about locale job)
            :: (if manages ctx then
                    [ ListItem.onClick (Choose job.id)
                    , ListItem.selected (model.chosen == Just job.id)
                    , ListItem.trailing
                        [ Button.view
                            [ Button.secondary, Button.small, Button.id ("schedule-" ++ job.id), Button.ariaLabel (T.scheduleNamed locale job.title), Button.onClick (Ask job), Button.settings ctx.settings ]
                            (T.scheduleIt locale)
                        ]
                    ]

                else
                    []
               )
        )
        job.title


gridView : Context -> Model -> Html Msg
gridView ctx model =
    let
        shown =
            shownResources model

        minutes window =
            { days = [ weekday window.weekday ], from = window.from, to = window.to }
    in
    TimeGrid.view GridMsg
        [ TimeGrid.ariaLabel (T.schedule ctx.locale)
        , TimeGrid.settings ctx.settings
        , TimeGrid.remote Ids.string (TimeGrid.visibleRange model.grid) (Remote.map (events ctx.locale model shown) model.plan)
        , TimeGrid.resources Ids.string (List.map (\r -> { id = r.id, label = r.name }) shown)
        , TimeGrid.resourceWorkingHours Ids.string (List.map (\r -> { id = r.id, workingHours = List.map minutes r.hours }) shown)
        , TimeGrid.hours { from = 6, to = 18 }
        , TimeGrid.slotMinutes slot
        , TimeGrid.readOnly (not (manages ctx) || model.span == Month)
        , TimeGrid.onOpen OpenBooking
        , TimeGrid.onOpenDay OpenDay
        , TimeGrid.onRetry Retry
        ]
        model.grid


{-| The bookings of the shown teams, with the gesture being saved drawn in place of the one it moves.
-}
events : Locale -> Model -> List Resource -> Plan -> List (TimeGrid.Event String)
events locale model shown plan =
    let
        ids =
            List.map .id shown

        moved b =
            Maybe.andThen .booking model.saving |> Maybe.map (.id >> (==) b.id) |> Maybe.withDefault False

        fromBooking b =
            TimeGrid.event b.id
                { title = b.title, when = TimeGrid.Timed { start = b.start, end = b.end } }
                (TimeGrid.resource Ids.string b.resource
                    :: TimeGrid.detail b.customer
                    :: (if b.done then
                            [ TimeGrid.locked, TimeGrid.tone Theme.Neutral ]

                        else
                            []
                       )
                )

        holidays =
            plan.holidays
                |> List.concatMap
                    (\holiday ->
                        List.map
                            (\id ->
                                TimeGrid.event ("holiday-" ++ Date.toIso holiday.day ++ "-" ++ id)
                                    { title = Locale.pick locale { en = holiday.name, nb = holiday.nameNb }, when = TimeGrid.AllDay { from = holiday.day, to = holiday.day } }
                                    [ TimeGrid.resource Ids.string id, TimeGrid.locked, TimeGrid.tone Theme.Warning ]
                            )
                            (if model.span == Month then
                                List.take 1 ids

                             else
                                ids
                            )
                    )

        draft =
            case model.saving of
                Just d ->
                    [ TimeGrid.event (Maybe.map .id d.booking |> Maybe.withDefault "draft")
                        { title = d.title, when = d.when }
                        [ TimeGrid.resource Ids.string d.resource, TimeGrid.pending ]
                    ]

                Nothing ->
                    []
    in
    holidays
        ++ (plan.bookings |> List.filter (\b -> List.member b.resource ids && not (moved b)) |> List.map fromBooking)
        ++ draft


weekday : Int -> Time.Weekday
weekday number =
    case number of
        1 ->
            Time.Mon

        2 ->
            Time.Tue

        3 ->
            Time.Wed

        4 ->
            Time.Thu

        5 ->
            Time.Fri

        6 ->
            Time.Sat

        _ ->
            Time.Sun
