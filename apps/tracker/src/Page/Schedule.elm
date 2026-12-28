module Page.Schedule exposing
    ( Model
    , Msg
    , init
    , overlays
    , update
    , view
    )

{-| The schedule of a roadmap (screen 28): the month of `Page.Month` with the epics and sprints of
one project.
-}

import Api exposing (ProjectDetail)
import Api.Roadmap as Roads
import Context exposing (Context)
import Copy.Roadmap as T
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Layout as Layout
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Page.Month as Month
import Page.Projects.Event as Event exposing (Event)
import Page.Projects.Nav as Nav
import Page.Roadmap.Tabs as Tabs
import Route exposing (ProjectsTarget(..))


type alias Model =
    { key : String
    , detail : Remote ProjectDetail
    , month : Month.Model
    }


type Msg
    = GotDetail (Result Remote.Problem ProjectDetail)
    | MonthMsg Month.Msg
    | Switch ProjectsTarget


init : Context -> String -> ( Model, Cmd Msg )
init ctx key =
    let
        ( month, cmd ) =
            Month.init ctx "schedule" (Roads.schedule key)
    in
    ( { key = key, detail = Remote.Loading, month = month }
    , Cmd.batch [ Cmd.map MonthMsg cmd, Api.get ("projects/" ++ key) Api.projectDetailDecoder GotDetail ]
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = Remote.settle model.detail result }
            , Cmd.none
            , case result of
                Err problem ->
                    expired problem

                Ok _ ->
                    Nothing
            )

        MonthMsg inner ->
            let
                ( month, cmd, problem ) =
                    Month.update ctx (Roads.schedule model.key) inner model.month
            in
            ( { model | month = month }, Cmd.map MonthMsg cmd, Maybe.andThen expired problem )

        Switch target ->
            ( model, Cmd.none, Just (Event.GoTo target) )


expired : Remote.Problem -> Maybe Event
expired problem =
    if KlarApi.sessionEnded problem then
        Just Event.Expired

    else
        Nothing


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Nav.view ctx.settings (Nav.rights ctx (Remote.toMaybe model.detail)) model.key (Remote.toMaybe model.detail) (ProjectsSchedule model.key) <|
        Layout.stack [ Layout.gap 4 ]
            [ Tabs.view ctx.settings Switch model.key (ProjectsSchedule model.key)
            , Text.muted (T.scheduleHint l)
            , Month.view ctx (T.asSchedule l ++ " " ++ model.key) model.month |> Html.map MonthMsg
            ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    List.map (Overlay.map MonthMsg) (Month.overlays ctx model.month)
