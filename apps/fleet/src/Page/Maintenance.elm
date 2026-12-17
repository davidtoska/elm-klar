module Page.Maintenance exposing (Model, Msg, failure, init, open, update, view)

{-| The maintenance screen (plan screen 23, the mechanic's landing page): a tile row (overdue,
due soon, vehicles in the workshop, work orders in progress; a click filters the table) and the
Due tab. The Work orders tab arrives with F27.
-}

import Api exposing (Failure)
import Api.Maintenance as Maintenance exposing (Plan, Tiles)
import Context exposing (Context)
import Copy.Maintenance as Words
import Copy.Vehicles as VehicleWords
import Html exposing (Html)
import Json.Decode as D
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Tabs as Tabs
import Ui


type Filter
    = All
    | OnlyOverdue
    | OnlyDueSoon


type Tab
    = Due


type alias Model =
    { tiles : Remote Tiles
    , plans : Remote (List Plan)
    , filter : Filter
    , tabs : Tabs.State Tab
    , table : Table.State Int
    }


type Msg
    = GotTiles (Result Failure Tiles)
    | GotPlans (Result Failure (List Plan))
    | Retry
    | Pick Filter
    | TabsMsg (Tabs.Msg Tab)
    | TableMsg Table.Msg


init : Model
init =
    { tiles = Remote.Loading
    , plans = Remote.Loading
    , filter = All
    , tabs = Tabs.init "maintenance-tabs" Due
    , table = Table.init "maintenance-due"
    }


open : ( Model, Cmd Msg )
open =
    ( init, load )


load : Cmd Msg
load =
    Cmd.batch
        [ Api.get "/api/maintenance/tiles" Maintenance.tilesDecoder GotTiles
        , Api.get "/api/maintenance/due" (D.list Maintenance.planDecoder) GotPlans
        ]


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotTiles (Err f) ->
            Just f

        GotPlans (Err f) ->
            Just f

        _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotTiles result ->
            ( { model | tiles = Remote.settle model.tiles (Result.mapError Api.failureProblem result) }, Cmd.none )

        GotPlans result ->
            ( { model | plans = Remote.settle model.plans (Result.mapError Api.failureProblem result) }, Cmd.none )

        Retry ->
            ( { model | tiles = Remote.Loading, plans = Remote.Loading }, load )

        Pick filter ->
            ( { model | filter = filter }, Cmd.none )

        TabsMsg inner ->
            Tabs.update inner model.tabs |> Tuple.mapBoth (\t -> { model | tabs = t }) (Cmd.map TabsMsg)

        TableMsg inner ->
            Table.update inner model.table |> Tuple.mapBoth (\t -> { model | table = t }) (Cmd.map TableMsg)


view : Context -> Model -> Html Msg
view ctx model =
    let
        word =
            Words.word ctx.locale

        -- the workshop and work order tiles have no table to filter until F27 brings the Work orders tab
        tile id label pick_ extra =
            Stat.view
                (List.filterMap identity
                    [ Just (Stat.label (word label))
                    , Just (Stat.id id)
                    , Just (Stat.settings ctx.settings)
                    , Just (Stat.onRetry Retry)
                    , Maybe.map Stat.onClick pick_
                    , Just (Stat.remote model.tiles extra)
                    ]
                )
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view [ PageHeader.title (word "title"), PageHeader.subtitle (word "subtitle") ]
        , Stat.row
            [ tile "tile-overdue" "overdue" (Just (Pick OnlyOverdue)) (\t -> [ Stat.int t.overdue ])
            , tile "tile-soon" "dueSoon" (Just (Pick OnlyDueSoon)) (\t -> [ Stat.int t.dueSoon ])
            , tile "tile-workshop" "inWorkshop" Nothing (\t -> [ Stat.int t.inWorkshop ])
            , tile "tile-progress" "inProgress" Nothing (\t -> [ Stat.int t.inProgress ])
            ]
        , if model.filter == All then
            Html.text ""

          else
            Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.secondary, Button.small, Button.id "maintenance-show-all", Button.onClick (Pick All), Button.settings ctx.settings ] (word "showAllPlans") ]
        , Tabs.view TabsMsg
            [ Tabs.ariaLabel (word "title")
            , Tabs.settings ctx.settings
            , Tabs.tabs [ Tabs.tab Due (word "tabDue") |> Tabs.withPanel (\() -> dueTable ctx model) ]
            ]
            model.tabs
        ]


dueTable : Context -> Model -> Html Msg
dueTable ctx model =
    let
        word =
            Words.word ctx.locale

        shown =
            Remote.map
                (List.filter
                    (\p ->
                        case model.filter of
                            All ->
                                True

                            OnlyOverdue ->
                                p.overdue

                            OnlyDueSoon ->
                                not p.overdue
                    )
                )
                model.plans

        date =
            Maybe.map (Ui.dateText ctx.settings) >> Maybe.withDefault ""

        reason p =
            VehicleWords.planKind ctx.locale p.kind
    in
    Table.view TableMsg
        [ Table.remote shown
        , Table.rowId Ids.int .id
        , Table.rowLabel (\p -> p.plate ++ " " ++ p.title)
        , Table.columns
            [ Table.text (Table.columnId "plate") (word "vehicle") .plate [ Table.minWidth 110 ]
            , Table.text (Table.columnId "title") (word "plan") (\p -> p.title ++ " (" ++ reason p ++ ")") [ Table.minWidth 200 ]
            , Table.text (Table.columnId "due") (word "dueText") (Words.due ctx.locale) [ Table.minWidth 180 ]
            , Table.text (Table.columnId "nextDueOn") (word "nextDueOn") (.nextDueOn >> date) []
            , Table.text (Table.columnId "kmLeft") (word "kmLeft") (\p -> p.kmLeft |> Maybe.map String.fromInt |> Maybe.withDefault "") [ Table.alignRight ]
            ]
        , Table.ariaLabel (word "tabDue")
        , Table.emptyState [ EmptyState.title (word "emptyDue") ]
        , Table.settings ctx.settings
        ]
        model.table
