module Page.Courses exposing (Model, Msg, enter, init, update, view)

{-| Screen 8, the catalogue: every course, searchable by code or title and sortable by code, title,
year or department. The list's query is kept in the address (`/courses?sort=code&page=2`).
-}

import Api
import Api.Catalogue exposing (CourseRow)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int CourseRow
    , asked : Bool
    }


type Msg
    = ListMsg (ServerList.Msg CourseRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer CourseRow))


init : Model
init =
    { list = (ServerList.init "courses" []).state, asked = False }


enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow context
        model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh model.list

         else
            step
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow context model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )


follow : Context -> Model -> ServerList.Step Int CourseRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "courses"
                , route = Route.Courses
                , params = []
                , decoder = Api.Catalogue.courseRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


kindName : Locale -> String -> String
kindName locale kind =
    case kind of
        "core" ->
            text locale "Kjerne" "Core"

        _ ->
            text locale "Valgfag" "Elective"


columns : Settings.Settings -> Locale -> List (Table.Column CourseRow Msg)
columns settings locale =
    [ Table.text (Table.columnId "code") (text locale "Kode" "Code") .code [ Table.width 120, Table.cell (\c -> ListKit.link settings (Route.CourseDetail c.id) c.code) ]
    , Table.text (Table.columnId "title") (text locale "Tittel" "Title") .title [ Table.minWidth 220 ]
    , Table.text (Table.columnId "department") (text locale "Avdeling" "Department") .department [ Table.minWidth 160 ]
    , Table.int (Table.columnId "yearLevel") (text locale "Årstrinn" "Year") .yearLevel [ Table.alignRight, Table.width 100 ]
    , Table.text (Table.columnId "kind") (text locale "Type" "Kind") (\c -> kindName locale c.kind) [ Table.width 110, Table.unsortable ]
    , Table.int (Table.columnId "credits") (text locale "Poeng" "Credits") .credits [ Table.alignRight, Table.width 100, Table.unsortable ]
    , Table.text (Table.columnId "active")
        (text locale "Status" "Status")
        (\c ->
            if c.active then
                text locale "Aktiv" "Active"

            else
                text locale "Utgått" "Retired"
        )
        [ Table.width 110, Table.unsortable ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame
        { title = text locale "Fag" "Courses"
        , intro = text locale "Fagkatalogen med forkunnskaper. Søk og åpne et fag." "The course catalogue with prerequisites. Search and open a course."
        , actions =
            if Context.can context "course.write" then
                [ Button.view
                    [ Button.primary
                    , Button.icon Icon.plus
                    , Button.id "course-new"
                    , Button.href (Link.internal (Route.href Route.CourseNew))
                    , Button.settings settings
                    ]
                    (text locale "Nytt fag" "New course")
                ]

            else
                []
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (text locale "Fagliste" "Course list")
            , Table.settings settings
            , Table.columns (columns settings locale)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (text locale "Søk etter kode eller tittel" "Search by code or title")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "code", "title", "department", "yearLevel" ])
            , Table.emptyState [ EmptyState.title (text locale "Ingen fag funnet" "No courses found") ]
            ]
            model.list
        )
