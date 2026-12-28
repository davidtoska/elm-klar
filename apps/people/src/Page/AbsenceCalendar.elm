module Page.AbsenceCalendar exposing (Model, Msg, init, overlays, update, view)

{-| The absence calendar (screen 15): who is away in a month, for my team, my department
or (with `leave.viewAll`) one department. "Matrix" is a client-mode `Table` with one row
per person and one narrow column per day; "Month" (my team only) is a read-only
`TimeGrid` with one all-day event per request. A row, or an event, opens a `Drawer` with
the request, or only the name and the dates where the type or the request is not the
viewer's to see.
-}

import Api
import Api.Calendar as Calendar exposing (Absence, Calendar, Person)
import Context exposing (Context)
import Copy.Leave as C
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Date as Date
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Menu as Menu
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Route
import Set exposing (Set)
import Time
import Ui


type View
    = Matrix
    | MonthView


type alias Model =
    { scope : Select.State String
    , departments : Remote (List Api.Department)
    , data : Remote Calendar
    , shown : Maybe ( String, String )
    , view : View
    , table : Table.State Int
    , grid : TimeGrid.State
    , gridData : Remote Calendar
    , drawer : Drawer.State
    , subject : Maybe ( Person, List Absence )
    }


type Msg
    = GotCalendar String (Result Remote.Problem Calendar)
    | GotDepartments (Result Remote.Problem (List Api.Department))
    | ScopeMsg (Select.Msg String)
    | Previous
    | Next
    | SetView View
    | TableMsg Table.Msg
    | GridMsg TimeGrid.Msg
    | GotGrid ( String, String ) (Result Remote.Problem Calendar)
    | OpenPerson Row
    | OpenAbsence Int
    | DrawerMsg Drawer.Msg
    | Reload


type alias Cell =
    { label : String, tone : Theme.Tone, pending : Bool }


type alias Row =
    { id : Int, person : Person, cells : Dict String Cell, absences : List Absence }


{-| The address may name a month: `?month=2027-02`.
-}
init : Context -> String -> ( Model, Cmd Msg )
init ctx query =
    let
        month =
            String.split "&" query
                |> List.filterMap
                    (\pair ->
                        String.split "=" pair
                            |> (\parts ->
                                    case parts of
                                        [ "month", value ] ->
                                            Date.fromIso (value ++ "-01")

                                        _ ->
                                            Nothing
                               )
                    )
                |> List.head
                |> Maybe.map monthOf

        model =
            { scope = Select.init "calendar-scope" |> Select.setValue (Just "team")
            , departments = Remote.NotAsked
            , data = Remote.Loading
            , shown = month
            , view = Matrix
            , table = Table.init "absence-matrix" |> Table.setPageSize 100
            , grid = TimeGrid.init "absence-month" |> TimeGrid.setSpan (TimeGrid.month Time.Mon)
            , gridData = Remote.NotAsked
            , drawer = Drawer.init "absence-drawer"
            , subject = Nothing
            }
    in
    ( if Ui.can ctx "leave.viewAll" then
        { model | departments = Remote.Loading }

      else
        model
    , Cmd.batch
        [ fetch ctx model month
        , if Ui.can ctx "leave.viewAll" then
            Api.get (Ui.lang ctx) "/api/departments" Api.departmentsDecoder GotDepartments

          else
            Cmd.none
        ]
    )


{-| The scope as the server asks for it: "team", "dept" (my own department) or "d12".
-}
fetch : Context -> Model -> Maybe ( String, String ) -> Cmd Msg
fetch ctx model month =
    Api.get (Ui.lang ctx) (address model month) Calendar.calendarDecoder (GotCalendar (address model month))


address : Model -> Maybe ( String, String ) -> String
address model month =
    Calendar.calendarPath (scopeQuery model month)


scopeQuery : Model -> Maybe ( String, String ) -> { scope : String, department : Maybe Int, month : Maybe ( String, String ) }
scopeQuery model month =
    case Select.value model.scope |> Maybe.withDefault "team" of
        "team" ->
            { scope = "team", department = Nothing, month = month }

        "dept" ->
            { scope = "department", department = Nothing, month = month }

        other ->
            { scope = "department", department = String.dropLeft 1 other |> String.toInt, month = month }


{-| A month around a date, as the first and last day.
-}
monthOf : Date.Date -> ( String, String )
monthOf date =
    ( Date.toIso (Date.startOfMonth date), Date.toIso (Date.endOfMonth date) )


stepMonth : Int -> Maybe ( String, String ) -> Maybe ( String, String )
stepMonth by shown =
    shown
        |> Maybe.andThen (\( from, _ ) -> Date.fromIso from)
        |> Maybe.map (Date.addMonths by >> monthOf)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        GotCalendar asked result ->
            if asked /= address model model.shown then
                -- the answer of a group or a month that is no longer the chosen one
                ( model, Cmd.none, False )

            else
                let
                    shown =
                        case result of
                            Ok cal ->
                                Just ( cal.from, cal.to )

                            Err _ ->
                                model.shown
                in
                ( { model | data = Remote.settle model.data result, shown = shown }, Cmd.none, Ui.expired result )

        GotDepartments result ->
            ( { model | departments = Remote.settle model.departments result }, Cmd.none, Ui.expired result )

        ScopeMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.scope

                next =
                    { model | scope = select }

                changed =
                    Select.value select /= Select.value model.scope

                -- the Month view is for my team only
                back =
                    if changed && Select.value select /= Just "team" then
                        { next | view = Matrix }

                    else
                        next
            in
            if changed then
                -- another group: the rows of the last one would stand under the wrong name
                ( { back | data = Remote.Loading }, Cmd.batch [ Cmd.map ScopeMsg cmd, fetch ctx back back.shown ], False )

            else
                ( next, Cmd.map ScopeMsg cmd, False )

        Previous ->
            step ctx -1 model

        Next ->
            step ctx 1 model

        SetView chosen ->
            if chosen == MonthView && model.view /= MonthView then
                let
                    grid =
                        model.shown
                            |> Maybe.andThen (\( from, _ ) -> Date.fromIso from)
                            |> Maybe.map (\date -> TimeGrid.showDate date model.grid)
                            |> Maybe.withDefault model.grid
                in
                ( { model | view = chosen, grid = grid, gridData = Remote.Loading }, fetchGrid ctx grid, False )

            else if chosen == Matrix && Maybe.map (\cal -> ( cal.from, cal.to )) (Remote.toMaybe model.data) /= model.shown then
                -- the month was changed in the Month view, which fetches for the grid only
                ( { model | view = chosen, data = Remote.Loading }, fetch ctx model model.shown, False )

            else
                ( { model | view = chosen }, Cmd.none, False )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, False )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid
            in
            if TimeGrid.visibleRange grid /= TimeGrid.visibleRange model.grid then
                ( { model | grid = grid, gridData = Remote.refresh model.gridData }, Cmd.batch [ Cmd.map GridMsg cmd, fetchGrid ctx grid ], False )

            else
                ( { model | grid = grid }, Cmd.map GridMsg cmd, False )

        GotGrid range result ->
            if range == rangeOf model.grid then
                ( { model | gridData = Remote.settle model.gridData result }, Cmd.none, Ui.expired result )

            else
                ( model, Cmd.none, False )

        OpenPerson row ->
            openSubject (Table.rowActionsId Ids.int row.id model.table) row.person row.absences model

        OpenAbsence index ->
            case Remote.toMaybe model.gridData of
                Just cal ->
                    case List.drop index cal.absences |> List.head of
                        Just absence ->
                            case List.filter (\p -> p.id == absence.employeeId) cal.people |> List.head of
                                Just person ->
                                    openSubject "" person [ absence ] model

                                Nothing ->
                                    ( model, Cmd.none, False )

                        Nothing ->
                            ( model, Cmd.none, False )

                Nothing ->
                    ( model, Cmd.none, False )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, False )

        Reload ->
            ( { model | data = Remote.Loading }, fetch ctx model model.shown, False )


{-| Another month, with the scope kept.
-}
step : Context -> Int -> Model -> ( Model, Cmd Msg, Bool )
step ctx by model =
    case stepMonth by model.shown of
        Just month ->
            if model.view == MonthView then
                let
                    grid =
                        (if by > 0 then
                            TimeGrid.showNext

                         else
                            TimeGrid.showPrevious
                        )
                            model.grid
                in
                ( { model | grid = grid, shown = Just month, gridData = Remote.refresh model.gridData }, fetchGrid ctx grid, False )

            else
                ( { model | shown = Just month, data = Remote.refresh model.data }, fetch ctx model (Just month), False )

        Nothing ->
            ( model, Cmd.none, False )


openSubject : String -> Person -> List Absence -> Model -> ( Model, Cmd Msg, Bool )
openSubject opener person absences model =
    let
        ( drawer, cmd ) =
            Drawer.open opener model.drawer
    in
    ( { model | drawer = drawer, subject = Just ( person, absences ) }, Cmd.map DrawerMsg cmd, False )


rangeOf : TimeGrid.State -> ( String, String )
rangeOf grid =
    let
        r =
            TimeGrid.visibleRange grid
    in
    ( Date.toIso r.from, Date.toIso r.to )


fetchGrid : Context -> TimeGrid.State -> Cmd Msg
fetchGrid ctx grid =
    let
        range =
            rangeOf grid
    in
    Api.get (Ui.lang ctx) (Calendar.calendarPath { scope = "team", department = Nothing, month = Just range }) Calendar.calendarDecoder (GotGrid range)



-- Cells


kindTone : String -> Theme.Tone
kindTone kind =
    case kind of
        "vacation" ->
            Theme.Info

        "sick" ->
            Theme.Warning

        "parental" ->
            Theme.Success

        "care" ->
            Theme.Primary

        _ ->
            Theme.Neutral


{-| What the viewer may read of an absence: its type, or "Away" where the type is private.
-}
absenceName : Context -> Absence -> String
absenceName ctx absence =
    if absence.kind == "" then
        Ui.pick ctx "Borte" "Away"

    else
        C.kindName (Ui.lang ctx) absence.kind


cellOf : Context -> Absence -> Cell
cellOf ctx absence =
    { label =
        absenceName ctx absence
            ++ (if absence.status == "pending" then
                    Ui.pick ctx " (venter)" " (pending)"

                else if absence.open then
                    Ui.pick ctx " (ingen siste dag ennå)" " (no last day yet)"

                else
                    ""
               )
    , tone =
        if absence.kind == "" then
            Theme.Neutral

        else
            kindTone absence.kind
    , pending = absence.status == "pending"
    }


daysOf : Calendar -> List Date.Date
daysOf cal =
    case ( Date.fromIso cal.from, Date.fromIso cal.to ) of
        ( Just from, Just to ) ->
            List.range 0 (Date.diffDays from to) |> List.map (\i -> Date.addDays i from)

        _ ->
            []


isWeekend : Date.Date -> Bool
isWeekend date =
    Date.weekday date >= 6


holidaySet : Calendar -> Set String
holidaySet cal =
    cal.holidays |> List.map (\h -> h.country ++ "/" ++ h.day) |> Set.fromList


rowsOf : Context -> Calendar -> List Row
rowsOf ctx cal =
    let
        days =
            daysOf cal

        holidays =
            holidaySet cal

        working person day =
            not (isWeekend day) && not (Set.member (person.country ++ "/" ++ Date.toIso day) holidays)

        rowOf person =
            let
                mine =
                    List.filter (\a -> a.employeeId == person.id) cal.absences

                cells =
                    List.concatMap
                        (\a ->
                            days
                                |> List.filter (\d -> Date.toIso d >= a.startDate && (a.open || Date.toIso d <= a.endDate) && working person d)
                                |> List.map (\d -> ( Date.toIso d, cellOf ctx a ))
                        )
                        mine
            in
            { id = person.id, person = person, cells = Dict.fromList cells, absences = mine }
    in
    List.map rowOf cal.people



-- View


view : Context -> Model -> Html Msg
view ctx model =
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Ui.pick ctx "Fraværskalender" "Absence calendar")
            , PageHeader.subtitle (Ui.pick ctx "Hvem er borte, og når" "Who is away, and when")
            ]
        , controls ctx model
        , case model.view of
            Matrix ->
                matrix ctx model

            MonthView ->
                monthView ctx model
        ]


monthNames : { nb : List String, en : List String }
monthNames =
    { nb = [ "januar", "februar", "mars", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "desember" ]
    , en = [ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" ]
    }


monthLabel : Context -> Maybe ( String, String ) -> String
monthLabel ctx shown =
    case shown |> Maybe.andThen (\( from, _ ) -> Date.fromIso from) of
        Just date ->
            let
                names =
                    if Ui.pick ctx "nb" "en" == "nb" then
                        monthNames.nb

                    else
                        monthNames.en
            in
            (List.drop (Date.month date - 1) names |> List.head |> Maybe.withDefault "") ++ " " ++ String.fromInt (Date.year date)

        Nothing ->
            ""


scopeOptions : Context -> Model -> List (Select.Option String)
scopeOptions ctx model =
    [ Select.option "team" (Ui.pick ctx "Mitt team" "My team")
    , Select.option "dept" (Ui.pick ctx "Min avdeling" "My department")
    ]
        ++ (Remote.toMaybe model.departments
                |> Maybe.withDefault []
                |> List.map (\d -> Select.option ("d" ++ String.fromInt d.id) d.name)
           )


controls : Context -> Model -> Html Msg
controls ctx model =
    Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
        [ Select.view ScopeMsg
            [ Select.label (Ui.pick ctx "Gruppe" "Group")
            , Select.options (scopeOptions ctx model)
            , Select.settings ctx.settings
            ]
            model.scope
        , Button.view [ Button.secondary, Button.small, Button.id "calendar-previous", Button.icon Icon.chevronLeft, Button.onClick Previous, Button.settings ctx.settings ] (Ui.pick ctx "Forrige" "Previous")
        , Text.strong (monthLabel ctx model.shown)
        , Button.view [ Button.secondary, Button.small, Button.id "calendar-next", Button.icon Icon.chevronRight, Button.onClick Next, Button.settings ctx.settings ] (Ui.pick ctx "Neste" "Next")
        , Layout.spacer
        , if Select.value model.scope == Just "team" then
            SegmentedControl.view
                [ SegmentedControl.options [ SegmentedControl.option Matrix (Ui.pick ctx "Matrise" "Matrix"), SegmentedControl.option MonthView (Ui.pick ctx "Måned" "Month") ]
                , SegmentedControl.selected model.view
                , SegmentedControl.onChange SetView
                , SegmentedControl.label (Ui.pick ctx "Visning" "View")
                , SegmentedControl.labelHidden
                , SegmentedControl.id "calendar-view"
                , SegmentedControl.settings ctx.settings
                ]

          else
            Html.text ""
        ]


matrix : Context -> Model -> Html Msg
matrix ctx model =
    Layout.stack [ Layout.gap 3 ]
        (RemoteView.view [ RemoteView.id "absence-calendar-data", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
            model.data
            (\cal ->
                [ coverageAlert ctx cal
                , Table.view TableMsg
                    [ Table.rowId Ids.int .id
                    , Table.rowLabel (\r -> r.person.name)
                    , Table.remote (Remote.Loaded (rowsOf ctx cal))
                    , Table.columns (nameColumn ctx :: List.map (dayColumn ctx cal) (daysOf cal))
                    , Table.onRowClick OpenPerson
                    , Table.rowActions (\row -> [ Menu.item (Ui.pick ctx "Vis fravær" "Show absence") (OpenPerson row) ])
                    , Table.pageSizes [ 100 ]
                    , Table.maxHeight 560
                    , Table.settings ctx.settings
                    , Table.ariaLabel (Ui.pick ctx "Fraværsmatrise: personer og dager" "Absence matrix: people and days")
                    , Table.emptyState [ EmptyState.title (Ui.pick ctx "Ingen personer i denne gruppen" "Nobody in this group") ]
                    ]
                    model.table
                , if cal.total >= 60 then
                    Text.muted (Ui.pick ctx "Viser høyst 60 personer. Velg en mindre gruppe for å se flere." "Shows at most 60 people. Choose a smaller group to see more.")

                  else
                    Html.text ""
                ]
            )
        )


nameColumn : Context -> Table.Column Row Msg
nameColumn ctx =
    Table.text (Table.columnId "person") (Ui.pick ctx "Person" "Person") (\r -> r.person.name) [ Table.pinned, Table.width 180 ]


dayColumn : Context -> Calendar -> Date.Date -> Table.Column Row Msg
dayColumn ctx cal date =
    let
        iso =
            Date.toIso date

        holidays =
            holidaySet cal

        quiet row =
            isWeekend date || Set.member (row.person.country ++ "/" ++ iso) holidays
    in
    Table.custom (Table.columnId ("day-" ++ iso))
        (String.fromInt (Date.day date))
        (\row ->
            case Dict.get iso row.cells of
                Just cell ->
                    Html.span
                        [ Attr.title cell.label
                        , Attr.attribute "aria-label" cell.label
                        , Attr.attribute "role" "img"
                        , Attr.attribute "data-absence" iso
                        ]
                        [ Badge.view
                            ([ Badge.tone cell.tone, Badge.size Theme.Small, Badge.settings ctx.settings ]
                                ++ (if cell.pending then
                                        [ Badge.outline ]

                                    else
                                        []
                                   )
                            )
                            (String.left 1 cell.label)
                        ]

                Nothing ->
                    if quiet row then
                        Text.muted "-"

                    else
                        Html.text ""
        )
        [ Table.width 44, Table.alignCenter, Table.unsortable, Table.footer (\rows -> String.fromInt (List.length (List.filter (\r -> Dict.member iso r.cells) rows))) ]


coverageAlert : Context -> Calendar -> Html Msg
coverageAlert ctx cal =
    case cal.coverage of
        [] ->
            Html.text ""

        departments ->
            Alert.viewWith [ Alert.tone Theme.Warning, Alert.id "coverage-alert", Alert.title (Ui.pick ctx "Dekningen er under minimum" "Coverage is below the minimum") ]
                [ Layout.stack [ Layout.gap 1 ]
                    (List.map
                        (\c ->
                            Text.text
                                (c.name
                                    ++ ": "
                                    ++ String.join ", " (List.filterMap (\d -> Date.fromIso d |> Maybe.map (Date.day >> String.fromInt)) c.days)
                                )
                        )
                        departments
                    )
                ]


{-| The last day to draw: an absence without one runs through the days that are shown.
-}
lastDayIn : Calendar -> Absence -> String
lastDayIn cal a =
    if a.open then
        max a.endDate cal.to

    else
        a.endDate


monthView : Context -> Model -> Html Msg
monthView ctx model =
    let
        events cal =
            cal.absences
                |> List.indexedMap
                    (\i a ->
                        case ( Date.fromIso a.startDate, Date.fromIso (lastDayIn cal a) ) of
                            ( Just from, Just to ) ->
                                let
                                    name =
                                        List.filter (\p -> p.id == a.employeeId) cal.people |> List.head |> Maybe.map .name |> Maybe.withDefault ""
                                in
                                [ TimeGrid.event i
                                    { title = name ++ ": " ++ absenceName ctx a, when = TimeGrid.AllDay { from = from, to = to } }
                                    ([ TimeGrid.tone (kindTone a.kind) ]
                                        ++ (if a.status == "pending" then
                                                [ TimeGrid.tentative ]

                                            else
                                                []
                                           )
                                    )
                                ]

                            _ ->
                                []
                    )
                |> List.concat

        holidayEvents cal =
            -- one event a day: the same holiday of several countries is one
            cal.holidays
                |> List.filterMap (\h -> Date.fromIso h.day |> Maybe.map (\d -> ( Date.toEpochDay d, ( d, h.name ) )))
                |> Dict.fromList
                |> Dict.toList
                |> List.map (\( key, ( d, name ) ) -> TimeGrid.event (-1 - key) { title = name, when = TimeGrid.AllDay { from = d, to = d } } [ TimeGrid.background ])
    in
    TimeGrid.view GridMsg
        [ TimeGrid.ariaLabel (Ui.pick ctx "Fravær i måneden" "Absence in the month")
        , TimeGrid.settings ctx.settings
        , TimeGrid.remote Ids.int
            (TimeGrid.visibleRange model.grid)
            (Remote.map (\cal -> events cal ++ holidayEvents cal) model.gridData)
        , TimeGrid.readOnly True
        , TimeGrid.onOpen OpenAbsence
        , TimeGrid.onRetry Reload
        ]
        model.grid


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Drawer.view DrawerMsg
        [ Drawer.medium, Drawer.settings ctx.settings ]
        model.drawer
        (model.subject |> Maybe.map (\( person, _ ) -> person.name) |> Maybe.withDefault "")
        (case model.subject of
            Just ( person, absences ) ->
                [ Layout.stack [ Layout.gap 3 ]
                    (Text.muted person.departmentName
                        :: (if List.isEmpty absences then
                                [ Text.text (Ui.pick ctx "Ingen fravær i denne måneden." "No absence in this month.") ]

                            else
                                List.map (absenceItem ctx) absences
                           )
                    )
                ]

            Nothing ->
                []
        )
    ]


absenceItem : Context -> Absence -> Html Msg
absenceItem ctx absence =
    Layout.stack [ Layout.gap 1 ]
        [ Text.strong (absenceName ctx absence)
        , Text.text (C.period (Ui.lang ctx) absence)
        , Badge.view [ Badge.tone (Ui.statusTone absence.status), Badge.settings ctx.settings ] (C.statusLabel (Ui.lang ctx) absence.status)
        , if absence.requestId /= 0 then
            Link.view [ Link.id ("absence-request-" ++ String.fromInt absence.requestId), Link.settings ctx.settings ] (Link.internal (Route.href (Route.LeaveRequest absence.requestId))) (Ui.pick ctx "Åpne søknaden" "Open the request")

          else
            Text.muted (Ui.pick ctx "Detaljene er ikke åpne for deg." "The details are not open to you.")
        ]
