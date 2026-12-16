module Page.Audit exposing (Model, Msg, init, update, view)

{-| The audit log (controllers only): a server-paged, sorted table with a search over action,
user and detail, an object-type filter and a date range. The server refuses everyone else
with a 403, which the table shows as its failure state.
-}

import Api
import Api.Json
import Api.Reports
import Copy
import Copy.Reports as Reports
import Html exposing (Html)
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int Api.Reports.AuditRow
    , entity : String
    , range : DateRangePicker.State
    }


type Msg
    = ListMsg (ServerList.Msg Api.Reports.AuditRow)
    | Answer ServerList.Request (Result Api.Failure (ServerList.Answer Api.Reports.AuditRow))
    | EntityChosen String
    | RangeMsg DateRangePicker.Msg


init : ( Model, Cmd Msg )
init =
    let
        step =
            ServerList.init "audit" []
    in
    follow { list = step.state, entity = "", range = DateRangePicker.init "audit-range" } step


filters : Model -> List ( String, String )
filters model =
    [ ( "entity", model.entity )
    , ( "from", DateRangePicker.from model.range |> Maybe.map Date.toIso |> Maybe.withDefault "" )
    , ( "to", DateRangePicker.to model.range |> Maybe.map Date.toIso |> Maybe.withDefault "" )
    ]


follow : Model -> ServerList.Step Int Api.Reports.AuditRow -> ( Model, Cmd Msg )
follow model step =
    let
        next =
            { model | list = step.state }
    in
    ( next
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.request
                        { method = "GET"
                        , path = Api.listUrlWith "audit" (filters next) request
                        , key = ""
                        , body = Nothing
                        , decoder = Api.Json.answer Api.Reports.auditRowDecoder
                        , toMsg = Answer request
                        }
                )
                step.requests
        )
    )


{-| A changed filter asks again from the first page.
-}
restart : Model -> ( Model, Cmd Msg, Effect )
restart model =
    let
        ( next, cmd ) =
            follow model (ServerList.mapTable (Table.setPage 1) model.list)
    in
    ( next, cmd, NoEffect )


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        ListMsg inner ->
            plain (follow model (ServerList.update inner model.list))

        Answer request (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, Unauthorized )

            else
                plain (follow model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list))

        Answer request (Ok answer) ->
            plain (follow model (ServerList.update (ServerList.got request (Ok answer)) model.list))

        EntityChosen entity ->
            restart { model | entity = entity }

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range

                changed =
                    filters { model | range = range } /= filters model

                next =
                    { model | range = range }
            in
            if changed then
                let
                    ( restarted, restartCmd, effect ) =
                        restart next
                in
                ( restarted, Cmd.batch [ Cmd.map RangeMsg cmd, restartCmd ], effect )

            else
                ( next, Cmd.map RangeMsg cmd, NoEffect )


plain : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Effect )
plain ( model, cmd ) =
    ( model, cmd, NoEffect )



-- VIEW


columns : Settings -> List (Table.Column Api.Reports.AuditRow Msg)
columns settings =
    [ Table.text (Table.columnId "at") (Reports.colWhen (Settings.locale settings)) (\a -> Ui.dateTime settings a.at) [ Table.width 180 ]
    , Table.text (Table.columnId "user") (Reports.colUser (Settings.locale settings)) .userName [ Table.width 160 ]
    , Table.text (Table.columnId "action") (Reports.colAction (Settings.locale settings)) .action [ Table.width 170 ]
    , Table.text (Table.columnId "entity")
        (Reports.colEntity (Settings.locale settings))
        (\a ->
            a.entity
                ++ (case a.entityId of
                        Just id ->
                            " #" ++ String.fromInt id

                        Nothing ->
                            ""
                   )
        )
        [ Table.width 140 ]
    , Table.text (Table.columnId "detail") (Reports.colDetail (Settings.locale settings)) .detail [ Table.unsortable, Table.minWidth 260 ]
    ]


entityOptions : Settings -> List (SegmentedControl.Option String)
entityOptions settings =
    SegmentedControl.option "" (Reports.filterAll (Settings.locale settings))
        :: List.map (\name -> SegmentedControl.option name name) [ "journal", "invoice", "account", "customer", "period", "user" ]


view : Settings -> Model -> Html Msg
view settings model =
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = Copy.auditLog (Settings.locale settings), subtitle = Reports.auditIntro (Settings.locale settings), back = Nothing, actions = [], badges = [] }
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            [ SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (Reports.filterEntity (Settings.locale settings))
                , SegmentedControl.id "audit-entity"
                , SegmentedControl.options (entityOptions settings)
                , SegmentedControl.selected model.entity
                , SegmentedControl.onChange EntityChosen
                ]
            , DateRangePicker.view RangeMsg
                [ DateRangePicker.label (Reports.dateFrom (Settings.locale settings) ++ " - " ++ Reports.dateTo (Settings.locale settings))
                , DateRangePicker.settings settings
                ]
                model.range
            ]
        , ServerList.viewTable ListMsg
            [ Table.ariaLabel (Reports.listLabelAudit (Settings.locale settings))
            , Table.settings settings
            , Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (Reports.searchPlaceholder (Settings.locale settings))
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.list
        ]
