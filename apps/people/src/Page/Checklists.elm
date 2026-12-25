module Page.Checklists exposing (Model, Msg, init, refresh, update, view)

{-| Onboarding and offboarding (screen 22): two tabs over one `ServerList` of the running
checklists, with the person, the first or last day, the stage the run is in, its progress,
the tasks that are overdue and who has the next one. The person's name opens the run
(screen 23). The tab, the search, the sort and the page are in the address
(`?kind=offboarding&search=lunde`).

The number on a tab is every running checklist of its kind, whatever the list below is
searched for.

-}

import Api exposing (Failure)
import Api.Checklist as Checklist exposing (RunRow)
import Context exposing (Context, Out(..))
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Klar.Badge as Badge
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Route
import Ui
import Ui.Checklist as Texts


type alias Model =
    { list : ServerList.State Int RunRow
    , counts : Dict String Int
    , tabs : Tabs.State String
    }


type Msg
    = ListMsg (ServerList.Msg RunRow)
    | Answered ServerList.Request (Result Failure (ServerList.Answer RunRow))
    | Counted String (Result Failure Int)
    | TabsMsg (Tabs.Msg String)


kinds : List String
kinds =
    [ "onboarding", "offboarding" ]


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        step =
            (ServerList.init "checklists" []).state
                |> ServerList.setParamNames [ "kind" ]
                |> ServerList.setDefaultSort [ ( Table.columnId "anchorDate", Table.Ascending ) ]
                |> .state
                |> ServerList.fromQueryString query

        ( model, cmd, outs ) =
            follow ctx { list = step.state, counts = Dict.empty, tabs = Tabs.init "checklists-tabs" (kindOf step.state) } step
    in
    ( model, Cmd.batch [ cmd, count ctx ], outs )


{-| The kind the list is of. An address without one, or with a word we do not know, is the
first tab.
-}
kindOf : ServerList.State Int RunRow -> String
kindOf list =
    if List.member ( "kind", "offboarding" ) (ServerList.params list) then
        "offboarding"

    else
        "onboarding"


{-| The ticker saw a change: the list asks again and keeps its rows meanwhile.
-}
refresh : Context -> Model -> ( Model, Cmd Msg )
refresh ctx model =
    let
        ( next, cmd, _ ) =
            follow ctx model (ServerList.refresh model.list)
    in
    ( next, Cmd.batch [ cmd, count ctx ] )


follow : Context -> Model -> ServerList.Step Int RunRow -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx (kindOf step.state)) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ ReplaceQuery (ServerList.toQueryString step.state) ]
    )


fetch : Context -> String -> ServerList.Request -> Cmd Msg
fetch ctx kind request =
    Api.get (Ui.lang ctx)
        (Api.listUrl "checklists" [ ( "status", "running" ), ( "kind", kind ) ] { request | params = [] })
        (D.map (\page -> { rows = page.items, total = Just page.total }) Checklist.rowsDecoder)
        (Answered request)


{-| How many run of each kind, for the tabs: the total of the smallest page.
-}
count : Context -> Cmd Msg
count ctx =
    kinds
        |> List.map (\kind -> Api.get (Ui.lang ctx) ("/api/checklists?status=running&pageSize=1&kind=" ++ kind) (D.field "total" D.int) (Counted kind))
        |> Cmd.batch


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Answered request result ->
            if Ui.expired result then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Result.mapError Api.toProblem result)) model.list)

        Counted kind (Ok total) ->
            ( { model | counts = Dict.insert kind total model.counts }, Cmd.none, [] )

        Counted _ (Err _) ->
            -- the list says what is wrong; a tab without its number is still a tab
            ( model, Cmd.none, [] )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                ( next, listCmd, outs ) =
                    follow ctx { model | tabs = tabs } (ServerList.setParams (kindParams (Tabs.active tabs)) model.list)
            in
            ( next, Cmd.batch [ Cmd.map TabsMsg cmd, listCmd ], outs )


kindParams : String -> List ( String, String )
kindParams kind =
    if kind == "offboarding" then
        [ ( "kind", kind ) ]

    else
        []


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        tab kind =
            Tabs.tab kind (Texts.kindLabel ctx kind)
                |> (Dict.get kind model.counts |> Maybe.map Tabs.withCount |> Maybe.withDefault identity)
                |> Tabs.withPanel (\() -> table ctx model kind)
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view [ PageHeader.title (t "Opplæring og avslutning" "Onboarding and offboarding") ]
        , Tabs.view TabsMsg
            [ Tabs.ariaLabel (t "Sjekklister" "Checklists")
            , Tabs.tabs (List.map tab kinds)
            , Tabs.settings ctx.settings
            ]
            model.tabs
        ]


table : Context -> Model -> String -> Html Msg
table ctx model kind =
    let
        t =
            Ui.pick ctx

        next row =
            if row.nextOwner == "" then
                "-"

            else
                Texts.ownerLabel ctx row.nextOwner ++ " · " ++ Ui.day ctx row.nextDue
    in
    ServerList.viewTable ListMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel .employeeName
        , Table.columns
            [ Table.link (Table.columnId "employee") (t "Person" "Person") { text = .employeeName, target = \r -> Link.internal (Route.href (Route.Checklist r.id)) } [ Table.minWidth 160 ]
            , Table.text (Table.columnId "anchorDate")
                (if kind == "offboarding" then
                    t "Siste dag" "Last day"

                 else
                    t "Første dag" "First day"
                )
                (.anchorDate >> Ui.day ctx)
                [ Table.width 130 ]
            , Table.text (Table.columnId "stage") (t "Fase" "Stage") (Texts.stageOf ctx) [ Table.minWidth 160, Table.unsortable ]
            , Table.text (Table.columnId "progress") (t "Fremdrift" "Progress") (\r -> String.fromInt r.done ++ "/" ++ String.fromInt r.total) [ Table.cell (progress ctx), Table.width 170 ]
            , Table.text (Table.columnId "overdue") (t "Forfalt" "Overdue") (.overdue >> String.fromInt) [ Table.cell (overdue ctx), Table.width 130 ]
            , Table.text (Table.columnId "nextDue") (t "Neste oppgave" "Next task") next [ Table.minWidth 180 ]
            ]
        , Table.searchable
        , Table.searchPlaceholder (t "Søk etter navn" "Search by name")
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.settings ctx.settings
        , Table.ariaLabel (Texts.kindLabel ctx kind)
        , Table.emptyState
            [ EmptyState.icon Icon.check
            , EmptyState.title (t "Ingen aktive sjekklister" "No running checklists")
            , EmptyState.description (t "En sjekkliste starter når en person ansettes eller sies opp." "A checklist starts when a person is hired or leaves.")
            ]
        ]
        model.list


progress : Context -> RunRow -> Html Msg
progress ctx row =
    Progress.view
        [ Progress.outOf row.done row.total
        , Progress.ariaLabel (Ui.pick ctx "Fremdrift " "Progress " ++ String.fromInt row.done ++ "/" ++ String.fromInt row.total)
        , Progress.settings ctx.settings
        ]


overdue : Context -> RunRow -> Html Msg
overdue ctx row =
    if row.overdue > 0 then
        Badge.status Theme.Danger (String.fromInt row.overdue ++ Ui.pick ctx " forfalt" " overdue")

    else
        Html.text "-"
