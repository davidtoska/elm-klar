module Page.Audit exposing (Model, Msg, Out, enter, init, overlays, update, view)

{-| The audit log (plan screen 28): a `ServerList` with filters on person, action, record type and
period, all in the address; the CSV of everything that matches; a row, or the button at its end,
opens a drawer with the fields the change touched.
-}

import Api
import Api.Admin as Admin exposing (AuditRow)
import Context exposing (Context)
import Copy
import Copy.Admin as Words
import Copy.Change as Change
import Copy.Trail as Trail
import Html exposing (Html)
import Kinds
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Lists
import Time
import Ui


type alias Model =
    { list : Lists.Page AuditRow
    , options : Remote Admin.Options
    , user : Select.State Int
    , action : Select.State String
    , entity : Select.State String
    , period : DateRangePicker.State
    , drawer : Drawer.State
    , shown : Maybe AuditRow
    }


type Msg
    = ListMsg (Lists.Msg AuditRow)
    | GotOptions (Result Remote.Problem Admin.Options)
    | RetryOptions
    | UserMsg (Select.Msg Int)
    | ActionMsg (Select.Msg String)
    | EntityMsg (Select.Msg String)
    | PeriodMsg DateRangePicker.Msg
    | Open AuditRow
    | OpenRow AuditRow
    | DrawerMsg Drawer.Msg


type alias Out =
    { list : Lists.Out, expired : Maybe Remote.Problem }


init : Model
init =
    { list = Lists.init Kinds.audit
    , options = Remote.NotAsked
    , user = Select.init "audit-user"
    , action = Select.init "audit-action"
    , entity = Select.init "audit-entity"
    , period = DateRangePicker.init "audit-period"
    , drawer = Drawer.init "audit-drawer"
    , shown = Nothing
    }


loadOptions : Cmd Msg
loadOptions =
    Api.get "/api/audit/options" Admin.optionsDecoder GotOptions


enter : Lists.Place -> Model -> ( Model, Cmd Msg, Out )
enter place model =
    let
        ( next, cmd, out ) =
            listStep place (Lists.enter Kinds.audit place model.list) model
    in
    ( { next | options = Remote.refresh next.options, drawer = Drawer.init "audit-drawer", shown = Nothing }, Cmd.batch [ cmd, loadOptions ], out )


{-| The controls show what the list asks for, also after Back or a pasted address.
-}
listStep : Lists.Place -> ( Lists.Page AuditRow, Cmd (Lists.Msg AuditRow), Lists.Out ) -> Model -> ( Model, Cmd Msg, Out )
listStep _ ( list, cmd, out ) model =
    let
        value name =
            Api.paramValue name (ServerList.params list.list)

        range =
            Maybe.map2 Tuple.pair (value "from" |> Maybe.andThen Date.fromIso) (value "to" |> Maybe.andThen Date.fromIso)
    in
    ( { model
        | list = list
        , user = Select.setValue (value "user" |> Maybe.andThen String.toInt) model.user
        , action = Select.setValue (value "action") model.action
        , entity = Select.setValue (value "entity") model.entity
        , period =
            if DateRangePicker.value model.period == range then
                model.period

            else
                DateRangePicker.setValue range model.period
      }
    , Cmd.map ListMsg cmd
    , { list = out, expired = Nothing }
    )


quiet : Lists.Place -> Out
quiet place =
    { list = { query = place.query, address = Nothing, expired = Nothing }, expired = Nothing }


update : Lists.Place -> Msg -> Model -> ( Model, Cmd Msg, Out )
update place msg model =
    let
        ask text next =
            listStep place (Lists.update Kinds.audit place (Lists.Quick text) next.list) next

        -- A control changed its value: the list takes it as its own parameter and asks.
        choose name before after toText next cmd =
            if after == before then
                ( next, cmd, quiet place )

            else
                let
                    ( asked, more, out ) =
                        ask (name ++ "=" ++ (Maybe.map toText after |> Maybe.withDefault "")) next
                in
                ( asked, Cmd.batch [ cmd, more ], out )
    in
    case msg of
        ListMsg inner ->
            listStep place (Lists.update Kinds.audit place inner model.list) model

        GotOptions result ->
            ( { model | options = Remote.settle model.options result }
            , Cmd.none
            , { list = (quiet place).list
              , expired =
                    case result of
                        Err f ->
                            Just f

                        Ok _ ->
                            Nothing
              }
            )

        RetryOptions ->
            ( { model | options = Remote.refresh model.options }, loadOptions, quiet place )

        UserMsg inner ->
            let
                ( user, cmd ) =
                    Select.update inner model.user
            in
            choose "user" (Select.value model.user) (Select.value user) String.fromInt { model | user = user } (Cmd.map UserMsg cmd)

        ActionMsg inner ->
            let
                ( action, cmd ) =
                    Select.update inner model.action
            in
            choose "action" (Select.value model.action) (Select.value action) identity { model | action = action } (Cmd.map ActionMsg cmd)

        EntityMsg inner ->
            let
                ( entity, cmd ) =
                    Select.update inner model.entity
            in
            choose "entity" (Select.value model.entity) (Select.value entity) identity { model | entity = entity } (Cmd.map EntityMsg cmd)

        PeriodMsg inner ->
            let
                ( period, cmd ) =
                    DateRangePicker.update inner model.period

                text ( from, to ) =
                    Date.toIso from ++ "," ++ Date.toIso to
            in
            choose "period" (DateRangePicker.value model.period) (DateRangePicker.value period) text { model | period = period } (Cmd.map PeriodMsg cmd)

        Open row ->
            Drawer.open ("audit-open-" ++ String.fromInt row.id) model.drawer |> opened place row model

        OpenRow row ->
            Drawer.open "" model.drawer |> opened place row model

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, quiet place )


opened : Lists.Place -> AuditRow -> Model -> ( Drawer.State, Cmd Drawer.Msg ) -> ( Model, Cmd Msg, Out )
opened place row model ( drawer, cmd ) =
    ( { model | drawer = drawer, shown = Just row }, Cmd.map DrawerMsg cmd, quiet place )



-- VIEW


at : Context -> Int -> String
at ctx millis =
    Format.dateTime ctx.locale (Settings.zone ctx.settings) (Time.millisToPosix millis)


{-| The page of the record a row is about, when the record has one.
-}
recordPath : AuditRow -> Maybe String
recordPath row =
    let
        under path =
            Maybe.map (\id -> path ++ String.fromInt id) row.entityId
    in
    case row.entity of
        "order" ->
            under "/orders/"

        "route" ->
            under "/routes/"

        "customer" ->
            under "/customers/"

        "driver" ->
            under "/drivers/"

        "vehicle" ->
            under "/vehicles/"

        "workOrder" ->
            under "/work-orders/"

        "exception" ->
            under "/exceptions/"

        _ ->
            Nothing


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        word =
            Words.word ctx.locale

        today =
            Date.fromPosix (Settings.zone settings) ctx.now

        names toLabel codes =
            List.map (\code -> Select.option code (toLabel ctx.locale code)) codes

        select toMsg name placeholder options state =
            Select.view toMsg
                [ Select.label (word name)
                , Select.placeholder (word placeholder)
                , Select.clearable
                , Select.remote options
                , Select.onRetry RetryOptions
                , Select.settings settings
                ]
                state
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (word "auditTitle")
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick (ListMsg Lists.Refresh), Button.settings settings ] (Copy.refresh ctx.locale) ]
            ]
        , Layout.grid [ Layout.gap 3, Layout.minColumn 220 ]
            [ select UserMsg "user" "allUsers" (Remote.map (.users >> List.map (\( id, name ) -> Select.option id name)) model.options) model.user
            , select ActionMsg "action" "allActions" (Remote.map (.actions >> names Words.action) model.options) model.action
            , select EntityMsg "entity" "allEntities" (Remote.map (.entities >> names Words.entity) model.options) model.entity
            , DateRangePicker.view PeriodMsg
                [ DateRangePicker.label (word "period")
                , DateRangePicker.clearable
                , DateRangePicker.presets
                    [ DateRangePicker.preset (word "today") today today
                    , DateRangePicker.preset (word "week") (Date.addDays -6 today) today
                    , DateRangePicker.preset (word "month") (Date.addDays -29 today) today
                    ]
                , DateRangePicker.settings settings
                ]
                model.period
            ]
        , Ui.exportLink ctx (Api.exportUrl "audit" (ServerList.query model.list.list) (ServerList.params model.list.list))
        , ServerList.viewTable (ListMsg << Lists.Table)
            [ Table.rowId Ids.int .id
            , Table.rowLabel .summary
            , Table.columns
                [ Table.text (Table.columnId "at") (word "time") (.at >> at ctx) [ Table.width 145 ]
                , Table.text (Table.columnId "user") (word "user") .userName [ Table.width 150 ]
                , Table.text (Table.columnId "action") (word "action") (.action >> Words.action ctx.locale) [ Table.width 220, Table.wrap ]
                , Table.text (Table.columnId "summary") (word "summary") (.summary >> Trail.sentence ctx.locale) [ Table.minWidth 260, Table.wrap ]
                , Table.actions (Table.columnId "open")
                    (word "details")
                    (\row ->
                        [ Button.view
                            [ Button.ghost
                            , Button.small
                            , Button.id ("audit-open-" ++ String.fromInt row.id)
                            , Button.icon Icon.eye
                            , Button.onClick (Open row)
                            , Button.settings settings
                            ]
                            (word "details")
                        ]
                    )
                    [ Table.width 150 ]
                ]
            , Table.onRowClick OpenRow
            , Table.sortableColumns (List.map Table.columnId [ "at", "user", "action" ])
            , Table.searchable
            , Table.searchPlaceholder (word "searchAudit")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (word "auditTitle")
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (word "noAudit"), EmptyState.description (word "tryAnother") ]
            ]
            model.list.list
        ]


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        word =
            Words.word ctx.locale
    in
    [ Drawer.view DrawerMsg
        [ Drawer.medium, Drawer.settings ctx.settings ]
        model.drawer
        (Maybe.map (.action >> Words.action ctx.locale) model.shown |> Maybe.withDefault (word "details"))
        (case model.shown of
            Just row ->
                [ Layout.stack [ Layout.gap 4 ] (details ctx row) ]

            Nothing ->
                []
        )
    ]


{-| One changed field. A setting that was never chosen is stored as an empty text, and has no value.
-}
change : Context -> String -> Admin.Change -> { label : String, before : Maybe String, after : Maybe String }
change ctx entity { field, from, to } =
    let
        value stored =
            if entity == "preferences" && stored == "" then
                Nothing

            else
                Just (Change.value ctx.locale field stored)
    in
    { label = Words.field ctx.locale field, before = Maybe.andThen value from, after = Maybe.andThen value to }


details : Context -> AuditRow -> List (Html Msg)
details ctx row =
    let
        word =
            Words.word ctx.locale
    in
    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.labelBeside, DescriptionList.settings ctx.settings ]
        ([ DescriptionList.text (word "time") (at ctx row.at)
         , DescriptionList.text (word "user") row.userName
         , DescriptionList.text (word "entity") (Words.entity ctx.locale row.entity)
         , DescriptionList.text (word "summary") (Trail.sentence ctx.locale row.summary)
         ]
            ++ List.map (\( key, value ) -> DescriptionList.text (Words.field ctx.locale key) (Change.value ctx.locale key value)) row.other
        )
    , Text.headingAt 3 (word "changes")
    , if List.isEmpty row.changes then
        Text.muted (word "noChanges")

      else
        Diff.viewStatic [ Diff.ariaLabel (word "changes"), Diff.settings ctx.settings ]
            (Diff.fields (List.map (change ctx row.entity) row.changes))
    , case recordPath row of
        Just path ->
            Layout.row [] [ Button.view [ Button.secondary, Button.id "audit-record", Button.href (Link.internal path), Button.settings ctx.settings ] (word "openRecord") ]

        Nothing ->
            Html.text ""
    ]
