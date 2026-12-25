module Page.PortalChild exposing (Model, Msg, init, openTab, update, view)

{-| Screen 27, the child page of the guardian portal: Timetable (a read-only week), Grades
(published assessments only), Attendance and Report cards (published). A child that is not the
guardian's own is not in the list the server answers, and the page says Not found.
-}

import Api
import Api.Portal as Portal exposing (Child, Section)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Page.FeesTab as FeesTab
import Page.NotFound
import Page.StudentAttendance as Attendance
import Query
import Route
import Ui exposing (Effect(..))
import WeekPlan


type alias Model =
    { id : Int
    , children : Remote (List Child)
    , tabs : Tabs.State Tab
    , week : WeekPlan.Model
    , attendance : Attendance.Model
    , grades : Remote Portal.Grades
    , cards : Remote (List Portal.CardRow)
    , fees : FeesTab.Model
    }


type Tab
    = TimetableTab
    | GradesTab
    | AttendanceTab
    | CardsTab
    | FeesPanel


type Msg
    = GotChildren (Result Api.Failure (List Child))
    | TabsMsg (Tabs.Msg Tab)
    | WeekMsg WeekPlan.Msg
    | AttendanceMsg Attendance.Msg
    | GotGrades (Result Api.Failure Portal.Grades)
    | GotCards (Result Api.Failure (List Portal.CardRow))
    | FeesMsg FeesTab.Msg
    | Retry


base : Int -> String
base id =
    "/api/portal/children/" ++ String.fromInt id


{-| The names of the tabs in the address (`?tab=grades`).
-}
tabNames : ( Tab, List ( String, Tab ) )
tabNames =
    ( TimetableTab, [ ( "grades", GradesTab ), ( "attendance", AttendanceTab ), ( "report-cards", CardsTab ), ( "fees", FeesPanel ) ] )


{-| Put the tab of the address in front, also when the address changes while the page is open.
-}
openTab : Context -> String -> Model -> ( Model, Cmd Msg )
openTab context query model =
    let
        tabs =
            Tabs.setActive (Query.tab tabNames query) model.tabs
    in
    activate context { model | tabs = tabs }
        |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Cmd.map TabsMsg (Tabs.reveal tabs) ])


activate : Context -> Model -> ( Model, Cmd Msg )
activate context model =
    case Tabs.active model.tabs of
        AttendanceTab ->
            Attendance.activate context model.attendance |> (\( next, cmd ) -> ( { model | attendance = next }, Cmd.map AttendanceMsg cmd ))

        FeesPanel ->
            FeesTab.activate context model.fees |> (\( next, cmd ) -> ( { model | fees = next }, Cmd.map FeesMsg cmd ))

        _ ->
            ( model, Cmd.none )


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context query id =
    let
        ( week, weekCmd ) =
            WeekPlan.setToday context ("portal=" ++ String.fromInt id) (WeekPlan.init "portal-week")

        ( model, tabCmd ) =
            openTab context
                query
                { id = id
                , children = Remote.Loading
                , tabs = Tabs.init "portal-tabs" TimetableTab
                , week = week
                , attendance = Attendance.initAt context "/api/portal/children/" id
                , grades = Remote.Loading
                , cards = Remote.Loading
                , fees = FeesTab.init FeesTab.Portal (base id ++ "/invoices") "portal-fees"
                }
    in
    ( model
    , Cmd.batch
        [ tabCmd
        , Ui.get context.settings "/api/portal/children" Portal.childrenDecoder GotChildren
        , Cmd.map WeekMsg weekCmd
        , Ui.get context.settings (base id ++ "/grades") Portal.gradesDecoder GotGrades
        , Ui.get context.settings (base id ++ "/report-cards") Portal.cardsDecoder GotCards
        ]
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotChildren result ->
            Ui.settle model.children result |> (\( children, effect ) -> ( { model | children = children }, Cmd.none, effect ))

        GotGrades result ->
            Ui.settle model.grades result |> (\( grades, effect ) -> ( { model | grades = grades }, Cmd.none, effect ))

        GotCards result ->
            Ui.settle model.cards result |> (\( cards, effect ) -> ( { model | cards = cards }, Cmd.none, effect ))

        Retry ->
            ( model, Cmd.none, NoEffect )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                ( next, asked ) =
                    activate context { model | tabs = tabs }
            in
            ( next
            , Cmd.batch [ Cmd.map TabsMsg cmd, asked ]
            , if Tabs.active tabs == Tabs.active model.tabs then
                NoEffect

              else
                ReplaceUrl (Query.withTab tabNames (Tabs.active tabs) (Route.href (Route.PortalChild model.id)))
            )

        AttendanceMsg inner ->
            Attendance.update context inner model.attendance
                |> (\( attendance, cmd, effect ) -> ( { model | attendance = attendance }, Cmd.map AttendanceMsg cmd, effect ))

        FeesMsg inner ->
            FeesTab.update context inner model.fees |> (\( fees, cmd, effect ) -> ( { model | fees = fees }, Cmd.map FeesMsg cmd, effect ))

        WeekMsg inner ->
            let
                out =
                    WeekPlan.update context inner model.week
            in
            ( { model | week = out.model }, Cmd.map WeekMsg out.cmd, out.effect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        mine =
            Remote.toMaybe model.children |> Maybe.andThen (List.filter (\c -> c.id == model.id) >> List.head)
    in
    case ( model.children, mine ) of
        ( Remote.Loaded _, Nothing ) ->
            Page.NotFound.view context

        _ ->
            Layout.stack [ Layout.gap 4 ]
                [ Ui.pageHeader
                    { title = mine |> Maybe.map (\c -> c.firstName ++ " " ++ c.lastName) |> Maybe.withDefault (text locale "Barn" "Child")
                    , subtitle = mine |> Maybe.map (\c -> c.group) |> Maybe.withDefault ""
                    , back = Just ( Route.href Route.Portal, text locale "Alle barn" "All children" )
                    , actions =
                        [ Button.view [ Button.secondary, Button.id "portal-report-absence", Button.href (Link.internal (Route.href Route.PortalAbsence ++ "?child=" ++ String.fromInt model.id)), Button.settings settings ]
                            (text locale "Meld fravær" "Report absence")
                        ]
                    , badges = []
                    }
                , Tabs.view TabsMsg
                    [ Tabs.ariaLabel (text locale "Barnets sider" "Pages of the child")
                    , Tabs.settings settings
                    , Tabs.tabs
                        [ Tabs.tab TimetableTab (text locale "Timeplan" "Timetable")
                            |> Tabs.withPanel (\() -> Html.map WeekMsg (WeekPlan.view context { label = text locale "Timeplan, uke" "Timetable, week", controls = True } model.week))
                        , Tabs.tab GradesTab (text locale "Karakterer" "Grades") |> Tabs.withPanel (\() -> gradesPanel context model)
                        , Tabs.tab AttendanceTab (text locale "Fravær" "Attendance") |> Tabs.withPanel (\() -> Html.map AttendanceMsg (Attendance.view context model.attendance))
                        , Tabs.tab CardsTab (text locale "Vitnemål" "Report cards") |> Tabs.withPanel (\() -> cardsPanel context model)
                        , Tabs.tab FeesPanel (text locale "Betaling" "Fees") |> Tabs.withPanel (\() -> Html.map FeesMsg (FeesTab.view context model.fees))
                        ]
                    ]
                    model.tabs
                ]


gradesPanel : Context -> Model -> Html Msg
gradesPanel context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.id "portal-grades", RemoteView.settings settings ]
            model.grades
            (\grades ->
                if List.isEmpty grades.sections then
                    [ EmptyState.view
                        [ EmptyState.title (text locale "Ingen karakterer ennå" "No grades yet")
                        , EmptyState.description (text locale "Vurderinger vises her når lærerne har publisert dem." "Assessments appear here when the teachers publish them.")
                        , EmptyState.settings settings
                        ]
                    ]

                else
                    List.map (sectionCard settings locale grades.showsRunningAverage) grades.sections
            )
        )


sectionCard : Settings.Settings -> Locale -> Bool -> Section -> Html Msg
sectionCard settings locale running s =
    let
        dash value =
            if String.isEmpty value then
                "–"

            else
                value

        points a =
            let
                max =
                    Format.decimal locale 1 (toFloat a.maxPointsX10 / 10)
            in
            case a.pointsX10 of
                Just p ->
                    Format.decimal locale 1 (toFloat p / 10) ++ " / " ++ max

                Nothing ->
                    (if a.flag == "missing" then
                        text locale "Mangler" "Missing"

                     else if a.flag == "excused" then
                        text locale "Fritatt" "Excused"

                     else
                        "–"
                    )
                        ++ " / "
                        ++ max
    in
    Card.view [ Card.title (s.name ++ ", " ++ s.term), Card.headingLevel 3 ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings settings ]
            ((if running then
                [ DescriptionList.text (text locale "Løpende prosent" "Running percent")
                    (s.percentBp |> Maybe.map (\bp -> Format.decimal locale 1 (toFloat bp / 100) ++ " %") |> Maybe.withDefault "–")
                , DescriptionList.text (text locale "Karakter nå" "Mark now") (dash s.mark)
                ]

              else
                []
             )
                ++ [ DescriptionList.text (text locale "Standpunkt" "Final mark") (dash s.finalMark) ]
            )
        , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            (List.map (\a -> DescriptionList.text (a.title ++ " (" ++ a.category ++ ")") (points a)) s.assessments)
        ]


cardsPanel : Context -> Model -> Html Msg
cardsPanel context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 3 ]
        (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.id "portal-cards", RemoteView.settings settings ]
            model.cards
            (\cards ->
                if List.isEmpty cards then
                    [ EmptyState.view
                        [ EmptyState.title (text locale "Ingen vitnemål ennå" "No report cards yet")
                        , EmptyState.description (text locale "Vitnemål vises her når skolen publiserer dem ved slutten av terminen." "Report cards appear here when the school publishes them at the end of term.")
                        , EmptyState.settings settings
                        ]
                    ]

                else
                    List.map
                        (\c ->
                            Card.view [ Card.title c.term, Card.headingLevel 3 ]
                                [ Layout.row [ Layout.gap 3, Layout.wrap ]
                                    [ Badge.view [ Badge.settings settings ] (text locale "Utstedt " "Issued " ++ Ui.date settings c.issuedOn)
                                    , case c.correctedOn of
                                        Just day ->
                                            Badge.view [ Badge.tone Theme.Info, Badge.settings settings ] (text locale "Rettet " "Corrected on " ++ Ui.date settings day)

                                        Nothing ->
                                            Html.text ""
                                    , Button.view
                                        [ Button.secondary
                                        , Button.id ("portal-card-" ++ String.fromInt c.id)
                                        , Button.href (Link.internal (Route.href (Route.PrintReportCard c.id)))
                                        , Button.settings settings
                                        ]
                                        (text locale "Åpne og skriv ut" "Open and print")
                                    ]
                                ]
                        )
                        cards
            )
        )
