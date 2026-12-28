module Page.ActionItems exposing (Model, Msg, init, reload, update, urlChanged, view)

{-| Screen 21: every action item of every postmortem. The three tiles come from the server and are links that
set their filter; the row menu closes, reopens or reassigns one item; the bar over the table does the same
with many. Won't fix asks for the reason first, and marking done can be undone.
-}

import Api
import Api.Postmortems as Postmortems exposing (ActionItem, Summary)
import Context exposing (Context, Out(..))
import Copy.Incidents as Incidents
import Copy.Postmortems as Copy
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule exposing (Rule)
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Page.PostmortemParts as Parts
import Route
import Url


type Dialog
    = Wontfix ActionItem
    | Owner (List ( String, E.Value ))


type alias Model =
    { list : ServerList.State Int ActionItem
    , last : Maybe ServerList.Request
    , summary : Remote Summary
    , people : Remote (List (Select.Option Int))
    , person : Select.State Int
    , modal : Modal.State
    , dialog : Maybe Dialog
    , reason : String
    , fieldError : Maybe String
    , confirm : ConfirmDialog.State
    , pending : Maybe ( String, List ( String, E.Value ) )
    , busy : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg ActionItem)
    | Got ServerList.Request (Result Remote.Problem (ServerList.Answer ActionItem))
    | GotSummary (Result Remote.Problem Summary)
    | RetrySummary
    | GotPeople (Result Remote.Problem (List (Select.Option Int)))
    | RetryPeople
    | One String ActionItem
    | AskWontfix ActionItem
    | AskOwner String (List ( String, E.Value ))
    | Many String
    | ModalMsg Modal.Msg
    | PersonMsg (Select.Msg Int)
    | Reason String
    | Apply
    | Changed (KlarApi.Reply ActionItem)
    | BulkDone String (KlarApi.Reply (List Int))
    | ConfirmMsg ConfirmDialog.Msg
    | Confirmed


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        l =
            Settings.locale ctx.settings

        base =
            (ServerList.init "action-items" []).state

        asked =
            ServerList.fromQueryString query base

        ( model, cmd, outs ) =
            follow ctx
                { list = base
                , last = Nothing
                , summary = Remote.Loading
                , people = Remote.Loading
                , person = Select.init "item-owner"
                , modal = Modal.init "item-dialog"
                , dialog = Nothing
                , reason = ""
                , fieldError = Nothing
                , confirm = ConfirmDialog.init "items-confirm"
                , pending = Nothing
                , busy = False
                , keys = KlarApi.keys ctx.keySeed
                }
                (if List.isEmpty asked.requests then
                    ServerList.refresh asked.state

                 else
                    asked
                )
    in
    ( model, Cmd.batch [ cmd, Postmortems.summary l GotSummary, Postmortems.activePeople l GotPeople ], outs )


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    follow ctx model (ServerList.fromQueryString query model.list)


follow : Context -> Model -> ServerList.Step Int ActionItem -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model
        | list = step.state
        , last =
            case List.head step.requests of
                Just request ->
                    Just request

                Nothing ->
                    model.last
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.get (Settings.locale ctx.settings)
                        (Api.listUrl "/action-items" request)
                        (KlarApi.pageDecoder Postmortems.itemDecoder)
                        (Got request)
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (Route.href Route.ActionItems ++ "?" ++ ServerList.toQueryString step.state) ]
    )


{-| Asks for the rows and the tiles again: after a change here, and after an Undo.
-}
reload : Context -> Model -> ( Model, Cmd Msg, List Out )
reload ctx model =
    let
        ( next, cmd, outs ) =
            follow ctx { model | summary = Remote.refresh model.summary } (ServerList.refresh model.list)
    in
    ( next, Cmd.batch [ cmd, Postmortems.summary (Settings.locale ctx.settings) GotSummary ], outs )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Got request (Err failure) ->
            if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Err failure)) model.list)

        Got request (Ok answer) ->
            follow ctx model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        GotSummary result ->
            case Api.settle model.summary result of
                ( summary, over ) ->
                    ( { model | summary = summary }, Cmd.none, onlyIf over SessionEnded )

        RetrySummary ->
            ( { model | summary = Remote.refresh model.summary }, Postmortems.summary l GotSummary, [] )

        GotPeople result ->
            case Api.settle model.people result of
                ( people, over ) ->
                    ( { model | people = people }, Cmd.none, onlyIf over SessionEnded )

        RetryPeople ->
            ( { model | people = Remote.refresh model.people }, Postmortems.activePeople l GotPeople, [] )

        One action item ->
            send ctx action [ ( "ids", E.list E.int [ item.id ] ) ] model

        AskWontfix item ->
            openDialog (Table.rowActionsId Ids.int item.id (ServerList.table model.list)) (Wontfix item) model

        AskOwner opener target ->
            openDialog opener (Owner target) model

        Many action ->
            case ServerList.target Ids.int model.list of
                Nothing ->
                    ( model, Cmd.none, [] )

                Just (ServerList.Picked ids) ->
                    let
                        target =
                            [ ( "ids", E.list E.int ids ) ]
                    in
                    if action == "assign" then
                        openDialog "items-assign" (Owner target) model

                    else
                        send ctx action target model

                Just (ServerList.Matching m) ->
                    let
                        target =
                            [ ( "matching", E.bool True )
                            , ( "q", E.string m.query.search )
                            , ( "rule"
                              , E.string
                                    (if Rule.isEmpty m.rule then
                                        ""

                                     else
                                        E.encode 0 (Rule.encode m.rule)
                                    )
                              )
                            , ( "except", E.list E.int m.except )
                            ]
                    in
                    if action == "assign" then
                        openDialog "items-assign" (Owner target) model

                    else
                        let
                            ( confirm, cmd ) =
                                ConfirmDialog.open ("items-" ++ action) model.confirm
                        in
                        ( { model | confirm = confirm, pending = Just ( action, target ) }, Cmd.map ConfirmMsg cmd, [] )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] )

        PersonMsg inner ->
            let
                ( person, cmd ) =
                    Select.update inner model.person
            in
            ( { model | person = person, fieldError = Nothing }, Cmd.map PersonMsg cmd, [] )

        Reason text ->
            ( { model | reason = text, fieldError = Nothing }, Cmd.none, [] )

        Apply ->
            case ( model.dialog, Select.value model.person ) of
                ( Just (Wontfix item), _ ) ->
                    let
                        ( keys, cmd ) =
                            Postmortems.changeItem l item [ ( "status", E.string "wontfix" ), ( "reason", E.string model.reason ) ] Changed model.keys
                    in
                    ( { model | busy = True, keys = keys }, cmd, [] )

                ( Just (Owner target), Just person ) ->
                    send ctx "assign" (( "ownerId", E.int person ) :: target) { model | busy = True }

                ( Just (Owner _), Nothing ) ->
                    ( { model | fieldError = Just (Copy.choosePerson l) }, Cmd.none, [] )

                _ ->
                    ( model, Cmd.none, [] )

        Changed reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> changed ctx l result { model | keys = keys })

        BulkDone action reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> bulkDone ctx l action result { model | keys = keys })

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        Confirmed ->
            case model.pending of
                Just ( action, target ) ->
                    send ctx action target { model | confirm = ConfirmDialog.setBusy model.confirm }

                Nothing ->
                    ( model, Cmd.none, [] )


bulkDone : Context -> Locale -> String -> Result Remote.Problem (List Int) -> Model -> ( Model, Cmd Msg, List Out )
bulkDone ctx l action result model =
    case result of
        Ok ids ->
            closed ctx
                (if action == "done" && not (List.isEmpty ids) then
                    Undoable (Copy.bulkResult l action (List.length ids))
                        { path = "/action-items/bulk"
                        , body = E.object [ ( "action", E.string "open" ), ( "ids", E.list E.int ids ) ]
                        }

                 else
                    Notify Theme.Success (Copy.bulkResult l action (List.length ids))
                )
                { model | list = (ServerList.mapTable Table.clearSelection model.list).state }

        Err failure ->
            if KlarApi.sessionEnded failure then
                ( { model | busy = False }, Cmd.none, [ SessionEnded ] )

            else if ConfirmDialog.isOpen model.confirm then
                ( { model | busy = False, confirm = ConfirmDialog.setFailed failure model.confirm }, Cmd.none, [] )

            else
                ( { model | busy = False }, Cmd.none, [ Notify Theme.Danger (Api.explain l failure) ] )


changed : Context -> Locale -> Result Remote.Problem ActionItem -> Model -> ( Model, Cmd Msg, List Out )
changed ctx l result model =
    case result of
        Ok _ ->
            closed ctx (Notify Theme.Success (Copy.changed l)) model

        Err failure ->
            if KlarApi.sessionEnded failure then
                ( { model | busy = False }, Cmd.none, [ SessionEnded ] )

            else
                case Dict.get "reason" (KlarApi.fields failure) of
                    Just text ->
                        ( { model | busy = False, fieldError = Just text }, Cmd.none, [] )

                    Nothing ->
                        -- somebody else changed it: the list shows it as it is now
                        closed ctx (Notify Theme.Danger (Api.explain l failure)) model


openDialog : String -> Dialog -> Model -> ( Model, Cmd Msg, List Out )
openDialog opener dialog model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal
    in
    ( { model | modal = modal, dialog = Just dialog, reason = "", fieldError = Nothing, person = Select.clear model.person }, Cmd.map ModalMsg cmd, [] )


send : Context -> String -> List ( String, E.Value ) -> Model -> ( Model, Cmd Msg, List Out )
send ctx action target model =
    let
        seen =
            Api.seenRows (ServerList.total model.list) (Remote.withDefault [] (ServerList.rows model.list) |> List.map (\item -> ( item.id, item.version )))

        ( keys, cmd ) =
            Postmortems.bulk (Settings.locale ctx.settings) (( "action", E.string action ) :: seen :: target) (BulkDone action) model.keys
    in
    ( { model | keys = keys }, cmd, [] )


{-| After an answer: the dialogs close, the rows and tiles are asked for again, and the person is told.
-}
closed : Context -> Out -> Model -> ( Model, Cmd Msg, List Out )
closed ctx out model =
    let
        ( modal, modalCmd ) =
            Modal.close model.modal

        ( confirm, confirmCmd ) =
            ConfirmDialog.close model.confirm

        ( next, cmd, outs ) =
            reload ctx { model | busy = False, modal = modal, confirm = confirm, pending = Nothing }

        -- without a dialog the choice came from the menu of a row or the bulk bar: the row moves, the bar goes
        focus =
            if Modal.isOpen model.modal then
                Cmd.none

            else
                Cmd.map ListMsg (ServerList.focus next.list)
    in
    ( next, Cmd.batch [ cmd, Cmd.map ModalMsg modalCmd, Cmd.map ConfirmMsg confirmCmd, focus ], out :: outs )


onlyIf : Bool -> a -> List a
onlyIf yes value =
    if yes then
        [ value ]

    else
        []



-- THE FILTERS


fields : Locale -> Context -> List (Rule.Field ActionItem)
fields l ctx =
    let
        choice id label name values read =
            Rule.choiceField id label (List.map (\v -> { value = v, label = name l v }) values) read
                |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ choice "status" (Copy.statusColumn l) Copy.itemStatusName [ "open", "done", "wontfix" ] .status
    , Rule.textField "owner" (Copy.ownerColumn l) (.owner >> .name)
    , Rule.choiceField "team" (Copy.teamColumn l) (List.map (\t -> { value = t.key, label = t.name }) ctx.teams) .team
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , choice "priority" (Copy.priorityColumn l) Copy.priorityName [ "high", "medium", "low" ] .priority
    , Rule.dateField "due" (Copy.dueColumn l) (.due >> Date.fromIso)
    , Rule.dateField "closed" (Copy.closedColumn l) (\_ -> Nothing)
    ]


openRule : Rule
openRule =
    Rule.allOf [ Rule.is "status" "open" ]


overdueRule : Context -> Rule
overdueRule ctx =
    Rule.allOf
        (Rule.is "status" "open"
            :: (Settings.today ctx.settings |> Maybe.map (\day -> [ Rule.when "due" Rule.Before [ Date.toIso day ] ]) |> Maybe.withDefault [])
        )


closedRule : Rule
closedRule =
    Rule.allOf [ Rule.when "closed" Rule.InLastDays [ "30" ] ]


filtered : Rule -> String
filtered rule =
    Route.href Route.ActionItems ++ "?rule=" ++ Url.percentEncode (E.encode 0 (Rule.encode rule))



-- THE VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        csv =
            "/api" ++ (model.last |> Maybe.map (Api.listUrl "/action-items/export.csv") |> Maybe.withDefault "/action-items/export.csv")

        tile id label rule read =
            Stat.view
                [ Stat.id id
                , Stat.label label
                , Stat.href (Link.internal (filtered rule))
                , Stat.onRetry RetrySummary
                , Stat.remote model.summary (\s -> [ Stat.int (read s) ])
                , Stat.settings ctx.settings
                ]
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.itemsTitle l)
            , PageHeader.subtitle (Copy.itemsLead l)
            , PageHeader.actions
                (if ctx.can "export.csv" then
                    [ Link.view [ Link.id "items-csv", Link.settings ctx.settings ] (Link.serverFile { url = csv, fileName = "action-items.csv" }) (Copy.exportCsv l) ]

                 else
                    []
                )
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ Stat.row
                [ tile "tile-open" (Copy.tileOpen l) openRule .open
                , tile "tile-overdue" (Copy.tileOverdue l) (overdueRule ctx) .overdue
                , tile "tile-closed" (Copy.tileClosed l) closedRule .closed
                ]
            , ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields l ctx)
                , FilterBar.quick
                    [ ( Copy.tileOverdue l, overdueRule ctx )
                    , ( Copy.quickMine l, Rule.allOf [ Rule.is "status" "open", Rule.is "owner" ctx.user.name ] )
                    ]
                , FilterBar.ariaLabel (Copy.itemsTitle l)
                , FilterBar.settings ctx.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                ([ Table.columns (incidentColumn ctx :: Parts.itemColumns ctx)
                 , Table.rowId Ids.int .id
                 , Table.rowLabel .title
                 , Table.ariaLabel (Copy.itemsTitle l)
                 , Table.searchable
                 , Table.searchPlaceholder (Copy.itemsSearch l)
                 , Table.settings ctx.settings
                 ]
                    ++ (if ctx.can "postmortem.edit" then
                            [ Table.rowActions (rowMenu l model), Table.bulkActions (bulkButtons ctx) ]

                        else
                            []
                       )
                )
                model.list
            ]
    , overlays = [ dialogView ctx model, confirmView ctx model ]
    }


incidentColumn : Context -> Table.Column ActionItem Msg
incidentColumn ctx =
    Table.custom (Table.columnId "incident")
        (Copy.incidentColumn (Settings.locale ctx.settings))
        (\item -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Postmortem item.postmortemId))) (Incidents.label item.number))
        [ Table.width 100, Table.sortNumber (.number >> toFloat) ]


rowMenu : Locale -> Model -> ActionItem -> List (Menu.Item Msg)
rowMenu l model item =
    let
        assign =
            Menu.item (Copy.reassign l) (AskOwner (Table.rowActionsId Ids.int item.id (ServerList.table model.list)) [ ( "ids", E.list E.int [ item.id ] ) ])
    in
    if item.status == "open" then
        [ Menu.item (Copy.markDone l) (One "done" item)
        , Menu.item (Copy.wontfix l) (AskWontfix item)
        , assign
        ]

    else
        [ Menu.item (Copy.reopen l) (One "open" item), assign ]


bulkButtons : Context -> List (Html Msg)
bulkButtons ctx =
    let
        l =
            Settings.locale ctx.settings

        button action label =
            Button.view [ Button.small, Button.id ("items-" ++ action), Button.onClick (Many action), Button.settings ctx.settings ] label
    in
    [ button "done" (Copy.markDone l), button "assign" (Copy.reassign l) ]


dialogView : Context -> Model -> Overlay Msg
dialogView ctx model =
    let
        l =
            Settings.locale ctx.settings

        ( title, field ) =
            case model.dialog of
                Just (Wontfix _) ->
                    ( Copy.wontfixTitle l
                    , TextArea.view
                        [ TextArea.id "item-reason"
                        , TextArea.label (Copy.reasonLabel l)
                        , TextArea.value model.reason
                        , TextArea.onInput Reason
                        , TextArea.maxLength 500
                        , TextArea.errorMaybe model.fieldError
                        , TextArea.settings ctx.settings
                        ]
                    )

                _ ->
                    ( Copy.reassign l
                    , Select.view PersonMsg
                        [ Select.label (Copy.newOwner l)
                        , Select.remote model.people
                        , Select.onRetry RetryPeople
                        , Select.errorMaybe model.fieldError
                        , Select.settings ctx.settings
                        ]
                        model.person
                    )
    in
    Modal.view ModalMsg
        [ Modal.busy model.busy
        , Modal.footer [ Button.view [ Button.primary, Button.id "item-apply", Button.loading model.busy, Button.onClick Apply, Button.settings ctx.settings ] (Copy.save l) ]
        , Modal.settings ctx.settings
        ]
        model.modal
        title
        [ field ]


confirmView : Context -> Model -> Overlay Msg
confirmView ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message
            (Copy.bulkQuestion l
                (case ServerList.target Ids.int model.list of
                    Just (ServerList.Matching m) ->
                        Maybe.withDefault 0 (ServerList.total model.list) - List.length m.except

                    _ ->
                        0
                )
            )
        , ConfirmDialog.confirmLabel (Copy.markDone l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm Confirmed
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (Copy.confirmTitle l)
