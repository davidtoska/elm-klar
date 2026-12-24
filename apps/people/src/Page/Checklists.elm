module Page.Checklists exposing (Model, Msg, init, refresh, update, view)

{-| Onboarding and offboarding (screen 22): two tabs, one line per running checklist with
the person, the start or last day, the stage the run is in, its progress, the tasks that
are overdue and who has the next one. A line opens the run (screen 23). The tab is in the
address (`?kind=offboarding`).
-}

import Api exposing (Failure)
import Api.Checklist as Checklist exposing (RunRow)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Route
import Ui
import Ui.Checklist as Texts


type alias Model =
    { runs : Remote (Api.Page RunRow)
    , tabs : Tabs.State String
    }


type Msg
    = Got (Result Failure (Api.Page RunRow))
    | TabsMsg (Tabs.Msg String)
    | Retry


init : Context -> String -> ( Model, Cmd Msg )
init ctx query =
    let
        kind =
            if String.contains "kind=offboarding" query then
                "offboarding"

            else
                "onboarding"
    in
    ( { runs = Remote.Loading, tabs = Tabs.init "checklists-tabs" kind }, load ctx )


load : Context -> Cmd Msg
load ctx =
    Api.get (Ui.lang ctx) "/api/checklists?status=running&pageSize=200&sort=anchorDate&dir=asc" Checklist.rowsDecoder Got


{-| The ticker saw a change: the list asks again and keeps its lines meanwhile.
-}
refresh : Context -> Model -> ( Model, Cmd Msg )
refresh ctx model =
    ( { model | runs = Remote.refresh model.runs }, load ctx )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got result ->
            ( { model | runs = Ui.settle model.runs result }, Cmd.none, onlyIf (Ui.expired result) SessionEnded )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }
            , Cmd.map TabsMsg cmd
            , if Tabs.active tabs /= Tabs.active model.tabs then
                [ ReplaceQuery ("kind=" ++ Tabs.active tabs) ]

              else
                []
            )

        Retry ->
            ( { model | runs = Remote.refresh model.runs }, load ctx, [] )


onlyIf : Bool -> a -> List a
onlyIf condition value =
    if condition then
        [ value ]

    else
        []


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        rows kind =
            Remote.toMaybe model.runs
                |> Maybe.map (.items >> List.filter (\r -> r.kind == kind))
                |> Maybe.withDefault []

        tab kind label =
            Tabs.tab kind label
                |> Tabs.withCount (List.length (rows kind))
                |> Tabs.withPanel (\() -> panel ctx model kind)
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view [ PageHeader.title (t "Opplæring og avslutning" "Onboarding and offboarding") ]
        , Tabs.view TabsMsg
            [ Tabs.ariaLabel (t "Sjekklister" "Checklists")
            , Tabs.tabs [ tab "onboarding" (t "Opplæring" "Onboarding"), tab "offboarding" (t "Avslutning" "Offboarding") ]
            , Tabs.settings ctx.settings
            ]
            model.tabs
        ]


panel : Context -> Model -> String -> Html Msg
panel ctx model kind =
    let
        t =
            Ui.pick ctx
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.block ctx
            Retry
            ("checklists-" ++ kind)
            model.runs
            (\page ->
                case List.filter (\r -> r.kind == kind) page.items of
                    [] ->
                        [ EmptyState.view
                            [ EmptyState.icon Icon.check
                            , EmptyState.title (t "Ingen aktive sjekklister" "No running checklists")
                            , EmptyState.description (t "En sjekkliste starter når en person ansettes eller sies opp." "A checklist starts when a person is hired or leaves.")
                            , EmptyState.settings ctx.settings
                            ]
                        ]

                    list ->
                        [ ListItem.list [ ListItem.ariaLabel (Texts.kindLabel ctx kind), ListItem.listId ("checklist-list-" ++ kind) ] (List.map (line ctx) list) ]
            )
        )


line : Context -> RunRow -> Html Msg
line ctx row =
    let
        t =
            Ui.pick ctx

        dateLabel =
            if row.kind == "offboarding" then
                t "Siste dag " "Last day "

            else
                t "Første dag " "First day "

        next =
            if row.nextOwner == "" then
                ""

            else
                " · " ++ t "Neste: " "Next: " ++ Texts.ownerLabel ctx row.nextOwner
    in
    ListItem.view
        [ ListItem.avatar row.employeeName
        , ListItem.href (Route.href (Route.Checklist row.id))
        , ListItem.id ("checklist-" ++ String.fromInt row.id)
        , ListItem.secondary (dateLabel ++ Ui.day ctx row.anchorDate ++ " · " ++ Texts.stageOf ctx row ++ next)
        , ListItem.trailing
            ([ Progress.view
                [ Progress.outOf row.done row.total
                , Progress.ariaLabel (t "Fremdrift " "Progress " ++ String.fromInt row.done ++ "/" ++ String.fromInt row.total)
                , Progress.settings ctx.settings
                ]
             ]
                ++ (if row.overdue > 0 then
                        [ Badge.status Theme.Danger (String.fromInt row.overdue ++ t " forfalt" " overdue") ]

                    else
                        []
                   )
            )
        ]
        row.employeeName
