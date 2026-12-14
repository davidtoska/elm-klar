module Page.Students exposing (Model, Msg, enter, init, update, view)

{-| The students: a `ServerList` and three filters (year level, group, status), all kept in the
address (`/students?yearLevel=10&status=active&page=2`). Nothing is asked until `enter`: the
page is made before sign-in.
-}

import Api
import Api.People exposing (Group, StudentRow)
import Context exposing (Context)
import Copy
import Copy.People as People
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url
import Url.Builder


type alias Model =
    { list : ServerList.State Int StudentRow
    , filters : Filters
    , groups : List Group
    , groupSelect : Select.State Int
    }


type alias Filters =
    { year : String
    , group : String
    , status : String
    }


noFilters : Filters
noFilters =
    { year = "", group = "", status = "" }


type Msg
    = ListMsg (ServerList.Msg StudentRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer StudentRow))
    | GotGroups (Result Api.Failure (List Group))
    | YearChosen String
    | StatusChosen String
    | GroupMsg (Select.Msg Int)
    | ClearFilters


init : Model
init =
    { list = (ServerList.init "students" []).state
    , filters = noFilters
    , groups = []
    , groupSelect = Select.init "student-group"
    }


{-| The route was entered, or its address changed: put the filters and the list where the
address says. A changed filter asks again even when the list's own query is the same.
-}
enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        wanted =
            filtersFromQuery query

        synced =
            { model
                | filters = wanted
                , groupSelect = Select.setValue (String.toInt wanted.group) model.groupSelect
            }

        step =
            ServerList.fromQueryString query model.list

        ( next, cmd, effect ) =
            if List.isEmpty step.requests && wanted /= model.filters then
                follow context synced (ServerList.refresh model.list)

            else
                follow context synced step
    in
    ( next
    , Cmd.batch [ cmd, Ui.get context.settings "/api/groups" Api.People.groupsDecoder GotGroups ]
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

        GotGroups (Ok groups) ->
            ( { model | groups = groups }, Cmd.none, NoEffect )

        GotGroups (Err failure) ->
            ( model
            , Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )

        YearChosen year ->
            toAddress { model | filters = setYear year model.filters }

        StatusChosen status ->
            toAddress { model | filters = setStatus status model.filters }

        GroupMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.groupSelect

                group =
                    Select.value select |> Maybe.map String.fromInt |> Maybe.withDefault ""

                moved =
                    { model | groupSelect = select, filters = setGroup group model.filters }
            in
            if moved.filters /= model.filters then
                let
                    ( next, _, effect ) =
                        toAddress moved
                in
                ( next, Cmd.map GroupMsg cmd, effect )

            else
                ( moved, Cmd.map GroupMsg cmd, NoEffect )

        ClearFilters ->
            toAddress { model | filters = noFilters, groupSelect = Select.clear model.groupSelect }


setYear : String -> Filters -> Filters
setYear year filters =
    { filters | year = year }


setStatus : String -> Filters -> Filters
setStatus status filters =
    { filters | status = status }


setGroup : String -> Filters -> Filters
setGroup group filters =
    { filters | group = group }


{-| A changed filter goes to the address; `enter` then asks the server (page 1) when the address
differs from what the list was asked with, so the address and the list cannot drift.
-}
toAddress : Model -> ( Model, Cmd Msg, Effect )
toAddress wanted =
    ( wanted
    , Cmd.none
    , GoTo (Route.href Route.Students ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (params wanted.filters)))
    )


params : Filters -> List ( String, String )
params f =
    List.filter (\( _, value ) -> value /= "")
        [ ( "yearLevel", f.year )
        , ( "group", f.group )
        , ( "status", f.status )
        ]


filtersFromQuery : String -> Filters
filtersFromQuery query =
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

        known allowed value =
            if List.member value allowed then
                value

            else
                ""

        whole value =
            String.toInt value |> Maybe.map String.fromInt |> Maybe.withDefault ""
    in
    { year = known years (get "yearLevel")
    , group = whole (get "group")
    , status = known [ "active", "leave", "graduated", "withdrawn" ] (get "status")
    }


years : List String
years =
    [ "8", "9", "10", "11", "12", "13" ]


follow : Context -> Model -> ServerList.Step Int StudentRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "students"
                , route = Route.Students
                , params = params model.filters
                , decoder = Api.People.studentRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state }, cmd, effect )


columns : Settings.Settings -> Locale -> List (Table.Column StudentRow Msg)
columns settings locale =
    [ Table.text (Table.columnId "number") (People.number locale) .number [ Table.width 130, Table.cell (\s -> ListKit.link settings (Route.StudentDetail s.id) s.number) ]
    , Table.text (Table.columnId "name") (People.name locale) (\s -> s.lastName ++ ", " ++ s.firstName) [ Table.minWidth 220 ]
    , Table.int (Table.columnId "yearLevel") (People.yearLabel locale) .yearLevel [ Table.alignRight, Table.width 100 ]
    , Table.text (Table.columnId "group") (People.groupLabel locale) .group [ Table.width 100 ]
    , Table.badge (Table.columnId "status") (People.filterStatus locale) (\s -> ( Ui.statusTone s.status, Copy.statusName locale s.status )) []
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        f =
            model.filters
    in
    ListKit.frame
        { title = Copy.students locale
        , intro = People.studentsIntro locale
        , actions =
            if Context.can context "student.write" then
                [ Button.view
                    [ Button.primary
                    , Button.icon Icon.plus
                    , Button.href (Link.internal (Route.href Route.StudentNew))
                    , Button.id "student-new"
                    , Button.settings settings
                    ]
                    (Locale.pick locale { nb = "Ny elev", en = "New student" })
                ]

            else
                []
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ SegmentedControl.view
                    [ SegmentedControl.label (People.filterYear locale)
                    , SegmentedControl.id "student-year"
                    , SegmentedControl.options
                        (SegmentedControl.option "" (People.allYears locale)
                            :: List.map (\y -> SegmentedControl.option y y) years
                        )
                    , SegmentedControl.selected f.year
                    , SegmentedControl.onChange YearChosen
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.label (People.filterStatus locale)
                    , SegmentedControl.id "student-status"
                    , SegmentedControl.options
                        (SegmentedControl.option "" (People.allYears locale)
                            :: List.map (\s -> SegmentedControl.option s (Copy.statusName locale s)) [ "active", "leave", "graduated", "withdrawn" ]
                        )
                    , SegmentedControl.selected f.status
                    , SegmentedControl.onChange StatusChosen
                    ]
                , Select.view GroupMsg
                    [ Select.label (People.filterGroup locale)
                    , Select.options (List.map (\g -> Select.option g.id g.name) model.groups)
                    , Select.clearable
                    , Select.settings settings
                    ]
                    model.groupSelect
                , if f /= noFilters then
                    Button.view [ Button.secondary, Button.small, Button.id "student-clear", Button.onClick ClearFilters, Button.settings settings ] (Copy.clearFilters locale)

                  else
                    Html.text ""
                ]
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (People.studentsLabel locale)
                , Table.settings settings
                , Table.columns (columns settings locale)
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (People.search locale)
                , Table.pageSizes [ 25, 50, 100 ]
                ]
                model.list
            ]
        )
