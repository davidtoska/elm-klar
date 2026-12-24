module Page.StudentGrades exposing (Model, Msg, activate, init, update, view)

{-| The Grades tab of a student (S15): one card per section with the running percent and mark and the
scores behind them. Nothing is asked until the tab is opened.
-}

import Api
import Api.Gradebook as Data exposing (StudentGrades, StudentSection)
import Context exposing (Context)
import Html exposing (Html)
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
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int, data : Remote StudentGrades }


type Msg
    = Got (Result Api.Failure StudentGrades)
    | Retry


init : Int -> Model
init id =
    { id = id, data = Remote.NotAsked }


activate : Context -> Model -> ( Model, Cmd Msg )
activate context model =
    case model.data of
        Remote.NotAsked ->
            ( { model | data = Remote.Loading }, load context model.id )

        _ ->
            ( model, Cmd.none )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/students/" ++ String.fromInt id ++ "/grades") Data.studentGradesDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( data, effect ) =
                    Ui.settle model.data result
            in
            ( { model | data = data }, Cmd.none, effect )

        Retry ->
            ( { model | data = Remote.refresh model.data }, load context model.id, NoEffect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| `transcript` says whether the person may print it: the office and the homeroom teacher.
-}
view : Context -> Bool -> Model -> Html Msg
view context transcript model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        ((if transcript then
            Layout.row []
                [ Button.view
                    [ Button.secondary
                    , Button.id "student-transcript"
                    , Button.href (Link.internal (Route.href (Route.PrintTranscript model.id)))
                    , Button.newTab
                    , Button.settings settings
                    ]
                    (text locale "Karakterutskrift" "Transcript")
                ]

          else
            Html.text ""
         )
            :: RemoteView.view [ RemoteView.onRetry Retry, RemoteView.id "student-grades", RemoteView.settings settings ]
                model.data
                (\grades ->
                    if List.isEmpty grades.sections then
                        [ EmptyState.view [ EmptyState.title (text locale "Ingen karakterer å vise" "No grades to show"), EmptyState.settings settings ] ]

                    else
                        List.map (sectionCard settings locale) grades.sections
                )
        )


sectionCard : Settings.Settings -> Locale -> StudentSection -> Html Msg
sectionCard settings locale s =
    let
        percent =
            s.shownTenths |> Maybe.map (\t -> Format.decimal locale 1 (toFloat t / 10) ++ " %") |> Maybe.withDefault "–"

        points a =
            case a.pointsX10 of
                Just p ->
                    Format.decimal locale 1 (toFloat p / 10) ++ " / " ++ Format.decimal locale 1 (toFloat a.maxPointsX10 / 10)

                Nothing ->
                    flagText locale a.flag ++ " / " ++ Format.decimal locale 1 (toFloat a.maxPointsX10 / 10)
    in
    Card.view [ Card.title (s.section ++ ", " ++ s.term), Card.headingLevel 3 ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings settings ]
            [ DescriptionList.text (text locale "Løpende prosent" "Running percent") percent
            , DescriptionList.text (text locale "Karakter nå" "Mark now") (dash s.mark)
            , DescriptionList.text (text locale "Standpunkt" "Final mark") (dash s.finalMark)
            ]
        , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            (List.map
                (\a -> DescriptionList.text (a.title ++ " (" ++ a.category ++ ")") (points a))
                s.assessments
            )
        ]


flagText : Locale -> String -> String
flagText locale flag =
    case flag of
        "missing" ->
            text locale "Mangler" "Missing"

        "excused" ->
            text locale "Fritatt" "Excused"

        _ ->
            "–"


dash : String -> String
dash value =
    if String.isEmpty value then
        "–"

    else
        value
