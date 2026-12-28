module Page.Reviews exposing (Model, Msg, init, overlays, update, view)

{-| Reviews (screen 18): my forms with the results shared with me, the forms I must
write, my goals, and with `reviews.manage` the cycles as cards with phase and completion.
-}

import Api
import Api.Review as Review exposing (Cycle, Mine, MyForm)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.CardList as CardList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Page.Goals as Goals
import Route
import Ui
import Ui.Review as Texts


type alias Model =
    { mine : Remote Mine
    , cycles : Remote (List Cycle)
    , tabs : Tabs.State String
    , mineTable : Table.State Int
    , writeTable : Table.State Int
    , goals : Goals.Model
    }


type Msg
    = GotMine (Result Remote.Problem Mine)
    | GotCycles (Result Remote.Problem (List Cycle))
    | TabsMsg (Tabs.Msg String)
    | MineTable Table.Msg
    | WriteTable Table.Msg
    | OpenForm MyForm
    | GoalsMsg Goals.Msg
    | Retry


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        ( goals, goalsCmd ) =
            Goals.load ctx (Goals.init ctx ctx.user.employeeId)
    in
    ( { mine = Remote.Loading
      , cycles =
            if ctx.can "reviews.manage" then
                Remote.Loading

            else
                Remote.NotAsked
      , tabs = Tabs.init "reviews-tabs" "mine"
      , mineTable = Table.init "reviews-mine" |> Table.setPageSize 10
      , writeTable = Table.init "reviews-write" |> Table.setPageSize 10
      , goals = goals
      }
    , Cmd.batch [ load ctx, Cmd.map GoalsMsg goalsCmd ]
    )


load : Context -> Cmd Msg
load ctx =
    Cmd.batch
        [ Api.get (Ui.lang ctx) "/api/reviews/mine" Review.mineDecoder GotMine
        , if ctx.can "reviews.manage" then
            Api.get (Ui.lang ctx) "/api/review-cycles" Review.cyclesDecoder GotCycles

          else
            Cmd.none
        ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotMine result ->
            ( { model | mine = Remote.settle model.mine result }, Cmd.none, ended result )

        GotCycles result ->
            ( { model | cycles = Remote.settle model.cycles result }, Cmd.none, ended result )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, [] )

        MineTable inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.mineTable
            in
            ( { model | mineTable = table }, Cmd.map MineTable cmd, [] )

        WriteTable inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.writeTable
            in
            ( { model | writeTable = table }, Cmd.map WriteTable cmd, [] )

        GoalsMsg inner ->
            let
                ( goals, cmd, over ) =
                    Goals.update ctx inner model.goals
            in
            ( { model | goals = goals }
            , Cmd.map GoalsMsg cmd
            , if over then
                [ SessionEnded ]

              else
                []
            )

        OpenForm form ->
            ( model, Cmd.none, [ Go (Route.ReviewForm form.id) ] )

        Retry ->
            ( { model | mine = Remote.refresh model.mine, cycles = Remote.refresh model.cycles }, load ctx, [] )


ended : Result Remote.Problem a -> List Out
ended result =
    if Ui.expired result then
        [ SessionEnded ]

    else
        []


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    List.map (Overlay.map GoalsMsg) (Goals.overlays ctx model.goals)


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        forWrite =
            Remote.toMaybe model.mine |> Maybe.map .toWrite |> Maybe.withDefault []

        cyclesTab =
            if ctx.can "reviews.manage" then
                [ Tabs.tab "cycles" (t "Sykluser" "Cycles") |> Tabs.withPanel (\() -> cyclesPanel ctx model) ]

            else
                []
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            ([ PageHeader.title (t "Vurderinger" "Reviews") ]
                ++ (if ctx.can "reviews.manage" then
                        [ PageHeader.actions
                            [ Button.view [ Button.primary, Button.id "new-cycle", Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.ReviewCycleNew)), Button.settings ctx.settings ] (t "Ny syklus" "New cycle") ]
                        ]

                    else
                        []
                   )
            )
        , Tabs.view TabsMsg
            [ Tabs.ariaLabel (t "Vurderinger" "Reviews")
            , Tabs.tabs
                ([ Tabs.tab "mine" (t "Mine skjemaer" "My forms") |> Tabs.withPanel (\() -> minePanel ctx model)
                 , Tabs.tab "write" (t "Skjemaer jeg skriver" "Forms I write")
                    |> Tabs.withCount (List.length forWrite)
                    |> Tabs.withPanel (\() -> writePanel ctx model)
                 , Tabs.tab "goals" (t "Mine mål" "My goals") |> Tabs.withPanel (\() -> Html.map GoalsMsg (Goals.view ctx model.goals))
                 ]
                    ++ cyclesTab
                )
            , Tabs.settings ctx.settings
            ]
            model.tabs
        ]


formsTable : Context -> (Table.Msg -> Msg) -> String -> Bool -> Table.State Int -> Remote (List MyForm) -> Html Msg
formsTable ctx toMsg label showPerson state rows =
    let
        t =
            Ui.pick ctx
    in
    Table.view toMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel (\r -> r.cycleName ++ " " ++ r.employeeName)
        , Table.remote rows
        , Table.columns
            ([ Table.text (Table.columnId "cycle") (t "Syklus" "Cycle") .cycleName [ Table.minWidth 160 ] ]
                ++ (if showPerson then
                        [ Table.text (Table.columnId "person") (t "Person" "Person") .employeeName [ Table.minWidth 160 ] ]

                    else
                        []
                   )
                ++ [ Table.text (Table.columnId "kind") (t "Type" "Type") (.kind >> Texts.kindLabel ctx) []
                   , Table.text (Table.columnId "due") (t "Frist" "Due") .due [ Table.cell (\r -> Html.text (Ui.day ctx r.due)), Table.width 120 ]
                   , Table.status (Table.columnId "status") (t "Status" "Status") (\r -> ( Texts.formTone r.status, Texts.formStatus ctx r.status )) []
                   , Table.status (Table.columnId "phase") (t "Fase" "Phase") (\r -> ( Texts.phaseTone r.cycleStatus, Texts.phaseLabel ctx r.cycleStatus )) []
                   ]
            )
        , Table.onRowClick OpenForm
        , Table.pageSizes [ 10, 25 ]
        , Table.settings ctx.settings
        , Table.onRetry Retry
        , Table.ariaLabel label
        , Table.emptyState [ EmptyState.title (t "Ingen skjemaer" "No forms") ]
        ]
        state


minePanel : Context -> Model -> Html Msg
minePanel ctx model =
    let
        t =
            Ui.pick ctx

        results =
            Remote.toMaybe model.mine |> Maybe.map .results |> Maybe.withDefault []
    in
    Layout.stack [ Layout.gap 4 ]
        (List.map
            (\r ->
                Text.muted
                    (r.cycleName
                        ++ ": "
                        ++ t "sluttvurdering " "final rating "
                        ++ String.fromInt r.final
                        ++ " / 5"
                        ++ (if r.acknowledged then
                                t " · bekreftet" " · acknowledged"

                            else
                                ""
                           )
                    )
            )
            results
            ++ [ formsTable ctx MineTable (t "Mine skjemaer" "My forms") False model.mineTable (Remote.map .mine model.mine) ]
        )


writePanel : Context -> Model -> Html Msg
writePanel ctx model =
    let
        waiting =
            Remote.toMaybe model.mine |> Maybe.map .toWrite |> Maybe.withDefault [] |> List.any (\r -> r.cycleStatus == "self")
    in
    Layout.stack [ Layout.gap 4 ]
        [ if waiting then
            Text.muted (Ui.pick ctx "Skjemaer i fasen Egenvurdering kan skrives når egenvurderingene er ferdige." "Forms in the phase Self review can be written when the self reviews are done.")

          else
            Html.text ""
        , formsTable ctx WriteTable (Ui.pick ctx "Skjemaer jeg skriver" "Forms I write") True model.writeTable (Remote.map .toWrite model.mine)
        ]


cyclesPanel : Context -> Model -> Html Msg
cyclesPanel ctx model =
    let
        t =
            Ui.pick ctx
    in
    CardList.view
        [ CardList.id "review-cycles"
        , CardList.href (\c -> Link.internal (Route.href (Route.ReviewCycle c.id)))
        , CardList.onRetry Retry
        , CardList.settings ctx.settings
        ]
        { label = t "Vurderingssykluser" "Review cycles"
        , items = model.cycles
        , ids = Ids.int
        , id = .id
        , title = .name
        , fields =
            [ CardList.field (t "Fase" "Phase") (\c -> Badge.status (Texts.phaseTone c.status) (Texts.phaseLabel ctx c.status))
            , CardList.field (t "Periode" "Period") (\c -> Html.text (Ui.day ctx c.periodFrom ++ " - " ++ Ui.day ctx c.periodTo))
            , CardList.field (t "Levert" "Submitted")
                (\c ->
                    Progress.view
                        [ Progress.outOf c.formsSubmitted c.formsTotal
                        , Progress.ariaLabel (t "Levert " "Submitted " ++ String.fromInt c.formsSubmitted ++ "/" ++ String.fromInt c.formsTotal)
                        , Progress.settings ctx.settings
                        ]
                )
            ]
        }
