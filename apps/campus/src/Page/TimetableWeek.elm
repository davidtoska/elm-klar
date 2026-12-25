module Page.TimetableWeek exposing (Model, Msg, Outcome, focusEvent, init, lessonOf, reload, replace, restart, sync, update, view)

{-| The "Week" view of the timetable (S9): the school week of one teacher, one room or one
homeroom group on a read-only `TimeGrid.workWeek`. A kind `Select` and a subject `Select` choose
whose week; both are in the address (`view=week&kind=teacher&who=12`), which `Page.Timetable`
owns. The group view shows the group's core sections and says so.
-}

import Api
import Api.Catalogue exposing (Room)
import Api.People exposing (Group)
import Api.Timetable exposing (Lesson, Person)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TimeGrid as TimeGrid
import Ui exposing (Effect(..))
import WeekPlan


type alias Model =
    { plan : WeekPlan.Model
    , kinds : Select.State String
    , subjects : Select.State String
    , teachers : Remote (List Person)
    , groups : Remote (List Group)
    , kind : String
    , who : String
    , asked : Bool
    }


type Msg
    = GotTeachers (Result Api.Failure (List Person))
    | GotGroups (Result Api.Failure (List Group))
    | PlanMsg WeekPlan.Msg
    | KindMsg (Select.Msg String)
    | SubjectMsg (Select.Msg String)


type alias Outcome =
    { model : Model, cmd : Cmd Msg, effect : Effect, opened : Maybe Lesson, changed : Maybe (TimeGrid.Change Int) }


init : Model
init =
    { plan = WeekPlan.init "timetable-week"
    , kinds = Select.init "timetable-week-kind"
    , subjects = Select.init "timetable-week-subject"
    , teachers = Remote.Loading
    , groups = Remote.Loading
    , kind = "teacher"
    , who = ""
    , asked = False
    }


{-| A lesson of the week held.
-}
lessonOf : Int -> Model -> Maybe Lesson
lessonOf id model =
    WeekPlan.lessonOf id model.plan


{-| A saved lesson put in place of the one held.
-}
replace : Lesson -> Model -> Model
replace lesson model =
    { model | plan = WeekPlan.replace lesson model.plan }


{-| See `WeekPlan.restart`.
-}
restart : Model -> Model
restart model =
    { model | plan = WeekPlan.restart model.plan }


{-| The focus back on a lesson of the grid.
-}
focusEvent : Int -> Model -> Cmd Msg
focusEvent id model =
    Cmd.map PlanMsg (WeekPlan.focusEvent id model.plan)


{-| The subjects of a kind as (id, label), sorted as the server and the rooms list sort them.
-}
subjectsOf : Remote (List Room) -> Model -> List ( String, String )
subjectsOf rooms model =
    case model.kind of
        "room" ->
            rooms
                |> Remote.toMaybe
                |> Maybe.withDefault []
                |> List.filter .active
                |> List.sortBy .code
                |> List.map (\r -> ( String.fromInt r.id, r.code ))

        "group" ->
            model.groups |> Remote.toMaybe |> Maybe.withDefault [] |> List.map (\g -> ( String.fromInt g.id, g.name ))

        _ ->
            model.teachers |> Remote.toMaybe |> Maybe.withDefault [] |> List.map (\p -> ( String.fromInt p.id, p.name ))


normalKind : String -> String
normalKind kind =
    if List.member kind [ "teacher", "room", "group" ] then
        kind

    else
        "teacher"


{-| The week held, asked for again after a lesson was changed.
-}
reload : Context -> Model -> ( Model, Cmd Msg )
reload context model =
    let
        ( plan, cmd ) =
            WeekPlan.reload context model.plan
    in
    ( { model | plan = plan }, Cmd.map PlanMsg cmd )


{-| The week of the address: asks for the options once, and shows the week as soon as the
subject is known. With no subject in the address a teacher sees their own week, a homeroom
teacher their group's, and anyone else the first in the list.
-}
sync : Context -> Remote (List Room) -> { date : String, kind : String, who : String } -> Model -> ( Model, Cmd Msg )
sync context rooms wanted model =
    let
        moved =
            { model | kind = normalKind wanted.kind, who = wanted.who, asked = True }

        fetch =
            if model.asked then
                Cmd.none

            else
                Cmd.batch
                    [ Ui.get context.settings "/api/timetable/teachers" Api.Timetable.peopleDecoder GotTeachers
                    , Ui.get context.settings "/api/groups" Api.People.groupsDecoder GotGroups
                    ]

        options =
            subjectsOf rooms moved

        own =
            case moved.kind of
                "teacher" ->
                    context.staffId

                "group" ->
                    context.homeroomGroupId

                _ ->
                    Nothing

        chosen =
            if List.any (\( id, _ ) -> id == moved.who) options then
                Just moved.who

            else
                case own |> Maybe.map String.fromInt of
                    Just mine ->
                        if List.any (\( id, _ ) -> id == mine) options then
                            Just mine

                        else
                            options |> List.head |> Maybe.map Tuple.first

                    Nothing ->
                        options |> List.head |> Maybe.map Tuple.first

        shown =
            { moved
                | kinds = Select.setValue (Just moved.kind) moved.kinds
                , subjects = Select.setValue chosen moved.subjects
            }
    in
    case chosen of
        Just who ->
            let
                ( plan, ask ) =
                    WeekPlan.set context (moved.kind ++ "=" ++ who) wanted.date shown.plan
            in
            ( { shown | plan = plan }, Cmd.batch [ fetch, Cmd.map PlanMsg ask ] )

        Nothing ->
            ( shown, fetch )


update : Context -> Remote (List Room) -> (String -> String -> String) -> String -> Msg -> Model -> Outcome
update context rooms toAddress date msg model =
    case msg of
        GotTeachers result ->
            let
                ( teachers, effect ) =
                    Ui.settle model.teachers result

                ( next, cmd ) =
                    sync context rooms { date = date, kind = model.kind, who = model.who } { model | teachers = teachers }
            in
            Outcome next cmd effect Nothing Nothing

        GotGroups result ->
            let
                ( groups, effect ) =
                    Ui.settle model.groups result

                ( next, cmd ) =
                    sync context rooms { date = date, kind = model.kind, who = model.who } { model | groups = groups }
            in
            Outcome next cmd effect Nothing Nothing

        PlanMsg inner ->
            let
                out =
                    WeekPlan.update context inner model.plan
            in
            Outcome { model | plan = out.model } (Cmd.map PlanMsg out.cmd) out.effect out.opened out.changed

        KindMsg inner ->
            let
                ( kinds, cmd ) =
                    Select.update inner model.kinds

                kind =
                    Select.value kinds |> Maybe.withDefault model.kind
            in
            if kind /= model.kind then
                Outcome { model | kinds = kinds } (Cmd.map KindMsg cmd) (GoTo (toAddress kind "")) Nothing Nothing

            else
                Outcome { model | kinds = kinds } (Cmd.map KindMsg cmd) NoEffect Nothing Nothing

        SubjectMsg inner ->
            let
                ( subjects, cmd ) =
                    Select.update inner model.subjects

                who =
                    Select.value subjects |> Maybe.withDefault model.who
            in
            if who /= model.who then
                Outcome { model | subjects = subjects } (Cmd.map SubjectMsg cmd) (GoTo (toAddress model.kind who)) Nothing Nothing

            else
                Outcome { model | subjects = subjects } (Cmd.map SubjectMsg cmd) NoEffect Nothing Nothing


view : Context -> Remote (List Room) -> { writable : Bool, pending : Maybe ( Int, TimeGrid.Event Int ) } -> Model -> Html Msg
view context rooms gesture model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        pick nb en =
            Locale.pick locale { nb = nb, en = en }

        subjectName =
            subjectsOf rooms model
                |> List.filter (\( id, _ ) -> Just id == Select.value model.subjects)
                |> List.head
                |> Maybe.map Tuple.second
                |> Maybe.withDefault ""

        label =
            case model.kind of
                "room" ->
                    pick "Timeplan, uke for rom " "Timetable, week of room " ++ subjectName

                "group" ->
                    pick "Timeplan, uke for gruppe " "Timetable, week of group " ++ subjectName

                _ ->
                    pick "Timeplan, uke for " "Timetable, week of " ++ subjectName
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            [ Select.view KindMsg
                [ Select.label (pick "Vis uke for" "Week of")
                , Select.options
                    [ Select.option "teacher" (pick "Lærer" "Teacher")
                    , Select.option "room" (pick "Rom" "Room")
                    , Select.option "group" (pick "Kontaktgruppe" "Homeroom group")
                    ]
                , Select.settings settings
                ]
                model.kinds
            , Select.view SubjectMsg
                [ Select.label
                    (case model.kind of
                        "room" ->
                            pick "Rom" "Room"

                        "group" ->
                            pick "Gruppe" "Group"

                        _ ->
                            pick "Lærer" "Teacher"
                    )
                , Select.options (List.map (\( id, name ) -> Select.option id name) (subjectsOf rooms model))
                , Select.settings settings
                ]
                model.subjects
            ]
        , if model.kind == "group" && subjectName /= "" then
            Html.p []
                [ Html.text
                    (pick ("Kjernetimer for " ++ subjectName ++ "; valgfag er ulike for hver elev")
                        ("Core lessons of " ++ subjectName ++ "; electives differ per student")
                    )
                ]

          else
            Html.text ""
        , Html.map PlanMsg (WeekPlan.viewWith context { label = label, controls = False, writable = gesture.writable, pending = gesture.pending } model.plan)
        ]
