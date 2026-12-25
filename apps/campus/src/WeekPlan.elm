module WeekPlan exposing (Model, Msg, Outcome, focusEvent, init, lessonOf, reload, replace, restart, set, setToday, update, view, viewWith)

{-| A read-only school week on a `TimeGrid.workWeek`: the lessons of one teacher, room,
homeroom group or student (S9). The timetable's "Week" view, the staff page and the student
overview use it; each gives the question as a query (`teacher=12`) and a date, and gets back
the lesson a person opened. Nothing is changed here.
-}

import Api
import Api.Timetable exposing (Lesson)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Date as Date
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.TimeGrid as TimeGrid
import Timetable
import Ui exposing (Effect(..))


type alias Model =
    { id : String
    , grid : TimeGrid.State
    , lessons : Remote (List Lesson)
    , asked : Maybe ( String, String )
    , query : String
    , from : String
    }


type Msg
    = Got ( String, String ) (Result Api.Failure (List Lesson))
    | GridMsg TimeGrid.Msg
    | Open Int
    | Retry
    | Shift Int
    | ThisWeek


init : String -> Model
init id =
    { id = id
    , grid = TimeGrid.init id |> TimeGrid.setSpan TimeGrid.workWeek
    , lessons = Remote.Loading
    , asked = Nothing
    , query = ""
    , from = ""
    }


{-| The grid from the start on the same week, when a move is over: what its live region said of the drop
("Moved to ...") does not stand after the lesson went back or somewhere else.
-}
restart : Model -> Model
restart model =
    { model
        | grid =
            TimeGrid.init model.id
                |> TimeGrid.setSpan TimeGrid.workWeek
                |> (Date.fromIso model.from |> Maybe.map TimeGrid.showDate |> Maybe.withDefault identity)
    }


{-| Show the school week of a date for a question such as `teacher=12`; ask the server only
when the question or the week is not the one already held.
-}
set : Context -> String -> String -> Model -> ( Model, Cmd Msg )
set context query date model =
    case Date.fromIso date of
        Just d ->
            let
                monday =
                    Date.startOfWeek 1 d

                key =
                    ( query, Date.toIso monday )

                shown =
                    { model | grid = TimeGrid.showDate d model.grid, query = query, from = Date.toIso monday }
            in
            if model.asked == Just key then
                ( shown, Cmd.none )

            else
                ( { shown | asked = Just key, lessons = Remote.Loading }, load context key )

        Nothing ->
            ( model, Cmd.none )


{-| Ask again for the week held (after a lesson was changed); the old lessons stay on screen
until the new ones arrive.
-}
reload : Context -> Model -> ( Model, Cmd Msg )
reload context model =
    case model.asked of
        Just key ->
            ( { model | lessons = Remote.refresh model.lessons }, load context key )

        Nothing ->
            ( model, Cmd.none )


{-| The lesson saved, put in place of the one held, so the grid is right before the week is asked for again.
-}
replace : Lesson -> Model -> Model
replace lesson model =
    { model
        | lessons =
            Remote.map
                (List.map
                    (\l ->
                        if l.id == lesson.id then
                            lesson

                        else
                            l
                    )
                )
                model.lessons
    }


{-| Put the focus back on a lesson of the grid.
-}
focusEvent : Int -> Model -> Cmd Msg
focusEvent id model =
    Cmd.map GridMsg (TimeGrid.focusEvent Timetable.lessonIds id model.grid)


{-| The events of the lessons, with the lesson of a draft left out and its draft put in.
-}
withDraft : Maybe ( Int, TimeGrid.Event Int ) -> (Lesson -> Maybe (TimeGrid.Event Int)) -> List Lesson -> List (TimeGrid.Event Int)
withDraft pending toEvent lessons =
    case pending of
        Just ( id, draft ) ->
            List.filterMap toEvent (List.filter (\l -> l.id /= id) lessons) ++ [ draft ]

        Nothing ->
            List.filterMap toEvent lessons


{-| The week of the school's today.
-}
setToday : Context -> String -> Model -> ( Model, Cmd Msg )
setToday context query model =
    set context query (todayIso context) model


load : Context -> ( String, String ) -> Cmd Msg
load context ( query, from ) =
    let
        to =
            Date.fromIso from |> Maybe.map (Date.addDays 4 >> Date.toIso) |> Maybe.withDefault from
    in
    Ui.get context.settings
        (if String.startsWith "portal=" query then
            -- the guardian's own child: "portal=<student id>"
            "/api/portal/children/" ++ String.dropLeft 7 query ++ "/timetable?week=" ++ from

         else
            "/api/timetable?from=" ++ from ++ "&to=" ++ to ++ "&" ++ query
        )
        Api.Timetable.lessonsDecoder
        (Got ( query, from ))


lessonOf : Int -> Model -> Maybe Lesson
lessonOf id model =
    model.lessons |> Remote.toMaybe |> Maybe.andThen (List.filter (\l -> l.id == id) >> List.head)


todayIso : Context -> String
todayIso context =
    Settings.today context.settings |> Maybe.map Date.toIso |> Maybe.withDefault "2000-01-03"


type alias Outcome =
    { model : Model, cmd : Cmd Msg, effect : Effect, opened : Maybe Lesson, changed : Maybe (TimeGrid.Change Int) }


update : Context -> Msg -> Model -> Outcome
update context msg model =
    case msg of
        Got key result ->
            if Just key /= model.asked then
                Outcome model Cmd.none NoEffect Nothing Nothing

            else
                let
                    ( lessons, effect ) =
                        Ui.settle model.lessons result
                in
                Outcome { model | lessons = lessons } Cmd.none effect Nothing Nothing

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                from =
                    Date.toIso (TimeGrid.visibleRange grid).from
            in
            if TimeGrid.visibleRange grid /= TimeGrid.visibleRange model.grid then
                -- Page Up and Page Down in the grid show another week
                let
                    ( next, ask ) =
                        set context model.query from { model | grid = grid }
                in
                Outcome next (Cmd.batch [ Cmd.map GridMsg cmd, ask ]) NoEffect Nothing Nothing

            else
                Outcome { model | grid = grid } (Cmd.map GridMsg cmd) NoEffect Nothing (TimeGrid.change Timetable.lessonIds model.grid grid)

        Open id ->
            Outcome model Cmd.none NoEffect (lessonOf id model) Nothing

        Retry ->
            Outcome { model | lessons = Remote.refresh model.lessons }
                (model.asked |> Maybe.map (load context) |> Maybe.withDefault Cmd.none)
                NoEffect
                Nothing
                Nothing

        Shift weeks ->
            let
                moved =
                    Date.fromIso model.from |> Maybe.map (Date.addDays (7 * weeks) >> Date.toIso) |> Maybe.withDefault model.from

                ( next, ask ) =
                    set context model.query moved model
            in
            Outcome next ask NoEffect Nothing Nothing

        ThisWeek ->
            let
                ( next, ask ) =
                    set context model.query (todayIso context) model
            in
            Outcome next ask NoEffect Nothing Nothing


{-| The grid with, when `controls` is true, buttons for the week before, this week and the
week after (the timetable page has its own).
-}
view : Context -> { label : String, controls : Bool } -> Model -> Html Msg
view context options model =
    viewWith context { label = options.label, controls = options.controls, writable = False, pending = Nothing } model


{-| The same grid for someone who may change lessons: it is no longer read-only, and a draft
of a gesture (a lesson in its new place) replaces the lesson it moves.
-}
viewWith : Context -> { label : String, controls : Bool, writable : Bool, pending : Maybe ( Int, TimeGrid.Event Int ) } -> Model -> Html Msg
viewWith context options model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        zone =
            Settings.zone settings

        pick nb en =
            Locale.pick locale { nb = nb, en = en }

        range =
            Maybe.map2 (\a b -> { from = a, to = b })
                (Date.fromIso model.from)
                (Date.fromIso model.from |> Maybe.map (Date.addDays 4))
                |> Maybe.withDefault { from = Date.fromEpochDay 0, to = Date.fromEpochDay 0 }

        button suffix label icon message =
            Button.view
                [ Button.secondary
                , Button.icon icon
                , Button.id (model.id ++ "-" ++ suffix)
                , Button.onClick message
                , Button.settings settings
                ]
                label
    in
    Layout.stack [ Layout.gap 2 ]
        [ if options.controls then
            Layout.row [ Layout.gap 2, Layout.wrap ]
                [ button "previous" (pick "Forrige uke" "Previous week") Icon.chevronLeft (Shift -1)
                , button "today" (pick "Denne uken" "This week") Icon.calendar ThisWeek
                , button "next" (pick "Neste uke" "Next week") Icon.chevronRight (Shift 1)
                ]

          else
            Html.text ""
        , TimeGrid.view GridMsg
            [ TimeGrid.ariaLabel options.label
            , TimeGrid.settings settings
            , TimeGrid.readOnly (not options.writable)
            , TimeGrid.remote Timetable.lessonIds range (Remote.map (withDraft options.pending (Timetable.weekEvent zone)) model.lessons)
            , TimeGrid.hours { from = 8, to = 15 }
            , TimeGrid.slotMinutes 15
            , TimeGrid.onOpen Open
            , TimeGrid.onRetry Retry
            ]
            model.grid
        ]
