module Page.Team exposing (Model, Msg, enter, init, overlays, quietly, update, view)

{-| Team day (X7, E4): one day with a column for each person of the reader's team, or of the people
they chose, eight at a time. Everything that says what is shown is in the address, so a day can be
sent to a colleague. A meeting the reader may change is dragged to another time through the same
`Move` the calendar uses; a press on a free hour opens the editor with that person invited.
-}

import Api
import Api.EventEdit as EventEdit
import Api.Occurrences as Served
import Api.Schedule exposing (Status(..))
import Api.Team as Team exposing (Block, Day, Person)
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy.Calendar
import Copy.Rooms as RoomCopy
import Copy.Schedule as ScheduleCopy
import Copy.Team as Copy
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Pagination as Pagination
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Select as Select
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Links
import Page.Calendar.Move as Move
import Page.EventEdit.Wall exposing (queryPairs)
import Page.Rooms.Booking exposing (wall)
import Route
import Time
import Url
import Zone


type alias Model =
    { date : Date
    , people : List String
    , page : Int
    , day : Remote Day
    , ticket : Int
    , grid : TimeGrid.State
    , picker : DatePicker.State
    , select : MultiSelect.State String
    , found : Remote (List (Select.Option String))
    , names : List ( String, String )
    , draft : Maybe Draft
    , move : Move.Model
    }


{-| A meeting on its way to another time: the event of the grid that was dragged.
-}
type alias Draft =
    { key : String, start : Time.Posix, end : Time.Posix }


type Msg
    = Got Int (Result Problem Day)
    | Retry
    | GridMsg TimeGrid.Msg
    | DateMsg DatePicker.Msg
    | PeopleMsg (MultiSelect.Msg String)
    | GotFound String (Result Problem (List (Select.Option String)))
    | RetryFound
    | GoTo Date
    | SetPage Int
    | Open String
    | MoveMsg Move.Msg


init : String -> Model
init seed =
    { date = Date.fromEpochDay 0
    , people = []
    , page = 1
    , day = Remote.NotAsked
    , ticket = 0
    , grid = TimeGrid.init "team-grid" |> TimeGrid.setSpan TimeGrid.day
    , picker = DatePicker.init "team-date"
    , select = MultiSelect.init "team-people"
    , found = Remote.NotAsked
    , names = []
    , draft = Nothing
    , move = Move.init (seed ++ "-team")
    }


{-| The page was opened on an address: the day in it (else today), and its query.
-}
enter : Context -> Maybe Date -> String -> Model -> ( Model, Cmd Msg )
enter ctx target query model =
    let
        date =
            Maybe.withDefault ctx.today target

        pairs =
            queryPairs query

        named key =
            List.filter (\( k, _ ) -> k == key) pairs |> List.head |> Maybe.map Tuple.second

        people =
            named "people" |> Maybe.map (String.split "," >> List.filter ((/=) "")) |> Maybe.withDefault []

        page =
            named "page" |> Maybe.andThen String.toInt |> Maybe.withDefault 1 |> max 1

        same =
            date == model.date && people == model.people && page == model.page
    in
    quietly ctx
        { model
            | date = date
            , people = people
            , page = page
            , picker = DatePicker.setValue (Just date) model.picker
            , select = model.select |> MultiSelect.setOptions (options model.names people) |> MultiSelect.setValues people
            , grid = TimeGrid.showDate date model.grid
            , draft = Nothing
            , day =
                if same then
                    model.day

                else if date == model.date then
                    Remote.refresh model.day

                else
                    -- The meetings of another day would be drawn on the wrong one.
                    Remote.NotAsked
        }
        |> (\( next, cmd ) ->
                -- A day that was read before is drawn at once, in a new grid that starts at midnight.
                if Remote.toMaybe next.day == Nothing then
                    ( next, cmd )

                else
                    ( next, Cmd.batch [ cmd, toWorkingHours next ] )
           )


{-| Scrolls the hours to the morning.
-}
toWorkingHours : Model -> Cmd Msg
toWorkingHours model =
    Cmd.map GridMsg (TimeGrid.reveal (7 * 60) model.grid)


options : List ( String, String ) -> List String -> List (Select.Option String)
options names people =
    List.map (\id -> Select.option id (nameOf names id)) people


{-| The name of a chosen person or team, once it is known; an address opened from a link knows
only the addresses until the day has come.
-}
nameOf : List ( String, String ) -> String -> String
nameOf names id =
    case List.filter (\( known, _ ) -> known == id) names of
        ( _, name ) :: _ ->
            name

        [] ->
            String.split ":" id |> List.reverse |> List.head |> Maybe.withDefault id


{-| Reads the day again without dimming it: others changed something.
-}
quietly : Context -> Model -> ( Model, Cmd Msg )
quietly ctx model =
    ( { model | ticket = model.ticket + 1, day = asked model.day }
    , Team.day { date = model.date, zone = ctx.zoneName, people = model.people, page = model.page } (Got (model.ticket + 1))
    )


asked : Remote a -> Remote a
asked remote =
    if Remote.toMaybe remote == Nothing then
        Remote.refresh remote

    else
        remote


{-| A refusal of an address in the query names the field; its text is shown as the text of the whole page.
-}
plainly : Problem -> Problem
plainly problem =
    case Dict.values (KlarApi.fields problem) of
        first :: _ ->
            Remote.withDetail first problem

        [] ->
            problem


addressOf : Date -> List String -> Int -> String
addressOf date people page =
    let
        query =
            (if List.isEmpty people then
                []

             else
                [ "people=" ++ Url.percentEncode (String.join "," people) ]
            )
                ++ (if page > 1 then
                        [ "page=" ++ String.fromInt page ]

                    else
                        []
                   )
    in
    Route.href (Route.TeamDay (Just date))
        ++ (if List.isEmpty query then
                ""

            else
                "?" ++ String.join "&" query
           )


update : Context -> Nav.Key -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx key msg model =
    let
        l =
            Context.locale ctx

        go date people page =
            Go (addressOf date people page)
    in
    case msg of
        Got ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none, [] )

            else
                let
                    known =
                        Result.map (.people >> List.map (\p -> ( p.id, p.name ))) result |> Result.withDefault []

                    names =
                        known ++ List.filter (\( id, _ ) -> not (List.any (\( k, _ ) -> k == id) known)) model.names
                in
                ( { model
                    | day = Remote.settle model.day (Result.mapError plainly result)
                    , names = names
                    , select =
                        if MultiSelect.isOpen model.select then
                            model.select

                        else
                            MultiSelect.setOptions (options names model.people) model.select
                  }
                , if Remote.toMaybe model.day == Nothing then
                    toWorkingHours model

                  else
                    Cmd.none
                , []
                )

        Retry ->
            quietly ctx { model | day = Remote.refresh model.day } |> plain

        GoTo date ->
            ( model, Cmd.none, [ go date model.people model.page ] )

        SetPage page ->
            ( model, Cmd.none, [ go model.date model.people page ] )

        DateMsg inner ->
            let
                ( picker, cmd ) =
                    DatePicker.update inner model.picker
            in
            ( { model | picker = picker }
            , Cmd.map DateMsg cmd
            , case DatePicker.value picker of
                Just date ->
                    if date == model.date then
                        []

                    else
                        [ go date model.people model.page ]

                Nothing ->
                    []
            )

        PeopleMsg inner ->
            let
                ( select, cmd ) =
                    MultiSelect.update inner model.select

                query =
                    MultiSelect.query select

                chosen =
                    MultiSelect.values select

                ( next, search ) =
                    if query == MultiSelect.query model.select then
                        ( { model | select = select }, Cmd.none )

                    else
                        find query { model | select = select }
            in
            ( { next | names = remembered chosen next }
            , Cmd.batch
                [ Cmd.map PeopleMsg cmd
                , search
                , -- Once, when the list closes: every tick of a checkbox would be a page of its own.
                  if MultiSelect.isOpen select || chosen == model.people then
                    Cmd.none

                  else
                    Nav.pushUrl key (addressOf model.date chosen 1)
                ]
            , []
            )

        RetryFound ->
            find (MultiSelect.query model.select) model |> plain

        GotFound text result ->
            if text /= MultiSelect.query model.select then
                ( model, Cmd.none, [] )

            else
                ( { model | found = Remote.settle model.found result }, Cmd.none, [] )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                after =
                    { model | grid = grid }

                shown =
                    (TimeGrid.visibleRange grid).from
            in
            (case TimeGrid.change Ids.string model.grid grid of
                Just change ->
                    applyChange ctx change after

                Nothing ->
                    ( after
                    , Cmd.none
                    , if shown == (TimeGrid.visibleRange model.grid).from then
                        -- Not compared with the day of the page; see Page.Rooms.Board.
                        []

                      else
                        [ go shown model.people model.page ]
                    )
            )
                |> (\( next, more, outs ) -> ( next, Cmd.batch [ Cmd.map GridMsg cmd, more ], outs ))

        Open id ->
            ( model
            , Cmd.none
            , find_ id model |> Maybe.map (\( _, o ) -> [ Go (Links.event o) ]) |> Maybe.withDefault []
            )

        MoveMsg inner ->
            case Move.update l inner model.move of
                ( move, cmd, Move.Working ) ->
                    ( { model | move = move }, Cmd.map MoveMsg cmd, [] )

                ( move, cmd, Move.Finished saved outs ) ->
                    -- Saved: the meeting stays where it was put until the day has been read again, for
                    -- everybody who is in it. Refused: it springs back.
                    let
                        ( next, askCmd ) =
                            quietly ctx
                                { model
                                    | move = move
                                    , draft = Nothing
                                    , day =
                                        case ( saved, model.draft ) of
                                            ( Just _, Just draft ) ->
                                                Remote.map (settled draft (find_ draft.key model |> Maybe.map Tuple.second)) model.day

                                            _ ->
                                                model.day
                                }
                    in
                    ( next, Cmd.batch [ Cmd.map MoveMsg cmd, askCmd ], outs )


plain : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
plain ( model, cmd ) =
    ( model, cmd, [] )


find : String -> Model -> ( Model, Cmd Msg )
find text model =
    if String.length text < 2 then
        ( { model | found = Remote.NotAsked }, Cmd.none )

    else
        ( { model | found = Remote.refresh model.found }, EventEdit.people text (GotFound text) )


{-| The names of what was chosen in the open list, for the chips when the search is another one.
-}
remembered : List String -> Model -> List ( String, String )
remembered chosen model =
    let
        hits =
            Remote.toMaybe model.found |> Maybe.withDefault []

        labelOf id =
            List.filter (\o -> Select.optionValue o == id) hits |> List.head |> Maybe.map (\o -> ( id, Select.optionLabel o ))
    in
    model.names ++ List.filterMap labelOf (List.filter (\id -> not (List.any (\( k, _ ) -> k == id) model.names)) chosen)


keyOf : Person -> Int -> Block -> String
keyOf person index block =
    case block.occurrence of
        Just o ->
            Served.keyInRoom person.id o

        Nothing ->
            "busy-" ++ person.id ++ "-" ++ String.fromInt index


find_ : String -> Model -> Maybe ( Person, Served.Occurrence )
find_ key model =
    Remote.toMaybe model.day
        |> Maybe.map .people
        |> Maybe.withDefault []
        |> List.concatMap (\p -> List.filterMap (.occurrence >> Maybe.map (Tuple.pair p)) p.blocks)
        |> List.filter (\( p, o ) -> Served.keyInRoom p.id o == key)
        |> List.head


mayWrite : Context -> Bool
mayWrite ctx =
    List.member "calendar.write" ctx.permissions


movable : Context -> Block -> Bool
movable ctx block =
    case block.occurrence of
        Just o ->
            mayWrite ctx && not block.allDay && List.member o.role [ "owner", "writer" ]

        Nothing ->
            False


{-| The meeting at its new time, in the column of everybody who has it.
-}
settled : Draft -> Maybe Served.Occurrence -> Day -> Day
settled draft moved day =
    let
        shift block =
            case ( block.occurrence, moved ) of
                ( Just o, Just m ) ->
                    if Served.key o == Served.key m then
                        { block | startMs = Time.posixToMillis draft.start, endMs = Time.posixToMillis draft.end }

                    else
                        block

                _ ->
                    block
    in
    { day | people = List.map (\p -> { p | blocks = List.map shift p.blocks }) day.people }


{-| A finished gesture: a meeting to another time in its own column, or a free hour of a person.
-}
applyChange : Context -> TimeGrid.Change String -> Model -> ( Model, Cmd Msg, List Out )
applyChange ctx change model =
    let
        l =
            Context.locale ctx

        meeting =
            TimeGrid.changeEvent change |> Maybe.andThen (\key -> find_ key model |> Maybe.map (Tuple.pair key))
    in
    case ( TimeGrid.changeWhen change, TimeGrid.changeResource Ids.string change ) of
        ( TimeGrid.Timed time, Just column ) ->
            case ( meeting, model.draft ) of
                ( Just ( key, ( person, o ) ), Nothing ) ->
                    if column /= person.id then
                        ( model, Cmd.none, [ Notify Theme.Info (Copy.keepColumn l) ] )

                    else
                        Move.start (askOf ctx o time) model.move
                            |> (\( move, cmd ) -> ( { model | move = move, draft = Just { key = key, start = time.start, end = time.end } }, Cmd.map MoveMsg cmd, [] ))

                ( Nothing, _ ) ->
                    if TimeGrid.changeEvent change == Nothing && mayWrite ctx then
                        ( model, Cmd.none, [ Go (invite ctx column time) ] )

                    else
                        ( model, Cmd.none, [] )

                _ ->
                    ( model, Cmd.none, [] )

        _ ->
            ( model, Cmd.none, [ Notify Theme.Info (RoomCopy.timedOnly l) ] )


askOf : Context -> Served.Occurrence -> { start : Time.Posix, end : Time.Posix } -> Move.Ask
askOf ctx o time =
    { calendarId = o.calendarId
    , eventId = o.eventId
    , title = o.title
    , allDay = False
    , start = wall ctx time.start
    , end = wall ctx time.end
    , zone = ctx.zoneName
    , originalStartMs = o.startMs
    , guests = max 0 (o.attendeeCount - 1)
    , recurring = o.recurring
    , swap = Nothing
    }


invite : Context -> String -> { start : Time.Posix, end : Time.Posix } -> String
invite ctx person time =
    Links.newEventAt ctx (Time.posixToMillis time.start) (Time.posixToMillis time.end)
        ++ (if person == ctx.user.email then
                ""

            else
                "&guest=" ++ Url.percentEncode person
           )



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx

        day =
            Remote.toMaybe model.day

        without =
            Maybe.map (.people >> List.filter (not << .hasCalendar)) day |> Maybe.withDefault []
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.team l)
            , PageHeader.subtitle (Maybe.map (\d -> Copy.subtitle l { own = d.own, team = d.team, total = d.total }) day |> Maybe.withDefault (dayText ctx model.date))
            , PageHeader.actions
                [ Button.iconOnly [ Button.id "team-previous", Button.settings ctx.settings, Button.onClick (GoTo (Date.addDays -1 model.date)) ] Icon.chevronLeft (RoomCopy.previousDay l)
                , Button.view [ Button.id "team-today", Button.settings ctx.settings, Button.onClick (GoTo ctx.today) ] (RoomCopy.today l)
                , Button.iconOnly [ Button.id "team-next", Button.settings ctx.settings, Button.onClick (GoTo (Date.addDays 1 model.date)) ] Icon.chevronRight (RoomCopy.nextDay l)
                ]
            ]
        , Layout.grid [ Layout.minColumn 220, Layout.gap 3 ]
            [ DatePicker.view DateMsg [ DatePicker.label (RoomCopy.date l), DatePicker.settings ctx.settings ] model.picker
            , MultiSelect.view PeopleMsg
                [ MultiSelect.label (Copy.people l)
                , MultiSelect.hint (Copy.peopleHelp l)
                , MultiSelect.searchPlaceholder (Copy.searchPeople l)
                , MultiSelect.serverSearch
                , MultiSelect.remote model.found
                , MultiSelect.onRetry RetryFound
                , MultiSelect.valueText (nameOf model.names)
                , MultiSelect.clearable
                , MultiSelect.settings ctx.settings
                ]
                model.select
            ]
        , case model.day of
            Remote.Failed problem ->
                -- The grid would only say that the request was rejected, not which name is unknown.
                Alert.view
                    [ Alert.settings ctx.settings
                    , Alert.tone Theme.Danger
                    , Alert.title (Copy.failed l)
                    , Alert.actions [ Button.view [ Button.id "team-retry", Button.settings ctx.settings, Button.small, Button.onClick Retry ] (Copy.Calendar.tryAgain l) ]
                    ]
                    (Api.message l problem)

            _ ->
                if Maybe.map (.people >> List.isEmpty) day == Just True then
                    EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.icon Icon.users, EmptyState.title (Copy.nobody l) ]

                else
                    gridView ctx model
        , Text.muted (Copy.gridHelp l (mayWrite ctx))
        , if List.isEmpty without then
            Html.text ""

          else
            Text.muted (Copy.noCalendar l (String.join ", " (List.map .name without)))
        , case day of
            Just d ->
                if d.total > d.pageSize then
                    Pagination.view [ Pagination.id "team-pages", Pagination.onPage SetPage, Pagination.settings ctx.settings ]
                        { page = d.page, pageSize = d.pageSize, total = d.total }

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        ]


dayText : Context -> Date -> String
dayText ctx date =
    Locale.weekdayLong (Context.locale ctx) (Date.weekday date) ++ " " ++ Format.dateLong (Context.locale ctx) date


gridView : Context -> Model -> Html Msg
gridView ctx model =
    let
        l =
            Context.locale ctx

        people =
            Remote.toMaybe model.day |> Maybe.map .people |> Maybe.withDefault []

        minute ms =
            clamp 0 1440 (Zone.posixToWall ctx.zone (Time.millisToPosix ms) - Date.toEpochDay model.date * 1440)

        weekday =
            Time.toWeekday Time.utc (Time.millisToPosix (Date.toEpochDay model.date * 86400000))

        working person =
            { id = person.id
            , workingHours =
                List.map (\w -> { days = [ weekday ], from = minute w.startMs, to = minute w.endMs }) person.working
                    |> List.filter (\w -> w.from < w.to)
            }
    in
    Layout.stack [ Layout.gap 3 ]
        [ Html.h2 [] [ Html.text (dayText ctx model.date) ]
        , TimeGrid.view GridMsg
            [ TimeGrid.ariaLabel (Copy.gridLabel l (dayText ctx model.date))
            , TimeGrid.settings ctx.settings
            , TimeGrid.remote Ids.string { from = model.date, to = model.date } (Remote.map (.people >> List.concatMap (eventsOf ctx model)) model.day)
            , TimeGrid.resources Ids.string
                (List.map
                    (\p ->
                        { id = p.id
                        , label =
                            if p.me then
                                ScheduleCopy.you l p.name

                            else
                                p.name
                        }
                    )
                    people
                )
            , TimeGrid.resourceWorkingHours Ids.string (List.map working people)
            , TimeGrid.slotMinutes 30
            , TimeGrid.maxHeight 640
            , TimeGrid.readOnly (not (mayWrite ctx))
            , TimeGrid.onOpen Open
            , TimeGrid.onRetry Retry
            ]
            model.grid
        ]


eventsOf : Context -> Model -> Person -> List (TimeGrid.Event String)
eventsOf ctx model person =
    List.indexedMap (toEvent ctx model person) person.blocks


toEvent : Context -> Model -> Person -> Int -> Block -> TimeGrid.Event String
toEvent ctx model person index block =
    let
        key =
            keyOf person index block

        kind =
            ScheduleCopy.statusName (Context.locale ctx) block.kind

        look =
            [ TimeGrid.resource Ids.string person.id
            , TimeGrid.tone
                (case ( block.kind, block.occurrence ) of
                    ( OutOfOffice, _ ) ->
                        Theme.Warning

                    ( _, Just _ ) ->
                        Theme.Info

                    _ ->
                        Theme.Neutral
                )
            ]
                ++ (if block.kind == Tentative then
                        [ TimeGrid.tentative ]

                    else
                        []
                   )

        dragged =
            model.draft |> Maybe.andThen (\d -> choose (d.key == key) d)

        choose is value =
            if is then
                Just value

            else
                Nothing
    in
    TimeGrid.event key
        { title = block.occurrence |> Maybe.map .title |> Maybe.withDefault kind
        , when =
            case dragged of
                Just d ->
                    TimeGrid.Timed { start = d.start, end = d.end }

                Nothing ->
                    if block.allDay then
                        TimeGrid.AllDay { from = model.date, to = model.date }

                    else
                        TimeGrid.Timed { start = Time.millisToPosix block.startMs, end = Time.millisToPosix block.endMs }
        }
        (look
            ++ (if dragged /= Nothing then
                    [ TimeGrid.pending ]

                else if movable ctx block then
                    []

                else
                    [ TimeGrid.locked ]
               )
        )


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Overlay.map MoveMsg (Move.view ctx.settings model.move) ]
