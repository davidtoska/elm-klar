module Page.Start exposing (Model, Msg, init, refresh, update, view)

{-| The start page: three tiles, each with its own request and its own retry, and for a
teacher their sections of the current term. Made fresh every time the route is entered.
-}

import Api
import Api.Attendance exposing (MyDay)
import Api.Json
import Api.People exposing (SectionRow)
import Context exposing (Context)
import Copy
import Copy.People as People
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.Date as Date
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.StartCharts as Charts
import Page.StartDay as StartDay
import Page.TimetableLesson exposing (longDate, text)
import Route
import Timetable
import Ui exposing (Effect(..))


type alias Model =
    { students : Remote Int
    , sections : Remote Int
    , full : Remote Int
    , mine : Remote (List SectionRow)
    , missing : Remote Int
    , rate : Remote Int
    , unexplained : Remote Int
    , toApprove : Remote Int
    , noCover : Remote Int
    , toReview : Remote Int
    , lapsed : Remote Int
    , overdue : Remote Int
    , toIssue : Remote Int
    , myDay : Remote MyDay
    , charts : Charts.Model
    }


type Tile
    = Students
    | Sections
    | Full
    | Missing
    | Rate
    | Unexplained
    | ToApprove
    | NoCover
    | ToReview
    | Lapsed
    | Overdue
    | ToIssue


type Msg
    = GotTile Tile (Result Api.Failure Int)
    | GotMine (Result Api.Failure (List SectionRow))
    | GotMyDay (Result Api.Failure MyDay)
    | RetryMyDay
    | Retry Tile
    | RetryMine
    | Refresh
    | ChartsMsg Charts.Msg
    | Open String


init : Context -> ( Model, Cmd Msg )
init context =
    let
        ( charts, chartsCmd ) =
            Charts.init context
    in
    ( { students = Remote.Loading
      , sections = Remote.Loading
      , full = Remote.Loading
      , mine = mineStart context
      , missing = tileStart context "attendance.read"
      , rate = tileStart context "report.read"
      , unexplained = tileStart context "attendance.amend"
      , toApprove = tileStart context "grades.approve"
      , noCover = tileStart context "timetable.write"
      , toReview = tileStart context "admissions.read"
      , lapsed = tileStart context "admissions.read"
      , overdue = tileStart context "fees.write"
      , toIssue = tileStart context "fees.write"
      , myDay = teacherStart context
      , charts = charts
      }
    , Cmd.batch [ loadAll context, Cmd.map ChartsMsg chartsCmd ]
    )


loadAll : Context -> Cmd Msg
loadAll context =
    Cmd.batch
        [ tileCmd context Students
        , tileCmd context Sections
        , tileCmd context Full
        , mineCmd context
        , myDayCmd context
        , permittedTile context Missing
        , permittedTile context Rate
        , permittedTile context Unexplained
        , permittedTile context ToApprove
        , permittedTile context NoCover
        , permittedTile context ToReview
        , permittedTile context Lapsed
        , permittedTile context Overdue
        , permittedTile context ToIssue
        ]


{-| The server says something changed: ask again, keeping what is on screen until the answers come.
-}
refresh : Msg
refresh =
    Refresh


again : Remote a -> Remote a
again remote =
    case remote of
        Remote.NotAsked ->
            remote

        _ ->
            Remote.refresh remote


tileStart : Context -> String -> Remote Int
tileStart context permission =
    if Context.can context permission then
        Remote.Loading

    else
        Remote.NotAsked


tilePermission : Tile -> String
tilePermission tile =
    case tile of
        Rate ->
            "report.read"

        ToApprove ->
            "grades.approve"

        NoCover ->
            "timetable.write"

        Missing ->
            "attendance.read"

        Overdue ->
            "fees.write"

        ToIssue ->
            "fees.write"

        _ ->
            "attendance.amend"


permittedTile : Context -> Tile -> Cmd Msg
permittedTile context tile =
    if Context.can context (tilePermission tile) then
        tileCmd context tile

    else
        Cmd.none


teacherStart : Context -> Remote MyDay
teacherStart context =
    if context.role == "teacher" then
        Remote.Loading

    else
        Remote.NotAsked


myDayCmd : Context -> Cmd Msg
myDayCmd context =
    if context.role == "teacher" then
        Ui.get context.settings "/api/my-day" Api.Attendance.myDayDecoder GotMyDay

    else
        Cmd.none


mineStart : Context -> Remote (List SectionRow)
mineStart context =
    case context.staffId of
        Just _ ->
            if context.role == "teacher" then
                Remote.Loading

            else
                Remote.NotAsked

        Nothing ->
            Remote.NotAsked


tileName : Tile -> String
tileName tile =
    case tile of
        Students ->
            "students"

        Sections ->
            "sections"

        Full ->
            "sectionsFull"

        Missing ->
            "registersMissing"

        Rate ->
            "attendanceRate"

        Unexplained ->
            "unexplainedToday"

        ToApprove ->
            "sectionsToApprove"

        NoCover ->
            "lessonsWithoutCover"

        ToReview ->
            "applicationsToReview"

        Lapsed ->
            "offersLapsed"

        Overdue ->
            "invoicesOverdue"

        ToIssue ->
            "invoicesToIssue"


tileCmd : Context -> Tile -> Cmd Msg
tileCmd context tile =
    Ui.get context.settings ("/api/dashboard/" ++ tileName tile) Api.People.tileDecoder (GotTile tile)


mineCmd : Context -> Cmd Msg
mineCmd context =
    case ( context.role, context.staffId ) of
        ( "teacher", Just staff ) ->
            Ui.get context.settings
                ("/api/sections?pageSize=50&sort=name&teacher=" ++ String.fromInt staff)
                (Api.Json.listDecoder Api.People.sectionRowDecoder)
                GotMine

        _ ->
            Cmd.none


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotTile tile result ->
            case tile of
                Students ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.students result
                    in
                    ( { model | students = remote }, Cmd.none, effect )

                Sections ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.sections result
                    in
                    ( { model | sections = remote }, Cmd.none, effect )

                Full ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.full result
                    in
                    ( { model | full = remote }, Cmd.none, effect )

                Missing ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.missing result
                    in
                    ( { model | missing = remote }, Cmd.none, effect )

                Rate ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.rate result
                    in
                    ( { model | rate = remote }, Cmd.none, effect )

                Unexplained ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.unexplained result
                    in
                    ( { model | unexplained = remote }, Cmd.none, effect )

                ToApprove ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.toApprove result
                    in
                    ( { model | toApprove = remote }, Cmd.none, effect )

                NoCover ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.noCover result
                    in
                    ( { model | noCover = remote }, Cmd.none, effect )

                ToReview ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.toReview result
                    in
                    ( { model | toReview = remote }, Cmd.none, effect )

                Lapsed ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.lapsed result
                    in
                    ( { model | lapsed = remote }, Cmd.none, effect )

                Overdue ->
                    Ui.settle model.overdue result |> (\( remote, effect ) -> ( { model | overdue = remote }, Cmd.none, effect ))

                ToIssue ->
                    Ui.settle model.toIssue result |> (\( remote, effect ) -> ( { model | toIssue = remote }, Cmd.none, effect ))

        GotMyDay result ->
            let
                ( remote, effect ) =
                    Ui.settle model.myDay result
            in
            ( { model | myDay = remote }, Cmd.none, effect )

        RetryMyDay ->
            ( { model | myDay = Remote.refresh model.myDay }, myDayCmd context, NoEffect )

        GotMine result ->
            let
                ( remote, effect ) =
                    Ui.settle model.mine result
            in
            ( { model | mine = remote }, Cmd.none, effect )

        Retry tile ->
            case tile of
                Students ->
                    ( { model | students = Remote.refresh model.students }, tileCmd context tile, NoEffect )

                Sections ->
                    ( { model | sections = Remote.refresh model.sections }, tileCmd context tile, NoEffect )

                Full ->
                    ( { model | full = Remote.refresh model.full }, tileCmd context tile, NoEffect )

                Missing ->
                    ( { model | missing = Remote.refresh model.missing }, tileCmd context tile, NoEffect )

                Rate ->
                    ( { model | rate = Remote.refresh model.rate }, tileCmd context tile, NoEffect )

                Unexplained ->
                    ( { model | unexplained = Remote.refresh model.unexplained }, tileCmd context tile, NoEffect )

                ToApprove ->
                    ( { model | toApprove = Remote.refresh model.toApprove }, tileCmd context tile, NoEffect )

                NoCover ->
                    ( { model | noCover = Remote.refresh model.noCover }, tileCmd context tile, NoEffect )

                ToReview ->
                    ( { model | toReview = Remote.refresh model.toReview }, tileCmd context tile, NoEffect )

                Lapsed ->
                    ( { model | lapsed = Remote.refresh model.lapsed }, tileCmd context tile, NoEffect )

                Overdue ->
                    ( { model | overdue = Remote.refresh model.overdue }, tileCmd context tile, NoEffect )

                ToIssue ->
                    ( { model | toIssue = Remote.refresh model.toIssue }, tileCmd context tile, NoEffect )

        ChartsMsg inner ->
            let
                ( charts, cmd, effect ) =
                    Charts.update context inner model.charts
            in
            ( { model | charts = charts }, Cmd.map ChartsMsg cmd, effect )

        Refresh ->
            let
                ( charts, chartsCmd, _ ) =
                    Charts.update context Charts.refresh model.charts
            in
            ( { model
                | charts = charts
                , students = again model.students
                , sections = again model.sections
                , full = again model.full
                , mine = again model.mine
                , missing = again model.missing
                , rate = again model.rate
                , unexplained = again model.unexplained
                , toApprove = again model.toApprove
                , noCover = again model.noCover
                , toReview = again model.toReview
                , lapsed = again model.lapsed
                , overdue = again model.overdue
                , toIssue = again model.toIssue
                , myDay = again model.myDay
              }
            , Cmd.batch [ loadAll context, Cmd.map ChartsMsg chartsCmd ]
            , NoEffect
            )

        RetryMine ->
            ( { model | mine = Remote.refresh model.mine }, mineCmd context, NoEffect )

        Open address ->
            ( model, Cmd.none, GoTo address )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tile label tileKey remote id target =
            tileWith label tileKey remote id target (\n -> [ Stat.int n ])

        tileWith label tileKey remote id target content =
            Stat.view
                ([ Stat.label label
                 , Stat.id id
                 , Stat.onRetry (Retry tileKey)
                 , Stat.remote remote content
                 , Stat.settings settings
                 ]
                    ++ (case target of
                            Just address ->
                                [ Stat.onClick (Open address) ]

                            Nothing ->
                                []
                       )
                )
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = Copy.start locale
            , subtitle = People.startIntro locale (Ui.todayLine settings)
            , back = Nothing
            , actions = []
            , badges = []
            }
        , Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
            [ tile (People.tileStudents locale) Students model.students "tile-students" (Just (Route.href Route.Students ++ "?status=active"))
            , tile (People.tileSections locale) Sections model.sections "tile-sections" Nothing
            , tile (People.tileSectionsFull locale) Full model.full "tile-full" Nothing
            ]
        , let
            attendanceTiles =
                (if Context.can context "attendance.read" && context.role /= "teacher" then
                    [ tile (text locale "Lister som mangler nå" "Registers missing now") Missing model.missing "tile-registers-missing" (Just (Route.href Route.Registers)) ]

                 else
                    []
                )
                    ++ (if Context.can context "report.read" then
                            [ tileWith (text locale "Oppmøte siste 30 dager" "Attendance, last 30 days") Rate model.rate "tile-attendance-rate" (Just (Route.href Route.AttendanceReport)) (\bp -> [ Stat.decimal 1 (toFloat bp / 100), Stat.unit "%" ]) ]

                        else
                            []
                       )
                    ++ (if Context.can context "attendance.amend" then
                            [ tile (text locale "Uforklart fravær i dag" "Unexplained absence today") Unexplained model.unexplained "tile-unexplained-today" (Just (Route.href Route.AbsenceLog ++ unexplainedQuery settings)) ]

                        else
                            []
                       )
                    ++ (if Context.can context "timetable.write" then
                            [ tile (text locale "Timer uten vikar" "Lessons without cover") NoCover model.noCover "tile-lessons-without-cover" (Just (Route.href Route.Cover)) ]

                        else
                            []
                       )
                    ++ (if Context.can context "fees.write" then
                            [ tile (text locale "Forfalte fakturaer" "Invoices overdue") Overdue model.overdue "tile-invoices-overdue" (Just (Route.href Route.Invoices ++ "?overdue=true"))
                            , tile (text locale "Fakturakladder" "Drafts to issue") ToIssue model.toIssue "tile-invoices-to-issue" (Just (Route.href Route.Invoices ++ "?status=draft"))
                            ]

                        else
                            []
                       )
                    ++ (if Context.can context "admissions.read" then
                            [ tile (text locale "Søknader til vurdering" "Applications to review") ToReview model.toReview "tile-applications-to-review" (Just (Route.href Route.Admissions))
                            , tile (text locale "Utløpte tilbud" "Offers lapsed") Lapsed model.lapsed "tile-offers-lapsed" (Just (Route.href Route.Admissions))
                            ]

                        else
                            []
                       )
                    ++ (if Context.can context "grades.approve" then
                            [ tile (text locale "Undervisningsgrupper til godkjenning" "Sections to approve") ToApprove model.toApprove "tile-sections-to-approve" (Just (Route.href Route.Approvals)) ]

                        else
                            []
                       )
          in
          if List.isEmpty attendanceTiles then
            Html.text ""

          else
            Layout.grid [ Layout.minColumn 220, Layout.gap 4 ] attendanceTiles
        , Html.map ChartsMsg (Charts.view context model.charts)
        , StartDay.view context RetryMyDay model.myDay
        , mineCard context model
        , Card.view [ Card.title (People.waitingForYou locale), Card.headingLevel 2 ]
            [ Text.secondary (People.waitingNothing locale) ]
        ]


mineCard : Context -> Model -> Html Msg
mineCard context model =
    let
        locale =
            Settings.locale context.settings
    in
    if context.role /= "teacher" then
        Html.text ""

    else
        Card.view [ Card.title (People.teacherSections locale), Card.headingLevel 2 ]
            [ ListItem.viewRemote
                [ ListItem.ariaLabel (People.teacherSections locale)
                , ListItem.listId "my-sections"
                , ListItem.onRetry RetryMine
                , ListItem.settings context.settings
                ]
                (Remote.map
                    (List.map
                        (\s ->
                            ( String.fromInt s.id
                            , ListItem.view
                                [ ListItem.secondary (s.courseTitle ++ " · " ++ s.room)
                                , ListItem.meta (String.fromInt s.enrolled ++ "/" ++ String.fromInt s.capacity)
                                ]
                                s.name
                            )
                        )
                    )
                    model.mine
                )
            ]


{-| The absence log as the tile counts it: today's absences with no notice.
-}
unexplainedQuery : Settings.Settings -> String
unexplainedQuery settings =
    case Settings.today settings of
        Just today ->
            "?status=absent&noNotice=true&from=" ++ Date.toIso today ++ "&to=" ++ Date.toIso today

        Nothing ->
            ""
