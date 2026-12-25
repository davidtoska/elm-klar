module Page.Gradebooks exposing (Model, Msg, init, statusName, update, view)

{-| Screen 19, the gradebooks of the term: a teacher's own sections (the office sees all), with the
assessments graded of the total as a `Progress`, the class average and the grade status. A section
without categories says "Set up categories first" and links to the setup.
-}

import Api
import Api.Gradebook as Data exposing (GradebookRow)
import Api.Json
import Context exposing (Context)
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import RouteTitle
import Ui exposing (Effect(..))


type alias Model =
    { rows : Remote (List GradebookRow)
    , table : Table.State Int
    }


type Msg
    = Got (Result Api.Failure (List GradebookRow))
    | TableMsg Table.Msg
    | Retry


init : Context -> ( Model, Cmd Msg )
init context =
    ( { rows = Remote.Loading, table = Table.init "gradebooks-table" }, load context )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/gradebooks?pageSize=100" (Api.Json.listDecoder Data.rowDecoder) Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( rows, effect ) =
                    Ui.settle model.rows result
            in
            ( { model | rows = rows }, Cmd.none, effect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        Retry ->
            ( { model | rows = Remote.refresh model.rows }, load context, NoEffect )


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
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.Gradebooks
            , subtitle = text locale "Undervisningsgruppene i denne terminen" "The sections of this term"
            , back = Nothing
            , actions = []
            , badges = []
            }
        , Table.view TableMsg
            [ Table.ariaLabel (text locale "Karakterbøker" "Gradebooks")
            , Table.settings settings
            , Table.columns (columns context)
            , Table.rowId Ids.int .id
            , Table.remote model.rows
            , Table.onRetry Retry
            , Table.emptyState [ EmptyState.title (text locale "Ingen undervisningsgrupper denne terminen." "No sections this term.") ]
            ]
            model.table
        ]


columns : Context -> List (Table.Column GradebookRow Msg)
columns context =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        canSetup =
            Context.can context "gradebook.write"
    in
    [ Table.text (Table.columnId "name")
        (tx "Undervisningsgruppe" "Section")
        .name
        [ Table.minWidth 170
        , Table.cell (\r -> ListKit.link settings (Route.Gradebook r.id) r.name)
        ]
    , Table.text (Table.columnId "teachers") (tx "Lærere" "Teachers") .teachers [ Table.minWidth 160 ]
    , Table.text (Table.columnId "students") (tx "Elever" "Students") (.students >> String.fromInt) [ Table.width 90 ]
    , Table.text (Table.columnId "assessments")
        (tx "Vurderinger" "Assessments")
        (\r -> String.fromInt r.graded ++ " / " ++ String.fromInt r.assessments)
        [ Table.minWidth 200
        , Table.cell
            (\r ->
                if r.categories == 0 then
                    if canSetup then
                        ListKit.link settings (Route.GradebookSetup r.id) (tx "Sett opp kategorier først" "Set up categories first")

                    else
                        Html.text (tx "Kategorier mangler" "No categories yet")

                else
                    Progress.view
                        [ Progress.outOf r.graded r.assessments
                        , Progress.ariaLabel (r.name ++ ": " ++ String.fromInt r.graded ++ " / " ++ String.fromInt r.assessments)
                        , Progress.showValue
                        , Progress.settings settings
                        ]
            )
        ]
    , Table.text (Table.columnId "average")
        (tx "Snitt" "Average")
        (\r -> r.classAverageBp |> Maybe.map (\bp -> Format.decimal locale 1 (toFloat ((bp + 5) // 10) / 10) ++ " %") |> Maybe.withDefault "")
        [ Table.width 110 ]
    , Table.text (Table.columnId "status")
        (tx "Status" "Status")
        (.gradeStatus >> statusName locale)
        [ Table.width 140
        , Table.cell (\r -> Badge.view [ Badge.tone (statusTone r.gradeStatus), Badge.settings settings ] (statusName locale r.gradeStatus))
        ]
    ]


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "submitted" ->
            text locale "Levert" "Submitted"

        "returned" ->
            text locale "Returnert" "Returned"

        "approved" ->
            text locale "Godkjent" "Approved"

        _ ->
            text locale "Åpen" "Open"


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "approved" ->
            Theme.Success

        "submitted" ->
            Theme.Info

        "returned" ->
            Theme.Warning

        _ ->
            Theme.Neutral
