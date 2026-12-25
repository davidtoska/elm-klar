module Page.Course exposing (Model, Msg, init, update, view)

{-| Screen 8, one course: the record, its prerequisites and this term's sections. The edit is the
form at `/courses/:id/edit` (`Page.CourseForm`).
-}

import Api
import Api.Catalogue exposing (Course, CourseSection, Prerequisite)
import Context exposing (Context)
import Copy.School as School
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , course : Remote Course
    , prerequisites : Table.State Int
    , sections : Table.State Int
    }


type Msg
    = Got (Result Api.Failure Course)
    | Reload
    | PrerequisitesMsg Table.Msg
    | SectionsMsg Table.Msg


init : Context -> Int -> ( Model, Cmd Msg )
init context id =
    ( { id = id
      , course = Remote.Loading
      , prerequisites = Table.init "course-prerequisites"
      , sections = Table.init "course-sections"
      }
    , load context id
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/courses/" ++ String.fromInt id) Api.Catalogue.courseDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( course, effect ) =
                    Ui.settle model.course result
            in
            ( { model | course = course }, Cmd.none, effect )

        Reload ->
            ( { model | course = Remote.refresh model.course }, load context model.id, NoEffect )

        PrerequisitesMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.prerequisites
            in
            ( { model | prerequisites = table }, Cmd.map PrerequisitesMsg cmd, NoEffect )

        SectionsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.sections
            in
            ( { model | sections = table }, Cmd.map SectionsMsg cmd, NoEffect )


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

        loaded =
            Remote.toMaybe model.course
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.pageHeader
            { title = text locale "Fag" "Course"
            , subtitle = loaded |> Maybe.map (\c -> c.code ++ " " ++ c.title) |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Courses, text locale "Fag" "Courses" )
            , actions =
                if Context.can context "course.write" && loaded /= Nothing then
                    [ Button.view
                        [ Button.secondary
                        , Button.icon Icon.edit
                        , Button.id "course-edit"
                        , Button.href (Link.internal (Route.href (Route.CourseEdit model.id)))
                        , Button.settings settings
                        ]
                        (text locale "Rediger" "Edit")
                    ]

                else
                    []
            , badges = []
            }
            :: RemoteView.view [ RemoteView.onRetry Reload, RemoteView.id "course-overview", RemoteView.settings settings ]
                model.course
                (overview context model)
        )


overview : Context -> Model -> Course -> List (Html Msg)
overview context model c =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        yesNo flag =
            if flag then
                text locale "Ja" "Yes"

            else
                text locale "Nei" "No"
    in
    [ Card.view [ Card.title (text locale "Oversikt" "Overview"), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            [ DescriptionList.text (text locale "Kode" "Code") c.code
            , DescriptionList.text (text locale "Tittel" "Title") c.title
            , DescriptionList.text (text locale "Avdeling" "Department") c.department
            , DescriptionList.text (text locale "Årstrinn" "Year") (String.fromInt c.yearLevel)
            , DescriptionList.text (text locale "Type" "Kind")
                (if c.kind == "core" then
                    text locale "Kjerne" "Core"

                 else
                    text locale "Valgfag" "Elective"
                )
            , DescriptionList.text (text locale "Poeng" "Credits") (String.fromInt c.credits)
            , DescriptionList.text (text locale "Timer per uke" "Lessons per week") (String.fromInt c.weeklyLessons)
            , DescriptionList.text (text locale "Dobbelttime" "Double lesson") (yesNo c.doubleLesson)
            , DescriptionList.text (text locale "Romtype" "Room type") (c.requiresRoomType |> Maybe.map (School.roomType locale) |> Maybe.withDefault "–")
            , DescriptionList.text (text locale "Aktiv" "Active") (yesNo c.active)
            , DescriptionList.text (text locale "Beskrivelse" "Description")
                (if String.isEmpty c.description then
                    "–"

                 else
                    c.description
                )
            ]
        ]
    , Card.view [ Card.title (text locale "Forkunnskaper" "Prerequisites"), Card.headingLevel 2 ]
        [ Table.view PrerequisitesMsg
            [ Table.ariaLabel (text locale "Forkunnskaper" "Prerequisites")
            , Table.settings settings
            , Table.columns (prerequisiteColumns settings locale)
            , Table.rowId Ids.int .courseId
            , Table.remote (Remote.Loaded c.prerequisites)
            , Table.emptyState [ EmptyState.title (text locale "Ingen forkunnskaper" "No prerequisites") ]
            ]
            model.prerequisites
        ]
    , Card.view [ Card.title (text locale "Undervisningsgrupper" "Sections"), Card.headingLevel 2 ]
        [ Table.view SectionsMsg
            [ Table.ariaLabel (text locale "Grupper" "Sections")
            , Table.settings settings
            , Table.columns (sectionColumns settings locale)
            , Table.rowId Ids.int .id
            , Table.remote (Remote.Loaded c.sections)
            , Table.emptyState [ EmptyState.title (text locale "Ingen grupper" "No sections") ]
            ]
            model.sections
        ]
    ]


prerequisiteColumns : Settings.Settings -> Locale -> List (Table.Column Prerequisite Msg)
prerequisiteColumns settings locale =
    [ Table.text (Table.columnId "code") (text locale "Kode" "Code") .code [ Table.width 120, Table.cell (\p -> ListKit.link settings (Route.CourseDetail p.courseId) p.code) ]
    , Table.text (Table.columnId "title") (text locale "Tittel" "Title") .title [ Table.minWidth 200 ]
    , Table.int (Table.columnId "minMark") (text locale "Minstekarakter" "Minimum mark") .minMark [ Table.alignRight, Table.width 150 ]
    , Table.text (Table.columnId "concurrent")
        (text locale "Samtidig" "Concurrent")
        (\p ->
            if p.allowConcurrent then
                text locale "Tillatt" "Allowed"

            else
                "–"
        )
        [ Table.width 120 ]
    ]


sectionColumns : Settings.Settings -> Locale -> List (Table.Column CourseSection Msg)
sectionColumns settings locale =
    [ Table.text (Table.columnId "name") (text locale "Gruppe" "Section") .name [ Table.minWidth 160, Table.cell (\s -> ListKit.link settings (Route.SectionDetail s.id) s.name) ]
    , Table.text (Table.columnId "term") (text locale "Termin" "Term") .term [ Table.width 160 ]
    , Table.text (Table.columnId "block") (text locale "Blokk" "Block") .block [ Table.width 90 ]
    , Table.int (Table.columnId "enrolled") (text locale "Påmeldt" "Enrolled") .enrolled [ Table.alignRight, Table.width 110 ]
    , Table.int (Table.columnId "capacity") (text locale "Plasser" "Capacity") .capacity [ Table.alignRight, Table.width 110 ]
    ]
