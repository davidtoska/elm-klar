module Page.Audit exposing (Model, Msg, init, update, view)

{-| The audit log (controllers only): a server-paged, sorted table with a search over action,
user and detail, an object-type filter and a date range. The server refuses everyone else
with a 403, which the table shows as its failure state.
-}

import Api
import Copy.Legacy exposing (Key(..))
import Html exposing (Html)
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings exposing (Settings)
import Klar.Table as Table
import Ui exposing (Effect(..), t)


type alias Model =
    { list : ServerList.State Int Api.AuditRow
    , entity : String
    , range : DateRangePicker.State
    }


type Msg
    = ListMsg (ServerList.Msg Api.AuditRow)
    | Answer ServerList.Request (Result Api.Failure (ServerList.Answer Api.AuditRow))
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


follow : Model -> ServerList.Step Int Api.AuditRow -> ( Model, Cmd Msg )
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
                        , decoder = Api.answer Api.auditRowDecoder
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


columns : Settings -> List (Table.Column Api.AuditRow Msg)
columns settings =
    [ Table.text (Table.columnId "at") (t settings ColWhen) (\a -> Ui.dateTime settings a.at) [ Table.width 180 ]
    , Table.text (Table.columnId "user") (t settings ColUser) .userName [ Table.width 160 ]
    , Table.text (Table.columnId "action") (t settings ColAction) .action [ Table.width 170 ]
    , Table.text (Table.columnId "entity")
        (t settings ColEntity)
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
    , Table.text (Table.columnId "detail") (t settings ColDetail) .detail [ Table.unsortable, Table.minWidth 260 ]
    ]


entityOptions : Settings -> List (SegmentedControl.Option String)
entityOptions settings =
    SegmentedControl.option "" (t settings FilterAll)
        :: List.map (\name -> SegmentedControl.option name name) [ "journal", "invoice", "account", "customer", "period", "user" ]


view : Settings -> Model -> Html Msg
view settings model =
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = t settings PageAudit, subtitle = t settings AuditIntro, back = Nothing, actions = [], badges = [] }
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            [ SegmentedControl.view
                [ SegmentedControl.label (t settings FilterEntity)
                , SegmentedControl.id "audit-entity"
                , SegmentedControl.options (entityOptions settings)
                , SegmentedControl.selected model.entity
                , SegmentedControl.onChange EntityChosen
                ]
            , DateRangePicker.view RangeMsg
                [ DateRangePicker.label (t settings DateFrom ++ " - " ++ t settings DateTo)
                , DateRangePicker.settings settings
                ]
                model.range
            ]
        , ServerList.viewTable ListMsg
            [ Table.ariaLabel (t settings ListLabelAudit)
            , Table.settings settings
            , Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (t settings SearchPlaceholder)
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.list
        ]
