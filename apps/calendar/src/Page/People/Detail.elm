module Page.People.Detail exposing (Model, Msg, enter, init, isDirty, left, quietly, update, view)

{-| One person (screen 15, N13a): who they are and what the clock is there, their week as free and
taken time, their days away, and their working hours, which only they change themselves.
-}

import Api.Away as Away exposing (Stretch)
import Api.People as People exposing (Detail, Hour, Person)
import Api.Schedule as Schedule exposing (Answer)
import Context exposing (Context, Out(..))
import Copy.People as Copy
import Copy.Schedule as ScheduleCopy
import Event.Proposal as Proposal
import Html exposing (Html)
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Links
import Page.People.Hours as Hours
import Page.Status as Status
import Route
import Time
import Zone


type alias Model =
    { email : String
    , detail : Remote Detail
    , grid : TimeGrid.State
    , asked : Maybe Date
    , week : Remote Answer
    , away : Remote (List Stretch)
    , hours : Hours.Model
    }


type Msg
    = GotDetail String (Result Problem Detail)
    | GotWeek String Date (Result Problem Answer)
    | GotAway String (Result Problem (List Stretch))
    | GridMsg TimeGrid.Msg
    | Step (TimeGrid.State -> TimeGrid.State)
    | HoursMsg Hours.Msg
    | RetryDetail
    | RetryWeek
    | RetryAway
    | ChangeAway


init : String -> Model
init seed =
    { email = ""
    , detail = Remote.NotAsked
    , grid = TimeGrid.init "person-week" |> TimeGrid.setSpan (TimeGrid.week Time.Mon)
    , asked = Nothing
    , week = Remote.NotAsked
    , away = Remote.NotAsked
    , hours = Hours.init (seed ++ "-person")
    }


isDirty : Model -> Bool
isDirty model =
    Hours.isDirty model.hours


{-| The page of a person was opened. Hours typed and not saved stay when it is the same person.
-}
enter : Context -> String -> Model -> ( Model, Cmd Msg )
enter ctx email model =
    let
        fresh =
            init ""

        next =
            if model.email == email then
                model

            else
                { fresh | email = email, hours = Hours.again model.hours, grid = TimeGrid.showDate ctx.today fresh.grid }
    in
    readAll ctx next |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, toMorning next ])


{-| Scrolls the hours to the morning, once it is known that the person has any: `reveal` waits for the grid,
and one still waiting would meet that of the next person.
-}
toMorning : Model -> Cmd Msg
toMorning model =
    if Remote.toMaybe model.detail |> Maybe.map (.person >> .hasCalendar) |> Maybe.withDefault False then
        Cmd.map GridMsg (TimeGrid.reveal (7 * 60) model.grid)

    else
        Cmd.none


quietly : Context -> Model -> ( Model, Cmd Msg )
quietly =
    readAll


readAll : Context -> Model -> ( Model, Cmd Msg )
readAll ctx model =
    let
        ( next, cmd ) =
            askWeek ctx { model | detail = Remote.refresh model.detail, away = Remote.refresh model.away }
    in
    ( next, Cmd.batch [ cmd, People.detail model.email (GotDetail model.email), Away.of_ model.email (GotAway model.email) ] )


askWeek : Context -> Model -> ( Model, Cmd Msg )
askWeek ctx model =
    let
        shown =
            TimeGrid.visibleRange model.grid

        week =
            if model.asked == Just shown.from then
                Remote.refresh model.week

            else
                Remote.Loading
    in
    ( { model | asked = Just shown.from, week = week }
    , Schedule.freeBusy
        { people = [ model.email ]
        , rooms = []
        , from = Date.toIso shown.from ++ "T00:00"
        , to = Date.toIso (Date.addDays 1 shown.to) ++ "T00:00"
        , zone = ctx.zoneName
        , allDay = False
        , exclude = Nothing
        }
        (GotWeek model.email shown.from)
    )


{-| An answer that came after the page was left. The page on the screen is another person's, or was read anew.
-}
left : Locale -> Msg -> List Out
left l msg =
    case msg of
        HoursMsg inner ->
            Hours.left l inner

        _ ->
            []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        quiet ( next, cmd ) =
            ( next, cmd, [] )

        moved grid =
            if (TimeGrid.visibleRange grid).from == (TimeGrid.visibleRange model.grid).from then
                ( { model | grid = grid }, Cmd.none )

            else
                askWeek ctx { model | grid = grid }
    in
    case msg of
        GotDetail email result ->
            if email /= model.email then
                quiet ( model, Cmd.none )

            else
                let
                    next =
                        { model
                            | detail = Remote.settle model.detail result
                            , hours = result |> Result.map (\d -> Hours.fill d model.hours) |> Result.withDefault model.hours
                        }
                in
                quiet
                    ( next
                    , if Remote.toMaybe model.detail == Nothing then
                        toMorning next

                      else
                        Cmd.none
                    )

        GotWeek email from result ->
            if email /= model.email || model.asked /= Just from then
                quiet ( model, Cmd.none )

            else
                quiet
                    ( { model | week = Remote.settle model.week result }
                    , Cmd.none
                    )

        GotAway email result ->
            if email /= model.email then
                quiet ( model, Cmd.none )

            else
                quiet ( { model | away = Remote.settle model.away result }, Cmd.none )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid
            in
            moved grid |> Tuple.mapSecond (\more -> Cmd.batch [ Cmd.map GridMsg cmd, more ]) |> quiet

        Step step ->
            quiet (moved (step model.grid))

        HoursMsg inner ->
            let
                ( hours, cmd, result ) =
                    Hours.update ctx (Remote.toMaybe model.detail) inner model.hours

                next =
                    { model | hours = hours }

                wrapped =
                    Cmd.map HoursMsg cmd
            in
            case result of
                Hours.Quiet ->
                    ( next, wrapped, [] )

                Hours.Changed detail ->
                    -- The form says that it is saved; a toast would lie on top of its button.
                    askWeek ctx { next | detail = Remote.Loaded detail }
                        |> (\( done, more ) -> ( done, Cmd.batch [ wrapped, more ], [ SettingsChanged ] ))

                Hours.Lost ->
                    ( next, wrapped, [ SessionLost ] )

                Hours.ReadAgain ->
                    ( next, Cmd.batch [ wrapped, People.detail model.email (GotDetail model.email) ], [] )

        RetryDetail ->
            quiet ( { model | detail = Remote.refresh model.detail }, People.detail model.email (GotDetail model.email) )

        RetryWeek ->
            quiet (askWeek ctx model)

        RetryAway ->
            quiet ( { model | away = Remote.refresh model.away }, Away.of_ model.email (GotAway model.email) )

        ChangeAway ->
            ( model, Cmd.none, [ OpenDaysAway "person-away" ] )



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    Status.ofRecord ctx { href = Route.href Route.People, label = Copy.back (Context.locale ctx) } model.detail (\_ -> viewRecord ctx model)


viewRecord : Context -> Model -> Html Msg
viewRecord ctx model =
    Layout.stack [ Layout.gap 4 ] <|
        header ctx model
            :: RemoteView.view [ RemoteView.id "person", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ]
                model.detail
                (\detail ->
                    [ Layout.stack [ Layout.gap 4 ]
                        [ Layout.grid [ Layout.columns 2, Layout.minColumn 320, Layout.gap 4 ] [ facts ctx detail, awayCard ctx detail model.away ]
                        , weekCard ctx detail model
                        , hoursCard ctx detail model.hours
                        ]
                    ]
                )


{-| The page's heading is there before the person is, and also when they cannot be read.
-}
header : Context -> Model -> Html Msg
header ctx model =
    let
        l =
            Context.locale ctx

        back =
            PageHeader.backLink { href = Route.href Route.People, label = Copy.back l }
    in
    case Remote.toMaybe model.detail of
        Nothing ->
            PageHeader.view [ back, PageHeader.title model.email ]

        Just detail ->
            PageHeader.view (back :: about ctx detail)


about : Context -> Detail -> List (PageHeader.Attribute Msg)
about ctx { person, me } =
    let
        l =
            Context.locale ctx
    in
    [ PageHeader.title person.name
    , PageHeader.subtitle (String.join " · " (List.filter ((/=) "") [ person.title, person.department, person.site ]))
    , PageHeader.badges
        (if person.active then
            []

         else
            [ Badge.view [ Badge.tone Theme.Warning, Badge.settings ctx.settings ] (Copy.inactive l) ]
        )
    , PageHeader.actions
        (if not me && person.active && List.member "calendar.write" ctx.permissions then
            [ Button.view [ Button.primary, Button.id "person-meet", Button.icon Icon.calendar, Button.href (Link.internal (Links.meetWith person.email)), Button.settings ctx.settings ] (Copy.meet l) ]

         else
            []
        )
    ]


facts : Context -> Detail -> Html Msg
facts ctx { person } =
    let
        l =
            Context.locale ctx

        text label value =
            if value == "" then
                []

            else
                [ DescriptionList.text label value ]
    in
    Card.view [ Card.title (Copy.facts l) ]
        [ Layout.row [ Layout.gap 4, Layout.alignStart ]
            [ Avatar.view [ Avatar.decorative, Avatar.settings ctx.settings ] person.name
            , DescriptionList.view [ DescriptionList.settings ctx.settings ]
                (List.concat
                    [ [ DescriptionList.html (Copy.localTime l) (Layout.stack [ Layout.gap 0, Layout.id "person-time" ] [ Text.strong (Format.time (Time.customZone person.offset []) ctx.now), Text.muted (person.zone ++ ". " ++ difference ctx person) ])
                      , DescriptionList.html (Copy.email l) (Link.external ("mailto:" ++ person.email) |> Maybe.map (\target -> Link.view [ Link.settings ctx.settings ] target person.email) |> Maybe.withDefault (Html.text person.email))
                      ]
                    , text (Copy.team l) person.team
                    , text (Copy.role l) (Copy.roleName l person.role)
                    , if person.manager == "" then
                        []

                      else
                        [ DescriptionList.html (Copy.manager l) (Link.view [ Link.settings ctx.settings ] (Link.internal (Links.person person.managerEmail)) person.manager) ]
                    , [ DescriptionList.text (Copy.account l) (Copy.yesNo l person.hasAccount) ]
                    ]
                )
            ]
        ]


difference : Context -> Person -> String
difference ctx person =
    let
        l =
            Context.locale ctx

        minutes =
            person.offset - Zone.offsetAt ctx.zone ctx.now
    in
    Copy.difference l minutes (Format.duration l (abs minutes * 60000))


awayCard : Context -> Detail -> Remote (List Stretch) -> Html Msg
awayCard ctx detail away =
    let
        l =
            Context.locale ctx

        days stretch =
            if stretch.from == stretch.to then
                Format.dateLong l stretch.from

            else
                Format.dateLong l stretch.from ++ " – " ++ Format.dateLong l stretch.to

        list =
            if detail.person.hasCalendar then
                RemoteView.view [ RemoteView.id "person-away-list", RemoteView.onRetry RetryAway, RemoteView.settings ctx.settings ]
                    away
                    (\items ->
                        if List.isEmpty items then
                            [ Text.muted (Copy.awayNone l) ]

                        else
                            [ ListItem.list [ ListItem.ariaLabel (Copy.away l) ]
                                (List.map (\s -> ListItem.view [ ListItem.icon Icon.calendar, ListItem.secondary s.note ] (days s)) items)
                            ]
                    )

            else
                [ Text.muted (Copy.awayNone l) ]
    in
    Card.view [ Card.title (Copy.away l) ]
        [ Layout.stack [ Layout.gap 3, Layout.alignStart ]
            (list
                ++ [ if detail.me && List.member "calendar.write" ctx.permissions then
                        Button.view [ Button.id "person-away", Button.onClick ChangeAway, Button.settings ctx.settings ] (Copy.awayChange l)

                     else
                        Html.text ""
                   ]
            )
        ]


weekCard : Context -> Detail -> Model -> Html Msg
weekCard ctx detail model =
    let
        l =
            Context.locale ctx

        shown =
            TimeGrid.visibleRange model.grid

        first answer =
            List.head answer.people

        working =
            Remote.toMaybe model.week
                |> Maybe.andThen first
                |> Maybe.map
                    (\p ->
                        List.range 0 6
                            |> List.map (\n -> Date.addDays n shown.from)
                            |> List.concatMap (\day -> Proposal.workingMinutes ctx.zone day p |> List.map (\w -> { days = [ weekdayOf day ], from = w.from, to = w.to }))
                    )
                |> Maybe.withDefault []
    in
    Card.view
        [ Card.title
            (if detail.me then
                Copy.ownWeek l

             else
                Copy.week l
            )
        ]
        (if detail.person.hasCalendar then
            [ Layout.stack [ Layout.gap 3 ]
                [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
                    [ Button.iconOnly [ Button.id "person-previous", Button.settings ctx.settings, Button.onClick (Step TimeGrid.showPrevious) ] Icon.chevronLeft (Copy.previousWeek l)
                    , Button.iconOnly [ Button.id "person-next", Button.settings ctx.settings, Button.onClick (Step TimeGrid.showNext) ] Icon.chevronRight (Copy.nextWeek l)
                    , Text.strong (Format.date l shown.from ++ " – " ++ Format.date l shown.to)
                    ]
                , TimeGrid.view GridMsg
                    [ TimeGrid.ariaLabel (Copy.week l)
                    , TimeGrid.settings ctx.settings
                    , TimeGrid.readOnly True
                    , TimeGrid.remote Ids.string shown (Remote.map (first >> Maybe.map (eventsOf ctx detail.person) >> Maybe.withDefault []) model.week)
                    , TimeGrid.workingHours working
                    , TimeGrid.maxHeight 480
                    , TimeGrid.onRetry RetryWeek
                    ]
                    model.grid
                , Text.muted (Copy.weekHelp l)
                ]
            ]

         else
            [ EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.icon Icon.calendar, EmptyState.title (Copy.noCalendar l) ] ]
        )


{-| The time that is taken: a title where the reader may read the event, else only the kind.
-}
eventsOf : Context -> Person -> Schedule.Person -> List (TimeGrid.Event String)
eventsOf ctx person answer =
    let
        -- Half a day in from each end, so that a change of the clock does not move the date.
        dateAt ms =
            Date.fromPosix (Time.customZone person.offset []) (Time.millisToPosix ms)

        half =
            12 * 3600 * 1000

        taken index block =
            TimeGrid.event (String.fromInt index)
                { title = block.title |> Maybe.withDefault (ScheduleCopy.statusName (Context.locale ctx) block.kind)
                , when =
                    if block.allDay then
                        TimeGrid.AllDay { from = dateAt (block.startMs + half), to = dateAt (block.endMs - half) }

                    else
                        TimeGrid.Timed { start = Time.millisToPosix block.startMs, end = Time.millisToPosix block.endMs }
                }
                (if block.kind == Schedule.Tentative then
                    [ TimeGrid.tone Theme.Neutral, TimeGrid.tentative ]

                 else
                    [ TimeGrid.tone Theme.Neutral ]
                )
    in
    List.indexedMap taken answer.busy


weekdayOf : Date -> Time.Weekday
weekdayOf day =
    Time.toWeekday Time.utc (Time.millisToPosix (Date.toEpochDay day * 86400000))


hoursCard : Context -> Detail -> Hours.Model -> Html Msg
hoursCard ctx detail hours =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.hours l) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ if detail.hoursSet then
                Html.text ""

              else
                Text.muted (Copy.hoursDefault l)
            , if detail.me then
                Hours.view ctx hours |> Html.map HoursMsg

              else if List.isEmpty detail.hours then
                Text.muted (Copy.hoursNone l)

              else
                DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ] (List.filterMap (dayHours l detail.hours) (List.range 1 7))
            ]
        ]


dayHours : Locale -> List Hour -> Int -> Maybe (DescriptionList.Item msg)
dayHours l all day =
    case List.filter (\h -> h.weekday == day) all of
        [] ->
            Nothing

        some ->
            Just (DescriptionList.text (Locale.weekdayLong l day) (String.join ", " (List.map (\h -> h.from ++ " – " ++ h.to) some)))
