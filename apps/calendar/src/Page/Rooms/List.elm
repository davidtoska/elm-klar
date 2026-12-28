module Page.Rooms.List exposing (Model, Msg, addressChanged, enter, init, overlays, update, view)

{-| The rooms as a list (screen 20, N11b): searched, filtered, sorted and paged by the server. Who may
run the rooms adds one, and takes the selected ones out of use, also all that match over many pages.
-}

import Api
import Api.EventEdit
import Api.RoomRecords as Records exposing (Room)
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy.Events
import Copy.RoomRecords as Copy
import Copy.Rooms
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Theme as Theme
import Links
import Route


type Csv
    = NoCsv
    | Preparing
    | Ready String
    | CsvFailed


type alias Choice =
    { value : String, label : String }


type alias Model =
    { list : ServerList.State String Room
    , sites : Maybe (List Choice)
    , query : String
    , csv : Csv
    , dialog : ConfirmDialog.State
    , count : Int
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Room)
    | GotRows ServerList.Request (Result Problem (ServerList.Answer Room))
    | GotSites (Result Problem (List Choice))
    | Refresh
    | ExportCsv
    | GotCsv (Result Problem String)
    | AskTakeOut
    | DialogMsg ConfirmDialog.Msg
    | TakeOut
    | TakenOut (KlarApi.Reply Int)


init : String -> Model
init seed =
    { list = (ServerList.init "room-list" []).state
    , sites = Nothing
    , query = ""
    , csv = NoCsv
    , dialog = ConfirmDialog.init "rooms-take-out-dialog"
    , count = 0
    , keys = KlarApi.keys (seed ++ "-rooms-take-out")
    , openings = KlarApi.keys (seed ++ "-rooms-take-out-dialog")
    }


mayManage : Context -> Bool
mayManage ctx =
    List.member "room.manage" ctx.permissions


fieldsOf : Context -> Model -> List (Rule.Field Room)
fieldsOf ctx model =
    let
        l =
            Context.locale ctx
    in
    [ Rule.choiceField "site" (Copy.Rooms.site l) (Maybe.withDefault [] model.sites) .siteId |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "policy" (Copy.policyHelp l) (List.map (\key -> { value = key, label = Copy.policy l key }) Copy.policies) .policy |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "minSeats" (Copy.Rooms.minSeats l) (List.map (\n -> { value = String.fromInt n, label = String.fromInt n }) [ 4, 6, 8, 12, 20 ]) (.capacity >> String.fromInt) |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "features" (Copy.equipment l) (List.map (\key -> { value = key, label = Copy.Rooms.feature l key }) Copy.Rooms.features) (.features >> String.join ",") |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "active"
        (Copy.active l)
        (Copy.Events.yesNoChoices l)
        (\room ->
            if room.active then
                "yes"

            else
                "no"
        )
        |> Rule.withOperators [ Rule.Is ]
    ]


enter : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
enter ctx key query model =
    if model.sites == Nothing then
        ( { model | query = query, csv = NoCsv }, Api.EventEdit.siteChoices GotSites )

    else
        let
            step =
                ServerList.fromQueryString query model.list
        in
        follow ctx
            key
            { model | query = query, csv = NoCsv }
            (if List.isEmpty step.requests then
                ServerList.refresh step.state

             else
                step
            )


addressChanged : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
addressChanged ctx key query model =
    if model.sites == Nothing then
        ( { model | query = query }, Cmd.none )

    else
        follow ctx key model (ServerList.fromQueryString query model.list)


follow : Context -> Nav.Key -> Model -> ServerList.Step String Room -> ( Model, Cmd Msg )
follow ctx key model step =
    ( { model | list = step.state }
    , Cmd.batch
        [ Cmd.map ListMsg step.cmd
        , Cmd.batch (List.map (\request -> Records.fetch (fieldsOf ctx model) request (GotRows request)) step.requests)
        , if List.isEmpty step.requests then
            Cmd.none

          else
            Links.replace key
                { open = ctx.page, own = Route.RoomListPage }
                (case ServerList.toQueryString step.state of
                    "" ->
                        "#/rooms/list"

                    query ->
                        "#/rooms/list?" ++ query
                )
        ]
    )


shown : Model -> { query : Table.Query, rule : Rule.Rule }
shown model =
    { query = ServerList.query model.list, rule = ServerList.rule model.list }


update : Context -> Nav.Key -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx key msg model =
    let
        quiet ( next, cmd ) =
            ( next, cmd, [] )
    in
    case msg of
        ListMsg inner ->
            let
                step =
                    ServerList.update inner model.list
            in
            -- The file is of the list it was made from: a moved focus does not take it away.
            follow ctx
                key
                (if ServerList.toQueryString step.state == ServerList.toQueryString model.list then
                    model

                 else
                    { model | csv = NoCsv }
                )
                step
                |> quiet

        GotRows request result ->
            follow ctx key model (ServerList.update (ServerList.got request result) model.list) |> quiet

        GotSites result ->
            -- Without them the list still opens; the filter is then empty.
            enter ctx key model.query { model | sites = Just (Result.withDefault [] result) } |> quiet

        Refresh ->
            follow ctx key model (ServerList.refresh model.list) |> quiet

        ExportCsv ->
            ( { model | csv = Preparing }, Records.csv (fieldsOf ctx model) (shown model) GotCsv, [] )

        GotCsv result ->
            ( { model | csv = Result.map Ready result |> Result.withDefault CsvFailed }, Cmd.none, [] )

        AskTakeOut ->
            let
                ( openings, keys ) =
                    KlarApi.newKeys model.openings
            in
            ConfirmDialog.open "rooms-take-out" model.dialog
                |> Tuple.mapBoth (\dialog -> { model | openings = openings, keys = keys, dialog = dialog, count = Table.selectedCount (ServerList.total model.list |> Maybe.withDefault 0) (ServerList.table model.list) }) (Cmd.map DialogMsg)
                |> quiet

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> Tuple.mapBoth (\dialog -> { model | dialog = dialog }) (Cmd.map DialogMsg) |> quiet

        TakeOut ->
            let
                ( keys, cmd ) =
                    case ServerList.target Ids.string model.list of
                        Just target ->
                            Api.write (Records.deactivate (fieldsOf ctx model) target) TakenOut model.keys

                        Nothing ->
                            ( model.keys, Cmd.none )
            in
            ( { model | keys = keys, dialog = ConfirmDialog.setBusy model.dialog }, cmd, [] )

        TakenOut reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok count ) ->
                    let
                        ( dialog, closing ) =
                            ConfirmDialog.close model.dialog
                    in
                    follow ctx
                        key
                        { model | dialog = dialog, keys = keys, csv = NoCsv }
                        (ServerList.refresh (ServerList.mapTable Table.clearSelection model.list).state)
                        |> (\( next, cmd ) -> ( next, Cmd.batch [ Cmd.map DialogMsg closing, cmd ], [ Notify Theme.Success (Copy.takenOut (Context.locale ctx) count) ] ))

                ( keys, Err failure ) ->
                    ( { model | keys = keys, dialog = ConfirmDialog.setFailed failure model.dialog }
                    , Cmd.none
                    , if KlarApi.sessionEnded failure then
                        [ SessionLost ]

                      else
                        []
                    )



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.listTitle l)
            , PageHeader.subtitle (Copy.listSubtitle l)
            , PageHeader.actions
                ((if List.member "export.csv" ctx.permissions then
                    [ csvControl ctx model.csv ]

                  else
                    []
                 )
                    ++ (if mayManage ctx then
                            [ Button.view [ Button.primary, Button.id "rooms-new", Button.icon Icon.plus, Button.href (Link.internal Links.newRoom), Button.settings ctx.settings ] (Copy.add l) ]

                        else
                            []
                       )
                )
            ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf ctx model), FilterBar.ariaLabel (Copy.filters l), FilterBar.settings ctx.settings, FilterBar.onRetry Refresh ]
            model.list
        , ServerList.viewTable ListMsg (tableAttributes ctx) model.list
        ]


csvControl : Context -> Csv -> Html Msg
csvControl ctx csv =
    let
        l =
            Context.locale ctx

        button text =
            Button.view [ Button.id "rooms-export", Button.icon Icon.download, Button.onClick ExportCsv, Button.disabled (csv == Preparing), Button.settings ctx.settings ] text
    in
    case csv of
        Ready text ->
            Link.view [ Link.icon Icon.download, Link.settings ctx.settings ] (Link.download { fileName = "rooms.csv", mimeType = "text/csv", content = text }) (Copy.csv l)

        Preparing ->
            button (Copy.Events.csvPreparing l)

        CsvFailed ->
            button (Copy.Events.csvFailed l)

        NoCsv ->
            button (Copy.Events.exportCsv l)


tableAttributes : Context -> List (Table.Attribute String Room Msg)
tableAttributes ctx =
    let
        l =
            Context.locale ctx

        id =
            Table.columnId
    in
    [ Table.columns
        [ Table.link (id "name") (Copy.name l) { text = .name, target = .id >> Links.roomPage >> Link.internal } []
        , Table.status (id "active")
            (Copy.active l)
            (\room ->
                ( if room.active then
                    Theme.Success

                  else
                    Theme.Neutral
                , Copy.inUse l room.active
                )
            )
            []
        , Table.text (id "site") (Copy.Rooms.site l) .site []
        , Table.int (id "floor") (Copy.Rooms.floor l) .floor []
        , Table.int (id "capacity") (Copy.capacity l) .capacity []
        , Table.text (id "features") (Copy.equipment l) (.features >> List.map (Copy.Rooms.feature l) >> String.join ", ") [ Table.wrap ]
        , Table.text (id "policy") (Copy.policyHelp l) (.policy >> Copy.policy l) []
        , Table.int (id "coming") (Copy.coming l) .coming []
        ]
    , Table.rowId Ids.string .id
    , Table.ariaLabel (Copy.listTitle l)
    , Table.searchable
    , Table.searchPlaceholder (Copy.search l)
    , Table.sortableColumns (List.map id [ "name", "site", "floor", "capacity", "policy" ])
    , Table.onRetry Refresh
    , Table.emptyState [ EmptyState.icon Icon.building, EmptyState.title (Copy.Rooms.noRoomsYet l) ]
    , Table.noMatchState [ EmptyState.icon Icon.building, EmptyState.title (Copy.noMatch l) ]
    , Table.settings ctx.settings
    ]
        ++ (if mayManage ctx then
                [ Table.selectable
                , Table.bulkActions [ Button.view [ Button.small, Button.danger, Button.id "rooms-take-out", Button.onClick AskTakeOut, Button.settings ctx.settings ] (Copy.takeOut l) ]
                ]

            else
                []
           )


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Context.locale ctx
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message (Copy.takeOutHelp l)
        , ConfirmDialog.confirmLabel (Copy.takeOut l)
        , ConfirmDialog.cancelLabel (Copy.keep l)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm TakeOut
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (Copy.takeOutTitle l model.count)
    ]
