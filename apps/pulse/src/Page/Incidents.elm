module Page.Incidents exposing (Model, Msg, init, update, urlChanged, view)

{-| Screen 15: the incidents. A `ServerList` whose filter travels as `rule=`, saved views kept on the server (the
two shared ones are locked), bulk acknowledge and resolve over picked rows or over everything the filter matches
(which asks first, with the filter in words, as resolving always does), what a bulk action skipped with the reason of
each incident, and the server's CSV.
-}

import Api
import Api.Catalogue as Catalogue
import Api.Incidents as Incidents exposing (Row)
import Context exposing (Context, Out(..))
import Copy.Incidents as Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.Incident.Cards as Cards
import Route
import Time
import Ui
import Ui.Signals as Signals
import Url


type alias Pending =
    { action : String
    , request : Incidents.BulkRequest
    , count : Int
    , words : String
    , picked : Bool
    }


type alias Model =
    { list : ServerList.State Int Row
    , last : Maybe ServerList.Request
    , confirm : ConfirmDialog.State
    , pending : Maybe Pending
    , counter : Int
    , modal : Modal.State
    , person : Select.State Int
    , missing : Bool
    , people : Remote (List (Select.Option Int))
    , result : Modal.State
    , answer : Maybe ( String, Incidents.Bulk )
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | GotRows ServerList.Request (Result Api.Failure (ServerList.Answer Row))
    | GotViews (Result Api.Failure (List SavedViews.SavedView))
    | SavedViewsDone (Result Api.Failure ())
    | Open Row
    | Ask String (Maybe Int)
    | ModalMsg Modal.Msg
    | OpenAssign
    | PersonMsg (Select.Msg Int)
    | GotPeople String (Result Api.Failure (List (Select.Option Int)))
    | RetryPeople
    | ApplyAssign
    | Focused
    | ConfirmMsg ConfirmDialog.Msg
    | Confirmed
    | BulkDone (Result Api.Failure Incidents.Bulk)
    | ResultMsg Modal.Msg
    | CloseResult
    | ResolveAnyway (List Int)


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        base =
            (ServerList.init "incidents" []).state

        asked =
            ServerList.fromQueryString query base

        step =
            if List.isEmpty asked.requests then
                ServerList.refresh asked.state

            else
                asked

        ( model, cmd, outs ) =
            follow ctx { list = base, last = Nothing, confirm = ConfirmDialog.init "bulk-dialog", pending = Nothing, counter = 0, modal = Modal.init "bulk-assign-modal", person = Select.init "bulk-person", missing = False, people = Remote.NotAsked, result = Modal.init "bulk-result", answer = Nothing } step
    in
    ( model, Cmd.batch [ cmd, loadViews ctx ], outs )


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    follow ctx model (ServerList.fromQueryString query model.list)


loadViews : Context -> Cmd Msg
loadViews ctx =
    Api.get (Settings.locale ctx.settings)
        "/saved-views/incidents"
        (D.list (D.oneOf [ D.map Just SavedViews.decoder, D.succeed Nothing ]) |> D.map (List.filterMap identity))
        GotViews


saveViews : Context -> Model -> List SavedViews.SavedView -> ( Model, Cmd Msg )
saveViews ctx model views =
    ( { model | counter = model.counter + 1 }
    , Api.send (Settings.locale ctx.settings)
        "PUT"
        "/saved-views/incidents"
        (ctx.keySeed ++ "-views-" ++ String.fromInt model.counter)
        (Just (E.list SavedViews.encode views))
        (D.succeed ())
        SavedViewsDone
    )


follow : Context -> Model -> ServerList.Step Int Row -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    let
        ( kept, saveCmd ) =
            case step.save of
                Just views ->
                    saveViews ctx { model | list = step.state } views

                Nothing ->
                    ( { model | list = step.state }, Cmd.none )
    in
    ( { kept | last = List.head (List.reverse step.requests) |> orKeep model.last }
    , Cmd.batch (saveCmd :: Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ Replace ("/incidents?" ++ ServerList.toQueryString step.state) ]
    )


orKeep : Maybe a -> Maybe a -> Maybe a
orKeep old new =
    case new of
        Just _ ->
            new

        Nothing ->
            old


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Settings.locale ctx.settings)
        (Api.listUrl "/incidents" request)
        (Catalogue.answerDecoder Incidents.rowDecoder)
        (GotRows request)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        GotRows request (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

        GotRows request (Ok answer) ->
            follow ctx model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        GotViews (Ok views) ->
            follow ctx model (ServerList.setViews views model.list)

        GotViews (Err failure) ->
            ( model, Cmd.none, onlyIf (Api.endsSession failure) SessionEnded )

        SavedViewsDone (Err failure) ->
            ( model
            , Cmd.none
            , [ if Api.endsSession failure then
                    SessionEnded

                else
                    Notify Theme.Danger failure.message
              ]
            )

        SavedViewsDone (Ok _) ->
            ( model, Cmd.none, [] )

        Open row ->
            ( model, Cmd.none, [ Go (Route.Incident row.number) ] )

        Ask action commanderId ->
            case ServerList.target Ids.int model.list of
                Nothing ->
                    ( model, Cmd.none, [] )

                Just (ServerList.Picked numbers) ->
                    let
                        request =
                            { action = action, numbers = numbers, matching = Nothing, commanderId = commanderId, force = False }
                    in
                    if action == "resolve" then
                        askFirst model { action = action, request = request, count = List.length numbers, words = "", picked = True }

                    else
                        send ctx { model | pending = Nothing } request

                Just (ServerList.Matching m) ->
                    let
                        count =
                            Maybe.withDefault 0 (ServerList.total model.list) - List.length m.except
                    in
                    askFirst model
                        { action = action
                        , request =
                            { action = action
                            , commanderId = commanderId
                            , force = False
                            , numbers = []
                            , matching =
                                Just
                                    { q = m.query.search
                                    , rule =
                                        if Rule.isEmpty m.rule then
                                            ""

                                        else
                                            E.encode 0 (Rule.encode m.rule)
                                    , except = m.except
                                    }
                            }
                        , count = count
                        , words = Copy.matchWords l m.query.search (Rule.describe l (fields l ctx) m.rule)
                        , picked = False
                        }

        OpenAssign ->
            let
                ( modal, cmd ) =
                    Modal.open "bulk-assign" model.modal
            in
            ( { model | modal = modal, person = Select.clear model.person, missing = False, people = Remote.NotAsked }, Cmd.map ModalMsg cmd, [] )

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( m, cmd ) -> ( { model | modal = m }, Cmd.map ModalMsg cmd, [] ))

        PersonMsg inner ->
            let
                ( person, cmd ) =
                    Select.update inner model.person

                q =
                    Select.query person

                missing =
                    model.missing && Select.value person == Nothing
            in
            if q /= Select.query model.person && String.length q >= 1 then
                ( { model | person = person, missing = missing, people = Remote.refresh model.people }, Cmd.batch [ Cmd.map PersonMsg cmd, searchPeople l q ], [] )

            else
                ( { model | person = person, missing = missing }, Cmd.map PersonMsg cmd, [] )

        GotPeople q result ->
            if q /= Select.query model.person then
                ( model, Cmd.none, [] )

            else
                case Api.settle model.people result of
                    ( people, ended ) ->
                        ( { model | people = people }, Cmd.none, onlyIf ended SessionEnded )

        RetryPeople ->
            ( { model | people = Remote.refresh model.people }, searchPeople l (Select.query model.person), [] )

        ApplyAssign ->
            case Select.value model.person of
                Just id ->
                    let
                        ( modal, cmd ) =
                            Modal.close model.modal

                        ( next, ask, outs ) =
                            update ctx (Ask "assign" (Just id)) { model | modal = modal }
                    in
                    ( next, Cmd.batch [ Cmd.map ModalMsg cmd, ask ], outs )

                Nothing ->
                    ( { model | missing = True }, Klar.focus "bulk-person" Focused, [] )

        Focused ->
            ( model, Cmd.none, [] )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        Confirmed ->
            case model.pending of
                Just pending ->
                    send ctx { model | confirm = ConfirmDialog.setBusy model.confirm } pending.request

                Nothing ->
                    ( model, Cmd.none, [] )

        BulkDone (Ok result) ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm

                action =
                    Maybe.map .action model.pending |> Maybe.withDefault "ack"

                cleared =
                    (ServerList.mapTable Table.clearSelection model.list).state

                ( next, listCmd, outs ) =
                    follow ctx { model | confirm = confirm, pending = Nothing } (ServerList.refresh cleared)

                ( shown, resultCmd ) =
                    if List.isEmpty result.skipped then
                        -- the bulk bar went away with the selection
                        Modal.close model.result |> Tuple.mapSecond (Cmd.map ResultMsg >> (\closing -> Cmd.batch [ closing, Cmd.map ListMsg (ServerList.focus next.list) ]))

                    else
                        Modal.open "incidents" model.result |> Tuple.mapSecond (Cmd.map ResultMsg)
            in
            ( { next | result = shown, answer = Just ( action, result ) }
            , Cmd.batch [ Cmd.map ConfirmMsg cmd, listCmd, resultCmd ]
            , (if List.isEmpty result.skipped then
                [ Notify Theme.Success (Copy.bulkResult l action (List.length result.done) 0) ]

               else
                []
              )
                ++ PagesChanged
                :: outs
            )

        BulkDone (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else if ConfirmDialog.isOpen model.confirm then
                ( { model | confirm = ConfirmDialog.setFailed (Api.toProblem failure) model.confirm }, Cmd.none, [] )

            else
                ( { model | pending = Nothing }, Cmd.none, [ Notify Theme.Danger failure.message ] )

        ResultMsg inner ->
            Modal.update inner model.result |> (\( m, cmd ) -> ( { model | result = m }, Cmd.map ResultMsg cmd, [] ))

        CloseResult ->
            Modal.close model.result |> (\( m, cmd ) -> ( { model | result = m }, Cmd.map ResultMsg cmd, [] ))

        ResolveAnyway numbers ->
            send ctx { model | pending = Nothing } { action = "resolve", numbers = numbers, matching = Nothing, commanderId = Nothing, force = True }


askFirst : Model -> Pending -> ( Model, Cmd Msg, List Out )
askFirst model pending =
    let
        ( confirm, cmd ) =
            ConfirmDialog.open ("bulk-" ++ pending.action) model.confirm
    in
    ( { model | confirm = confirm, pending = Just pending }, Cmd.map ConfirmMsg cmd, [] )


send : Context -> Model -> Incidents.BulkRequest -> ( Model, Cmd Msg, List Out )
send ctx model request =
    ( { model | counter = model.counter + 1, pending = Just (pendingOf model request) }
    , Incidents.bulk (Settings.locale ctx.settings) (ctx.keySeed ++ "-bulk-" ++ String.fromInt model.counter) request BulkDone
    , []
    )


pendingOf : Model -> Incidents.BulkRequest -> Pending
pendingOf model request =
    case model.pending of
        Just p ->
            p

        Nothing ->
            { action = request.action, request = request, count = List.length request.numbers, words = "", picked = True }


searchPeople : Locale -> String -> Cmd Msg
searchPeople l q =
    Api.get l
        ("/users?active=1&pageSize=20&sort=name&dir=asc&q=" ++ Url.percentEncode q)
        (D.field "items" (D.list (D.map2 Select.option (D.field "id" D.int) (D.field "name" D.string))))
        (GotPeople q)


onlyIf : Bool -> a -> List a
onlyIf yes value =
    if yes then
        [ value ]

    else
        []


fields : Locale -> Context -> List (Rule.Field Row)
fields l ctx =
    [ Rule.choiceField "status" (Copy.statusColumn l) (List.map (\v -> { value = v, label = Copy.statusName l v }) [ "triggered", "acknowledged", "mitigated", "resolved" ]) .status
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "severity" (Copy.severityColumn l) (List.map (\v -> { value = v, label = Copy.severityName l v }) [ "sev1", "sev2", "sev3", "sev4" ]) .severity
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "service" (Copy.serviceColumn l) (List.map (\s -> { value = s.key, label = s.name }) ctx.services) (.service >> .key)
        |> Rule.withOperators [ Rule.Is ]
    , Rule.textField "commander" (Copy.commanderColumn l) (.commander >> Maybe.map .name >> Maybe.withDefault "")
    , Rule.dateField "opened" (Copy.openedColumn l) (.openedAt >> Date.fromPosix Time.utc >> Just)
    ]


columns : Context -> List (Table.Column Row Msg)
columns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId

        now =
            Signals.nowOf ctx.settings
    in
    [ Table.custom (id "number")
        (Copy.numberColumn l)
        (\row -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Incident row.number))) (Copy.label row.number))
        [ Table.width 100, Table.sortNumber (.number >> toFloat) ]
    , Table.badge (id "severity") (Copy.severityColumn l) (\row -> ( Cards.tone row.severity, Copy.severityName l row.severity )) [ Table.width 100 ]
    , Table.badge (id "status") (Copy.statusColumn l) (\row -> ( Cards.tone row.status, Copy.statusName l row.status )) [ Table.width 125 ]
    , Table.text (id "title") (Copy.titleColumn l) .title [ Table.minWidth 200 ]
    , Table.text (id "service") (Copy.serviceColumn l) (.service >> .name) [ Table.width 130 ]
    , Table.text (id "commander") (Copy.commanderColumn l) (.commander >> Maybe.map .name >> Maybe.withDefault (Copy.none l)) [ Table.width 125 ]
    , Table.text (id "opened") (Copy.openedColumn l) (.openedAt >> Ui.timeText ctx.settings) [ Table.width 140 ]
    , Table.text (id "duration")
        (Copy.durationColumn l)
        (\row -> Format.duration l (Time.posixToMillis (Maybe.withDefault now row.resolvedAt) - Time.posixToMillis row.openedAt))
        [ Table.width 110, Table.alignRight, Table.unsortable, Table.hiddenByDefault ]
    ]


bulkButtons : Context -> List (Html Msg)
bulkButtons ctx =
    let
        l =
            Settings.locale ctx.settings

        button action label =
            Button.view [ Button.small, Button.id ("bulk-" ++ action), Button.onClick (Ask action Nothing), Button.settings ctx.settings ] label
    in
    if ctx.can "incident.respond" then
        [ button "ack" (Copy.ackLabel l), button "resolve" (Copy.resolveLabel l) ]
            ++ (if ctx.can "incident.manage" then
                    [ Button.view [ Button.small, Button.id "bulk-assign", Button.onClick OpenAssign, Button.settings ctx.settings ] (Copy.assignCommander l) ]

                else
                    []
               )

    else
        []


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        csv =
            case model.last of
                Just request ->
                    Api.listUrl "/incidents/export.csv" { request | offset = 0 }

                Nothing ->
                    "/incidents/export.csv"
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.listTitle l)
            , PageHeader.subtitle (Copy.listLead l)
            , PageHeader.actions
                (List.filterMap identity
                    [ Just (Link.view [ Link.id "incidents-csv", Link.settings ctx.settings ] (Link.serverFile { url = "/api" ++ csv, fileName = "incidents.csv" }) (Copy.exportCsv l))
                    , if ctx.can "incident.declare" then
                        Just (Button.view [ Button.primary, Button.id "declare-incident", Button.href (Link.internal (Route.href Route.IncidentNew)), Button.settings ctx.settings ] (Locale.pick l { en = "Declare incident", nb = "Erklær hendelse" }))

                      else
                        Nothing
                    ]
                )
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 2, Layout.alignStart, Layout.wrap ]
                [ ServerList.viewSavedViews ListMsg [ SavedViews.label (Copy.viewsLabel l), SavedViews.settings ctx.settings ] model.list
                , ServerList.viewFilterBar ListMsg
                    [ FilterBar.fields (fields l ctx), FilterBar.ariaLabel (Copy.listAria l), FilterBar.settings ctx.settings ]
                    model.list
                ]
            , ServerList.viewTable ListMsg
                ([ Table.columns (columns ctx)
                 , Table.rowId Ids.int .number
                 , Table.rowLabel (.number >> Copy.label)
                 , Table.ariaLabel (Copy.listAria l)
                 , Table.searchable
                 , Table.searchPlaceholder (Copy.searchPlaceholder l)
                 , Table.onRowClick Open
                 , Table.columnChooser
                 , Table.settings ctx.settings
                 ]
                    ++ (case bulkButtons ctx of
                            [] ->
                                []

                            buttons ->
                                [ Table.bulkActions buttons ]
                       )
                )
                model.list
            ]
    , overlays = [ dialog ctx model, assignModal ctx model, resultModal ctx model ]
    }


{-| What was skipped and why, and the one refusal a person may overrule: resolve while an alert is firing.
-}
resultModal : Context -> Model -> Overlay Msg
resultModal ctx model =
    let
        l =
            Settings.locale ctx.settings

        ( action, result ) =
            Maybe.withDefault ( "ack", { done = [], skipped = [] } ) model.answer

        firing =
            List.filter (\s -> s.code == "alertStillFiring") result.skipped |> List.map .number
    in
    Modal.view ResultMsg
        [ Modal.footer
            (Button.view [ Button.id "bulk-result-close", Button.onClick CloseResult, Button.settings ctx.settings ] (Copy.close l)
                :: (if List.isEmpty firing then
                        []

                    else
                        [ Button.view [ Button.id "resolve-anyway", Button.danger, Button.onClick (ResolveAnyway firing), Button.settings ctx.settings ] (Copy.resolveAllAnyway l (List.length firing)) ]
                   )
            )
        , Modal.settings ctx.settings
        ]
        model.result
        (Copy.bulkResult l action (List.length result.done) (List.length result.skipped))
        [ ListItem.list [ ListItem.ariaLabel (Copy.skippedLabel l), ListItem.settings ctx.settings ]
            (result.skipped
                -- those that can be resolved anyway come first
                |> List.partition (\s -> s.code == "alertStillFiring")
                |> (\( open, rest ) -> open ++ rest)
                |> List.map (\s -> ListItem.content [ ListItem.secondary s.reason ] (Copy.label s.number))
            )
        ]


assignModal : Context -> Model -> Overlay Msg
assignModal ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Modal.view ModalMsg
        [ Modal.footer
            [ Button.view [ Button.primary, Button.id "assign-apply", Button.onClick ApplyAssign, Button.settings ctx.settings ] (Locale.pick l { en = "Assign", nb = "Velg" }) ]
        , Modal.settings ctx.settings
        ]
        model.modal
        (Copy.assignCommander l)
        [ Select.view PersonMsg
            [ Select.label (Copy.commander l)
            , Select.remote model.people
            , Select.serverSearch
            , Select.onRetry RetryPeople
            , Select.errorMaybe
                (if model.missing then
                    Just (Locale.pick l { en = "Choose a person.", nb = "Velg en person." })

                 else
                    Nothing
                )
            , Select.settings ctx.settings
            ]
            model.person
        ]


dialog : Context -> Model -> Overlay Msg
dialog ctx model =
    let
        l =
            Settings.locale ctx.settings

        pending =
            model.pending |> Maybe.withDefault { action = "ack", request = { action = "ack", numbers = [], matching = Nothing, commanderId = Nothing, force = False }, count = 0, words = "", picked = False }

        ( action, count ) =
            ( pending.action, pending.count )
    in
    ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message
            (if pending.picked then
                Copy.pickedAsk l (List.map Copy.label (List.sort pending.request.numbers))

             else
                Copy.bulkAsk l action count pending.words
            )
        , ConfirmDialog.confirmLabel (Copy.bulkConfirm l action count)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.onConfirm Confirmed
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (if pending.picked then
            Copy.pickedTitle l count

         else
            Copy.bulkTitle l action
        )
