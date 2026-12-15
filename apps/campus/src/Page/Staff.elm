module Page.Staff exposing (Model, Msg, enter, init, update, view)

{-| Screen 7, the list: every member of staff with the department, searchable by name or number and
sortable by name, number, department or kind. The query is kept in the address.
-}

import Api
import Api.Catalogue exposing (StaffRow)
import Context exposing (Context)
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int StaffRow
    , asked : Bool
    }


type Msg
    = ListMsg (ServerList.Msg StaffRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer StaffRow))


init : Model
init =
    { list = (ServerList.init "staff" []).state, asked = False }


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


follow : Context -> Model -> ServerList.Step Int StaffRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "staff"
                , route = Route.StaffList
                , params = []
                , decoder = Api.Catalogue.staffRowDecoder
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
        "teacher" ->
            text locale "Lærer" "Teacher"

        _ ->
            text locale "Kontor" "Office"


columns : Settings.Settings -> Locale -> List (Table.Column StaffRow Msg)
columns settings locale =
    let
        fullName s =
            s.lastName ++ ", " ++ s.firstName
    in
    [ Table.text (Table.columnId "name") (text locale "Navn" "Name") fullName [ Table.minWidth 220, Table.cell (\s -> ListKit.link settings (Route.StaffDetail s.id) (fullName s)) ]
    , Table.text (Table.columnId "number") (text locale "Nummer" "Number") .number [ Table.width 120 ]
    , Table.text (Table.columnId "department") (text locale "Avdeling" "Department") .department [ Table.minWidth 160 ]
    , Table.text (Table.columnId "kind") (text locale "Rolle" "Role") (\s -> kindName locale s.kind) [ Table.width 110 ]
    , Table.int (Table.columnId "load") (text locale "Maks timer" "Max lessons") .maxWeeklyLessons [ Table.alignRight, Table.width 120, Table.unsortable ]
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
        { title = text locale "Ansatte" "Staff"
        , intro = text locale "Lærere og kontoransatte. Søk og åpne en ansatt." "Teachers and office staff. Search and open a person."
        , actions = []
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (text locale "Ansatteliste" "Staff list")
            , Table.settings settings
            , Table.columns (columns settings locale)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (text locale "Søk etter navn eller nummer" "Search by name or number")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "name", "number", "department", "kind" ])
            , Table.emptyState [ EmptyState.title (text locale "Ingen ansatte funnet" "No staff found") ]
            ]
            model.list
        )
