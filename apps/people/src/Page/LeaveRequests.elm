module Page.LeaveRequests exposing (Model, Msg, init, refresh, update, view)

{-| Leave requests (screen 13): a `ServerList` of the requests the person may see (their own,
their reports', or everyone's), with a filter bar, saved views kept on the server (three are
shared and locked) and a bulk approve whose answer names every row that was refused and why.
The list is in the address, the active view too (`?view=Rejected`).
-}

import Api
import Api.Leave as Leave exposing (BulkRow, Request)
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy.Leave as C
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListViews as ListViews
import Route
import Ui


{-| `event` is the newest thing that had happened when the list was read; it goes back with a decision on
many, so that "approve all that match" is another write when something has come in between.
-}
type alias Model =
    { list : ServerList.State Int Request
    , views : ListViews.Model
    , busy : Bool
    , last : Maybe ServerList.Request
    , event : Int
    , outcome : Maybe ( Theme.Tone, String )
    , keys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Request)
    | Answered ServerList.Request (Result Remote.Problem ( Int, ServerList.Answer Request ))
    | ViewsMsg ListViews.Msg
    | ApproveSelected
    | ExportCsv
    | Bulk (KlarApi.Reply (List BulkRow))
    | Open Request
    | DismissOutcome
    | NoOp


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        ( views, viewsCmd ) =
            ListViews.init ctx "leave"

        start =
            { list = (ServerList.init "leave-requests" []).state
            , views = views
            , busy = False
            , last = Nothing
            , event = 0
            , outcome = Nothing
            , keys = Context.keys ctx "leave-requests"
            }

        ( model, cmd, outs ) =
            follow ctx start (ServerList.fromQueryString query start.list)
    in
    ( model, Cmd.batch [ cmd, Cmd.map ViewsMsg viewsCmd ], outs )


{-| The ticker saw a change: the list asks again; its rows and selection stay.
-}
refresh : Context -> Model -> ( Model, Cmd Msg )
refresh ctx model =
    let
        ( next, cmd, _ ) =
            follow ctx model (ServerList.refresh model.list)
    in
    ( next, cmd )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Answered request result ->
            let
                remembered =
                    { model | last = Just request, event = result |> Result.map Tuple.first |> Result.withDefault model.event }
            in
            if Ui.expired result then
                ( remembered, Cmd.none, [ SessionEnded ] )

            else
                follow ctx remembered (ServerList.update (ServerList.got request (Result.map Tuple.second result)) remembered.list)

        ViewsMsg inner ->
            let
                { views, cmd, step, ended } =
                    ListViews.update ctx inner model.list model.views

                ( next, stepCmd, outs ) =
                    follow ctx { model | views = views } step
            in
            ( next
            , Cmd.batch [ Cmd.map ViewsMsg cmd, stepCmd ]
            , if ended then
                SessionEnded :: outs

              else
                outs
            )

        ExportCsv ->
            -- the same filters as the list; the server answers a file and the page stays
            case model.last of
                Just request ->
                    ( model, Api.download (String.replace "/api/leave/requests?" "/api/leave/requests/export.csv?" (requestUrl ctx request)), [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        ApproveSelected ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                case ( ServerList.target Ids.int model.list, model.last ) of
                    ( Just (ServerList.Picked ids), _ ) ->
                        postBulk ctx model ids

                    ( Just (ServerList.Matching { query, rule, except }), Just request ) ->
                        -- "Select all N matching": the server applies the filter itself.
                        postMatching ctx model (requestUrl ctx { request | query = query, rule = rule }) except

                    _ ->
                        ( model, Cmd.none, [] )

        Bulk reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok rows ->
                    let
                        ( cleared, clearCmd, outs ) =
                            follow ctx { model | busy = False, keys = keys, outcome = Just (outcomeOf ctx rows) } (ServerList.mapTable Table.clearSelection model.list)

                        ( refreshed, refreshCmd, _ ) =
                            follow ctx cleared (ServerList.refresh cleared.list)
                    in
                    -- the button goes away with the selection
                    ( refreshed, Cmd.batch [ clearCmd, refreshCmd, Klar.focus "bulk-outcome" NoOp ], InboxStale :: outs )

                Err failure ->
                    let
                        said =
                            { model | busy = False, keys = keys, outcome = Just ( Theme.Danger, Ui.explain (Ui.lang ctx) failure ) }
                    in
                    if Ui.expired result then
                        ( said, Cmd.none, [ SessionEnded ] )

                    else
                        -- some of them may be decided all the same: the list as it is now
                        follow ctx said (ServerList.refresh said.list)

        Open request ->
            ( model, Nav.pushUrl ctx.key (Route.href (Route.LeaveRequest request.id)), [] )

        DismissOutcome ->
            ( { model | outcome = Nothing }, Cmd.none, [] )

        NoOp ->
            ( model, Cmd.none, [] )


postBulk : Context -> Model -> List Int -> ( Model, Cmd Msg, List Out )
postBulk ctx model ids =
    if List.isEmpty ids then
        ( model, Cmd.none, [] )

    else
        sendBulk ctx model [ ( "ids", E.list E.int ids ) ]


{-| Every request the list shows for this address, except the ones taken out: the server
reads the filter from the query string and decides the rows itself, so no id travels.
-}
postMatching : Context -> Model -> String -> List Int -> ( Model, Cmd Msg, List Out )
postMatching ctx model url except =
    sendBulk ctx
        model
        [ ( "matching"
          , E.object
                [ ( "query", E.string (queryOf url) )
                , ( "except", E.list E.int except )
                ]
          )
        ]


{-| What follows the ? of an address.
-}
queryOf : String -> String
queryOf url =
    String.split "?" url |> List.drop 1 |> String.join "?"


sendBulk : Context -> Model -> List ( String, E.Value ) -> ( Model, Cmd Msg, List Out )
sendBulk ctx model target =
    let
        payload =
            E.object (target ++ [ ( "approve", E.bool True ), ( "comment", E.string "" ), ( "event", E.int model.event ) ])

        ( keys, cmd ) =
            Api.write (Ui.lang ctx) { method = "POST", url = "/api/leave/requests/bulk/decision", body = Just payload } Leave.bulkDecoder Bulk model.keys
    in
    ( { model | busy = True, keys = keys, outcome = Nothing }, cmd, [] )


remoteMaybe : Remote a -> Maybe a
remoteMaybe =
    Remote.toMaybe


{-| Two lines: how many were approved, and for each refusal the person and the reason.
-}
outcomeOf : Context -> List BulkRow -> ( Theme.Tone, String )
outcomeOf ctx rows =
    let
        done =
            List.filter .ok rows

        refused =
            List.filter (\r -> not r.ok) rows

        reasons =
            refused |> List.map (\r -> "#" ++ String.fromInt r.id ++ ": " ++ reason ctx r.code) |> String.join "; "
    in
    if List.isEmpty refused then
        ( Theme.Success, String.fromInt (List.length done) ++ Ui.pick ctx " godkjent." " approved." )

    else
        ( Theme.Warning
        , String.fromInt (List.length done)
            ++ Ui.pick ctx " godkjent, " " approved, "
            ++ String.fromInt (List.length refused)
            ++ Ui.pick ctx " avslått. " " refused. "
            ++ reasons
        )


reason : Context -> String -> String
reason ctx code =
    case code of
        "notPending" ->
            Ui.pick ctx "allerede avgjort" "already decided"

        "ownRequest" ->
            Ui.pick ctx "din egen søknad" "your own request"

        "notYourTurn" ->
            Ui.pick ctx "ikke din tur ennå" "not your turn yet"

        "alreadyDecided" ->
            Ui.pick ctx "du har allerede avgjort den" "you have already decided it"

        "notFound" ->
            Ui.pick ctx "finnes ikke" "not found"

        "forbidden" ->
            Ui.pick ctx "du er ikke godkjenner" "you are not an approver"

        other ->
            other


follow : Context -> Model -> ServerList.Step Int Request -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    let
        ( views, saving ) =
            ListViews.keep ctx step.save model.views
    in
    ( { model | list = step.state, views = views }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: Cmd.map ViewsMsg saving :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ ReplaceQuery (ServerList.toQueryString step.state) ]
    )


requestUrl : Context -> ServerList.Request -> String
requestUrl ctx request =
    let
        known =
            fieldsOf (Ui.lang ctx)

        renamed =
            Api.choiceParams known [ "status", "type", "waiting", "certificate" ] request
                |> List.map
                    (\( name, value ) ->
                        if name == "waiting" then
                            ( "waitingFor", value )

                        else
                            ( name, value )
                    )
    in
    Api.listUrl "leave/requests" (renamed ++ Api.rangeParams "start" request) request


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Ui.lang ctx) (requestUrl ctx request) answerDecoder (Answered request)


answerDecoder : D.Decoder ( Int, ServerList.Answer Request )
answerDecoder =
    D.map3 (\event rows total -> ( event, { rows = rows, total = Just total } ))
        (D.field "event" D.int)
        (D.field "items" (D.list Leave.requestDecoder))
        (D.field "total" D.int)



-- View


fieldsOf : Locale.Locale -> List (Rule.Field Request)
fieldsOf lang =
    let
        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        only =
            Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]

        choices labelOf values =
            List.map (\v -> { value = v, label = labelOf v }) values
    in
    [ Rule.bareField "status" (pick "Status" "Status") (Rule.choiceKind (choices (C.statusLabel lang) [ "pending", "approved", "rejected", "cancelled" ])) |> only
    , Rule.bareField "type" (pick "Type" "Type") (Rule.choiceKind (choices (C.kindName lang) [ "vacation", "sick", "care", "parental", "unpaid" ])) |> only
    , Rule.bareField "waiting" (pick "Venter på" "Waiting for") (Rule.choiceKind [ { value = "me", label = pick "Meg" "Me" } ]) |> Rule.withOperators [ Rule.Is ]
    , Rule.bareField "certificate" (pick "Sykmelding" "Certificate") (Rule.choiceKind [ { value = "missing", label = pick "Mangler" "Missing" } ]) |> Rule.withOperators [ Rule.Is ]
    , Rule.bareField "start" (pick "Første dag" "First day") Rule.dateKind |> Rule.withOperators [ Rule.Between ]
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t "Fraværssøknader" "Leave requests")
            , PageHeader.subtitle (ServerList.total model.list |> Maybe.map (\n -> Ui.count ctx n ( "søknad", "søknader" ) ( "request", "requests" )) |> Maybe.withDefault "")
            , PageHeader.actions
                (if Ui.can ctx "export.csv" then
                    [ Button.view [ Button.secondary, Button.small, Button.id "export-csv", Button.icon Icon.download, Button.onClick ExportCsv, Button.settings ctx.settings ] (t "Last ned CSV" "Download CSV") ]

                 else
                    []
                )
            ]
        , case model.outcome of
            Just ( tone, text ) ->
                Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss DismissOutcome, Alert.id "bulk-outcome", Alert.settings ctx.settings ] text

            Nothing ->
                Html.text ""
        , Layout.row [ Layout.gap 3, Layout.alignCenter ]
            [ ListViews.view ctx { list = ListMsg, views = ViewsMsg } model.views model.list ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf lang)
            , FilterBar.settings ctx.settings
            , FilterBar.ariaLabel (t "Fraværssøknader" "Leave requests")
            ]
            model.list
        , ServerList.viewTable ListMsg
            ([ Table.rowId Ids.int .id
             , Table.rowLabel (\r -> r.employeeName ++ ", " ++ C.kindName lang r.code)
             , Table.columns
                [ Table.text (Table.columnId "person") (t "Person" "Person") .employeeName [ Table.cell (personCell ctx), Table.width 220 ]
                , Table.text (Table.columnId "type") (t "Type" "Type") (\r -> C.kindName lang r.code) [ Table.width 170 ]
                , Table.text (Table.columnId "start") (t "Periode" "Period") (\r -> C.period lang r) [ Table.minWidth 260, Table.wrap ]
                , Table.text (Table.columnId "days") (t "Dager" "Days") (\r -> C.amount lang r.amountC) [ Table.alignRight, Table.width 110 ]
                , Table.status (Table.columnId "status") (t "Status" "Status") (\r -> ( Ui.statusTone r.status, C.statusLabel lang r.status )) []
                ]
             , Table.onRowClick Open
             , Table.searchable
             , Table.searchPlaceholder (t "Søk etter person" "Search by person")
             , Table.pageSizes [ 25, 50, 100 ]
             , Table.settings ctx.settings
             , Table.ariaLabel (t "Fraværssøknader" "Leave requests")
             , Table.emptyState [ EmptyState.title (t "Ingen søknader" "No requests"), EmptyState.description (t "Ingen søknader passer til filteret." "No requests match the filter.") ]
             ]
                ++ (if ctx.can "leave.approve" then
                        [ Table.selectable
                        , Table.bulkActions
                            [ Button.view [ Button.small, Button.id "bulk-approve", Button.icon Icon.check, Button.loading model.busy, Button.onClick ApproveSelected, Button.settings ctx.settings ] (t "Godkjenn valgte" "Approve selected") ]
                        ]

                    else
                        []
                   )
            )
            model.list
        ]


personCell : Context -> Request -> Html Msg
personCell ctx r =
    Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.LeaveRequest r.id))) r.employeeName
