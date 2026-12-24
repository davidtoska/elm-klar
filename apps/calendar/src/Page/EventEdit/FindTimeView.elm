module Page.EventEdit.FindTimeView exposing (view)

{-| What "Find a time" shows: the wishes, everybody's day with the proposal, and the suggestions.
-}

import Api.Schedule as Schedule exposing (Answer, Question, Search, Status(..), Suggestion, Suggestions)
import Context exposing (Context)
import Copy.FindTime as Copy
import Copy.Holidays as Holidays
import Copy.Rooms as RoomCopy
import Copy.Schedule as ScheduleCopy
import Event.Proposal as Proposal
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Card as Card
import Klar.CheckboxGroup as CheckboxGroup
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Slider as Slider
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Page.EventEdit.FindTime exposing (Msg(..), Need, State, Window, lengthOf, movable, proposalOf)
import Time


view : Context -> Need -> State -> Html Msg
view ctx need state =
    let
        l =
            Context.locale ctx

        back =
            Button.view [ Button.id "find-done", Button.primary, Button.settings ctx.settings, Button.href (Link.internal need.back) ] (Copy.back l)
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.find l)
            , PageHeader.subtitle (Copy.title l need.title)
            , PageHeader.actions [ back ]
            ]
        , if List.isEmpty need.guests then
            EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.icon Icon.users, EmptyState.title (Copy.addPeople l), EmptyState.description (Copy.addPeopleHelp l) ]

          else if not (movable need) then
            EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.icon Icon.clock, EmptyState.title (Copy.noTime l), EmptyState.description (Copy.noTimeHelp l) ]

          else
            Layout.grid [ Layout.columns 3, Layout.minColumn 260, Layout.gap 4 ]
                [ Layout.stack [ Layout.columnSpan 2, Layout.gap 4 ]
                    [ dayView ctx need state
                    , suggestionsView ctx need state
                    ]
                , wishes ctx need state
                ]
        ]


wishes : Context -> Need -> State -> Html Msg
wishes ctx need state =
    let
        l =
            Context.locale ctx

        minutes =
            state.sliding |> Maybe.withDefault (proposalOf ctx need state |> Maybe.map lengthOf |> Maybe.withDefault 30)

        named guest =
            Remote.toMaybe state.day
                |> Maybe.andThen (\a -> List.filter (\p -> p.id == guest) a.people |> List.head)
                |> Maybe.map .name
                |> Maybe.withDefault (String.split ":" guest |> List.reverse |> List.head |> Maybe.withDefault guest)
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view [ Card.title (Copy.days l) ]
            [ Calendar.view StripMsg
                [ Calendar.ariaLabel (Copy.days l)
                , Calendar.settings ctx.settings
                , Calendar.min ctx.today
                , Calendar.remote (Remote.map (markers l) state.found)
                , Calendar.onRetry RetrySearch
                ]
                (Calendar.setToday ctx.today state.strip)
            ]
        , Slider.view
            [ Slider.id "find-length"
            , Slider.label (Copy.length l)
            , Slider.min 15
            , Slider.max 240
            , Slider.step 5
            , Slider.value (toFloat minutes)
            , Slider.valueFormat (\v -> Copy.minutes l (round v))
            , Slider.onInput Sliding
            , Slider.onCommit SetLength
            , Slider.settings ctx.settings
            ]
        , CheckboxGroup.view
            [ CheckboxGroup.id "find-required"
            , CheckboxGroup.label (Copy.mustBeThere l)
            , CheckboxGroup.hint (Copy.mustHint l)
            , CheckboxGroup.options (List.map (\g -> CheckboxGroup.option g (named g)) need.guests)
            , CheckboxGroup.selected (List.filter (\g -> not (List.member g state.optional)) need.guests)
            , CheckboxGroup.onChange SetRequired
            , CheckboxGroup.settings ctx.settings
            ]
        , Switch.view [ Switch.id "find-need-room", Switch.label (Copy.needRoom l), Switch.hint (Copy.needRoomHint l), Switch.checked state.needRoom, Switch.onCheck SetNeedRoom, Switch.settings ctx.settings ]
        , if state.needRoom then
            Layout.stack [ Layout.gap 3 ]
                [ Select.view SiteMsg
                    [ Select.label (RoomCopy.site l)
                    , Select.options (Select.option "" (Copy.anySite l) :: List.map (\s -> Select.option s.id s.name) need.sites)
                    , Select.settings ctx.settings
                    ]
                    state.site
                , CheckboxGroup.view
                    [ CheckboxGroup.id "find-features"
                    , CheckboxGroup.label (RoomCopy.equipment l)
                    , CheckboxGroup.options (List.map (\f -> CheckboxGroup.option f (RoomCopy.feature l f)) RoomCopy.features)
                    , CheckboxGroup.selected state.features
                    , CheckboxGroup.onChange SetFeatures
                    , CheckboxGroup.settings ctx.settings
                    ]
                ]

          else
            Html.text ""
        ]


markers : Locale -> Suggestions -> List Calendar.Marker
markers l found =
    List.filterMap (\( iso, n ) -> Date.fromIso iso |> Maybe.map (\day -> Calendar.count day n (Copy.ruler l n))) found.perDay


dayView : Context -> Need -> State -> Html Msg
dayView ctx need state =
    let
        l =
            Context.locale ctx

        day =
            (TimeGrid.visibleRange state.grid).from

        window =
            proposalOf ctx need state

        shown =
            window
                |> Maybe.map (\w -> Remote.toMaybe state.day |> Maybe.map (\a -> Proposal.columns w a.people) |> Maybe.withDefault [])
                |> Maybe.withDefault []

        weekday =
            weekdayOf day

        resources =
            List.map (\c -> { id = c.person.id, label = columnLabel l c.person }) shown

        hidden =
            Remote.toMaybe state.day |> Maybe.map (\a -> ( List.length (Proposal.shownPeople a.people), a.withCalendar )) |> Maybe.withDefault ( 0, 0 )
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
            [ Button.iconOnly [ Button.id "find-previous", Button.settings ctx.settings, Button.onClick (StepDay -1), Button.disabled (Date.compare day ctx.today /= GT) ] Icon.chevronLeft (RoomCopy.previousDay l)
            , Button.iconOnly [ Button.id "find-next", Button.settings ctx.settings, Button.onClick (StepDay 1) ] Icon.chevronRight (RoomCopy.nextDay l)
            , Html.h2 [] [ Html.text (Maybe.map (\w -> dayText l day ++ ", " ++ timeText ctx w) window |> Maybe.withDefault (dayText l day)) ]
            ]
        , if List.isEmpty shown then
            Html.text ""

          else
            Layout.row [ Layout.gap 2, Layout.wrap, Layout.id "find-standing" ]
                (List.map (\c -> Badge.view [ Badge.tone (Proposal.toneOf c.standing), Badge.settings ctx.settings ] (c.person.name ++ ": " ++ ScheduleCopy.statusName l c.standing)) shown
                    ++ List.map (\p -> Badge.view [ Badge.tone Theme.Neutral, Badge.settings ctx.settings ] (p.name ++ ": " ++ ScheduleCopy.statusName l NoCalendar)) (nameless state)
                )
        , TimeGrid.view GridMsg
            [ TimeGrid.ariaLabel (Copy.columnsLabel l (dayText l day))
            , TimeGrid.settings ctx.settings
            , TimeGrid.remote Ids.string { from = day, to = day } (Remote.map (\_ -> List.concatMap (eventsOf ctx need day window) shown) state.day)
            , TimeGrid.resources Ids.string resources
            , TimeGrid.resourceWorkingHours Ids.string
                (List.map (\c -> { id = c.person.id, workingHours = Proposal.workingMinutes ctx.zone day c.person |> List.map (\w -> { days = [ weekday ], from = w.from, to = w.to }) }) shown)
            , TimeGrid.slotMinutes 30
            , TimeGrid.maxHeight 520
            , TimeGrid.onRetry RetryDay
            ]
            state.grid
        , Text.muted
            (Copy.gridHelp l
                ++ (if Tuple.second hidden > Tuple.first hidden then
                        " " ++ Copy.firstPeople l (Tuple.first hidden) (Tuple.second hidden)

                    else
                        ""
                   )
            )
        ]


nameless : State -> List Schedule.Person
nameless state =
    Remote.toMaybe state.day |> Maybe.map (\a -> List.filter (\p -> p.status == NoCalendar) a.people) |> Maybe.withDefault []


columnLabel : Locale -> Schedule.Person -> String
columnLabel l person =
    if person.isRoom then
        person.name ++ " · " ++ String.fromInt person.capacity

    else if person.me then
        ScheduleCopy.you l person.name

    else
        person.name


{-| The time taken in one column, and the proposal on top of it. The proposal is no
`TimeGrid.pending` event: that says "saving", and nothing is being saved here.
-}
eventsOf : Context -> Need -> Date -> Maybe Window -> Proposal.Column -> List (TimeGrid.Event String)
eventsOf ctx need day window column =
    let
        l =
            Context.locale ctx

        place =
            TimeGrid.resource Ids.string column.person.id

        taken index block =
            TimeGrid.event ("busy-" ++ column.person.id ++ "-" ++ String.fromInt index)
                { title = block.title |> Maybe.withDefault (ScheduleCopy.statusName l block.kind)
                , when =
                    if block.allDay then
                        TimeGrid.AllDay { from = day, to = day }

                    else
                        TimeGrid.Timed { start = Time.millisToPosix block.startMs, end = Time.millisToPosix block.endMs }
                }
                [ place, TimeGrid.tone Theme.Neutral, TimeGrid.locked ]
    in
    (window
        |> Maybe.map
            (\w ->
                [ TimeGrid.event (Proposal.draftId column.person.id)
                    { title =
                        if String.trim need.title == "" then
                            Copy.proposal l

                        else
                            need.title
                    , when = TimeGrid.Timed w
                    }
                    [ place, TimeGrid.tone (Proposal.toneOf column.standing), TimeGrid.detail (ScheduleCopy.statusName l column.standing) ]
                ]
            )
        |> Maybe.withDefault []
    )
        ++ List.indexedMap taken column.person.busy


{-| "Wednesday 3 February 2027".
-}
dayText : Locale -> Date -> String
dayText l day =
    Locale.weekdayLong l (Date.weekday day) ++ " " ++ Format.dateLong l day


timeText : Context -> Window -> String
timeText ctx window =
    Format.time ctx.zone window.start ++ " – " ++ Format.time ctx.zone window.end


weekdayOf : Date -> Time.Weekday
weekdayOf day =
    case Date.weekday day of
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


suggestionsView : Context -> Need -> State -> Html Msg
suggestionsView ctx need state =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.suggestions l) ]
        (RemoteView.view [ RemoteView.settings ctx.settings, RemoteView.onRetry RetrySearch ]
            state.found
            (\found ->
                [ Layout.stack [ Layout.gap 3 ]
                    ((if List.isEmpty found.items then
                        EmptyState.view
                            [ EmptyState.settings ctx.settings
                            , EmptyState.compact
                            , EmptyState.title (Copy.noFit l)
                            , EmptyState.description (Maybe.map (Copy.blocked l) found.blocker |> Maybe.withDefault (Copy.noRoomFree l))
                            ]

                      else
                        ListItem.keyedList [ ListItem.ariaLabel (Copy.suggestions l), ListItem.settings ctx.settings ]
                            (List.map (\s -> ( String.fromInt s.startMs, suggestionRow ctx need state s )) found.items)
                     )
                        :: List.map (holidayLine ctx l) found.excluded
                    )
                ]
            )
        )


holidayLine : Context -> Locale -> { date : String, holiday : String, site : String } -> Html Msg
holidayLine ctx l d =
    Alert.view [ Alert.tone Theme.Info, Alert.compact, Alert.settings ctx.settings ]
        (Copy.excluded l { day = Date.fromIso d.date |> Maybe.map (dayText l) |> Maybe.withDefault d.date, holiday = Holidays.name l d.holiday, site = d.site })


suggestionRow : Context -> Need -> State -> Suggestion -> Html Msg
suggestionRow ctx need state s =
    let
        l =
            Context.locale ctx

        window =
            { start = Time.millisToPosix s.startMs, end = Time.millisToPosix s.endMs }

        text =
            dayText l (Date.fromPosix ctx.zone window.start) ++ ", " ++ timeText ctx window

        chosen =
            proposalOf ctx need state == Just window

        notes =
            [ if List.isEmpty s.cannot then
                Just (Copy.everybody l)

              else
                Just (Copy.without l s.cannot)
            , if s.overFocus then
                Just (Copy.overFocus l)

              else
                Nothing
            , List.head s.rooms |> Maybe.map (\r -> Copy.roomsFree l (r.name ++ " (" ++ RoomCopy.seats l r.capacity ++ ")") s.roomCount)
            ]
    in
    ListItem.view
        ([ ListItem.id ("find-pick-" ++ String.fromInt s.startMs)
         , ListItem.secondary (String.join ", " (List.filterMap identity notes))
         , ListItem.onClick (Pick s)
         , ListItem.selected chosen
         ]
            ++ (if chosen then
                    [ ListItem.trailing [ Badge.view [ Badge.tone Theme.Success, Badge.settings ctx.settings ] (Copy.picked l) ] ]

                else
                    []
               )
        )
        text
