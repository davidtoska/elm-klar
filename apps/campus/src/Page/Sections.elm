module Page.Sections exposing (Model, Msg, enter, init, update, view)

{-| Screen 10, the sections of a term: a `ServerList` with a fill bar per section, the term
`Select` and a "full" filter. Term and filter live in the address (`/sections?term=4&full=true`).
-}

import Api
import Api.Sections exposing (SectionRow, Term)
import Context exposing (Context)
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Progress as Progress
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url
import Url.Builder


type alias Filters =
    { term : String, full : String }


type alias Model =
    { list : ServerList.State Int SectionRow
    , asked : Maybe Filters
    , filters : Filters
    , terms : List Term
    , termSelect : Select.State Int
    }


type Msg
    = ListMsg (ServerList.Msg SectionRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer SectionRow))
    | GotTerms (Result Api.Failure (List Term))
    | TermMsg (Select.Msg Int)
    | FullChosen String


init : Model
init =
    { list = (ServerList.init "sections" []).state
    , asked = Nothing
    , filters = { term = "", full = "" }
    , terms = []
    , termSelect = Select.init "section-term"
    }


params : Filters -> List ( String, String )
params f =
    List.filter (\( _, v ) -> v /= "") [ ( "term", f.term ), ( "full", f.full ) ]


fromQuery : String -> Filters
fromQuery query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Url.percentDecode value |> Maybe.map (Tuple.pair name)

                            _ ->
                                Nothing
                    )

        get name =
            pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""
    in
    { term = String.toInt (get "term") |> Maybe.map String.fromInt |> Maybe.withDefault ""
    , full =
        if List.member (get "full") [ "true", "false" ] then
            get "full"

        else
            ""
    }


enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        wanted =
            fromQuery query

        synced =
            { model | filters = wanted, termSelect = Select.setValue (String.toInt wanted.term) model.termSelect }

        step =
            ServerList.fromQueryString query model.list

        ( next, cmd, effect ) =
            if List.isEmpty step.requests && model.asked /= Just wanted then
                follow context synced (ServerList.refresh model.list)

            else
                follow context synced step
    in
    ( next
    , Cmd.batch
        [ cmd
        , if List.isEmpty model.terms then
            Ui.get context.settings "/api/terms" Api.Sections.termsDecoder GotTerms

          else
            Cmd.none
        ]
    , effect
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

        GotTerms (Ok terms) ->
            ( { model | terms = terms }, Cmd.none, NoEffect )

        GotTerms (Err failure) ->
            ( model
            , Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )

        TermMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.termSelect

                term =
                    Select.value select |> Maybe.map String.fromInt |> Maybe.withDefault ""

                filters =
                    model.filters

                moved =
                    { model | termSelect = select, filters = { filters | term = term } }
            in
            if moved.filters /= model.filters then
                let
                    ( next, _, effect ) =
                        toAddress moved
                in
                ( next, Cmd.map TermMsg cmd, effect )

            else
                ( moved, Cmd.map TermMsg cmd, NoEffect )

        FullChosen full ->
            let
                filters =
                    model.filters
            in
            toAddress { model | filters = { filters | full = full } }


toAddress : Model -> ( Model, Cmd Msg, Effect )
toAddress wanted =
    ( wanted
    , Cmd.none
    , GoTo (Route.href Route.Sections ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (params wanted.filters)))
    )


follow : Context -> Model -> ServerList.Step Int SectionRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "sections"
                , route = Route.Sections
                , params = params model.filters
                , decoder = Api.Sections.sectionRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model
        | list = state
        , asked =
            if List.isEmpty step.requests then
                model.asked

            else
                Just model.filters
      }
    , cmd
    , effect
    )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| The fill of a section as a bar: full is shown in the warning tone.
-}
fillBar : Settings.Settings -> Locale -> { a | name : String, enrolled : Int, capacity : Int } -> Html msg
fillBar settings locale s =
    Progress.view
        [ Progress.outOf s.enrolled s.capacity
        , Progress.valueText (String.fromInt s.enrolled ++ " / " ++ String.fromInt s.capacity)
        , Progress.showValue
        , Progress.ariaLabel (text locale "Fylt: " "Filled: " ++ s.name)
        , Progress.size Theme.Small
        , Progress.tone
            (if s.enrolled >= s.capacity then
                Theme.Warning

             else
                Theme.Primary
            )
        , Progress.settings settings
        ]


columns : Settings.Settings -> Locale -> List (Table.Column SectionRow Msg)
columns settings locale =
    [ Table.text (Table.columnId "name") (text locale "Gruppe" "Section") .name [ Table.minWidth 200, Table.cell (\s -> ListKit.link settings (Route.SectionDetail s.id) s.name) ]
    , Table.text (Table.columnId "course") (text locale "Fag" "Course") .courseCode [ Table.width 110 ]
    , Table.text (Table.columnId "block") (text locale "Blokk" "Block") .block [ Table.width 90 ]
    , Table.custom (Table.columnId "fill") (text locale "Fylt" "Filled") (fillBar settings locale) [ Table.minWidth 180 ]
    , Table.int (Table.columnId "waitlist") (text locale "Venter" "Waiting") .waiting [ Table.alignRight, Table.width 100 ]
    , Table.text (Table.columnId "room") (text locale "Rom" "Room") .room [ Table.width 100, Table.unsortable ]
    , Table.text (Table.columnId "teachers") (text locale "Lærere" "Teachers") .teachers [ Table.minWidth 180, Table.unsortable ]
    ]


termName : Locale -> Term -> String
termName locale t =
    case t.status of
        "open" ->
            t.name ++ text locale " (åpen for påmelding)" " (open for enrolment)"

        "grading" ->
            t.name ++ text locale " (karaktersetting)" " (grading)"

        _ ->
            t.name


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame
        { title = text locale "Undervisningsgrupper" "Sections"
        , intro = text locale "Gruppene i en termin med plasser og venteliste. Velg termin og åpne en gruppe." "The sections of a term with their places and waiting lists. Choose a term and open a section."
        , actions = []
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ Select.view TermMsg
                    [ Select.label (text locale "Termin" "Term")
                    , Select.options (List.map (\t -> Select.option t.id (termName locale t)) (List.reverse model.terms))
                    , Select.placeholder (text locale "Denne terminen" "This term")
                    , Select.clearable
                    , Select.settings settings
                    ]
                    model.termSelect
                , SegmentedControl.view
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label (text locale "Plasser" "Places")
                    , SegmentedControl.id "section-full"
                    , SegmentedControl.options
                        [ SegmentedControl.option "" (text locale "Alle" "All")
                        , SegmentedControl.option "true" (text locale "Fulle" "Full")
                        , SegmentedControl.option "false" (text locale "Ledige" "With places")
                        ]
                    , SegmentedControl.selected model.filters.full
                    , SegmentedControl.onChange FullChosen
                    ]
                ]
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (text locale "Gruppeliste" "Section list")
                , Table.settings settings
                , Table.columns (columns settings locale)
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (text locale "Søk etter gruppe eller fagkode" "Search by section or course code")
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.sortableColumns (List.map Table.columnId [ "name", "course", "block", "fill", "waitlist" ])
                , Table.emptyState [ EmptyState.title (text locale "Ingen grupper funnet" "No sections found") ]
                ]
                model.list
            ]
        )
