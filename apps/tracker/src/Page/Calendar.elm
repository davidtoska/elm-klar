module Page.Calendar exposing
    ( Model
    , Msg
    , init
    , overlays
    , update
    , view
    )

{-| The calendar over the projects (screen 34): the month of `Page.Month` with sprints, epics,
releases and the issues that wait for the person, for all projects or for the chosen ones.
-}

import Api exposing (Failure)
import Api.Roadmap as Roads
import Context exposing (Context, Out(..))
import Copy
import Copy.Roadmap as T
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Page.Month as Month


type alias Model =
    { projects : Remote (List Api.Project)
    , chosen : MultiSelect.State String
    , month : Month.Model
    }


type Msg
    = ProjectsGot (Result Failure (List Api.Project))
    | ProjectsAgain
    | ChosenMsg (MultiSelect.Msg String)
    | MonthMsg Month.Msg


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        ( month, cmd ) =
            Month.init ctx "calendar" (Roads.calendar [])
    in
    ( { projects = Remote.Loading, chosen = MultiSelect.init "calendar-projects", month = month }
    , Cmd.batch [ Cmd.map MonthMsg cmd, loadProjects ]
    )


loadProjects : Cmd Msg
loadProjects =
    Api.get "projects" Api.projectsDecoder ProjectsGot


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ProjectsGot result ->
            ( { model | projects = Remote.settle model.projects (Result.mapError Api.failureProblem result) }
            , Cmd.none
            , case result of
                Err failure ->
                    expired failure

                Ok _ ->
                    []
            )

        ProjectsAgain ->
            ( { model | projects = Remote.Loading }, loadProjects, [] )

        ChosenMsg inner ->
            let
                ( chosen, cmd ) =
                    MultiSelect.update inner model.chosen
            in
            if MultiSelect.values chosen == MultiSelect.values model.chosen then
                ( { model | chosen = chosen }, Cmd.map ChosenMsg cmd, [] )

            else
                let
                    ( month, request ) =
                        Month.reload (Roads.calendar (MultiSelect.values chosen)) model.month
                in
                ( { model | chosen = chosen, month = month }, Cmd.batch [ Cmd.map ChosenMsg cmd, Cmd.map MonthMsg request ], [] )

        MonthMsg inner ->
            let
                ( month, cmd, failure ) =
                    Month.update ctx (Roads.calendar (MultiSelect.values model.chosen)) inner model.month
            in
            ( { model | month = month }, Cmd.map MonthMsg cmd, Maybe.map expired failure |> Maybe.withDefault [] )


expired : Failure -> List Out
expired failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (T.calendar l), PageHeader.subtitle (T.calendarHint l) ]
        , MultiSelect.view ChosenMsg
            [ MultiSelect.label (Copy.projects l)
            , MultiSelect.placeholder (T.allProjects l)
            , MultiSelect.remote (Remote.map (List.filter (not << .archived) >> List.map (\p -> Select.option p.key (p.key ++ " · " ++ p.name))) model.projects)
            , MultiSelect.onRetry ProjectsAgain
            , MultiSelect.clearable
            , MultiSelect.settings ctx.settings
            ]
            model.chosen
        , Month.view ctx (T.calendar l) model.month |> Html.map MonthMsg
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    List.map (Overlay.map MonthMsg) (Month.overlays ctx model.month)
