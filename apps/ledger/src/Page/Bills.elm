module Page.Bills exposing (Model, Msg, enter, fixedViews, init, overlays, reworded, update, view)

{-| The bills (screen 34): four tiles, a `ServerList` with search, sort and page in the address, the
filters status, awaiting and due (`?status=submitted`, `?approver=me`, `?due=week`), three fixed views
beside the person's own (`?view=Awaiting my approval`), and "Approve selected" for whoever may
approve. A bulk approval is answered per bill: the refused ones are named with their reason.
-}

import Api.Bills exposing (Bill)
import Context exposing (Context)
import Copy
import Copy.Bills as B
import Copy.Customers as Words
import Copy.Lists as Lists
import Copy.PaymentRuns as P
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListFilters as ListFilters
import Page.ListKit as ListKit
import Page.ListViews as ListViews
import Route
import Transport
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { list : ServerList.State Int Bill
    , asked : Bool
    , views : ListViews.Model
    , summary : Remote Api.Bills.Summary
    , confirm : ConfirmDialog.State
    , pending : Maybe Pending
    , outcome : Maybe Api.Bills.BulkSummary
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


{-| What "approve selected" acts on: the request body, and how many bills when the page knows.
-}
type alias Pending =
    { body : Encode.Value
    , count : Maybe Int
    }


type Msg
    = ListMsg (ServerList.Msg Bill)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Bill))
    | ViewsMsg ListViews.Msg
    | GotSummary (Result Remote.Problem Api.Bills.Summary)
    | ReloadSummary
    | AskBulk
    | ConfirmBulk
    | CancelBulk
    | ConfirmMsg ConfirmDialog.Msg
    | Bulked (KlarApi.Reply Api.Bills.BulkSummary)
    | DismissOutcome


init : Model
init =
    { list = (ServerList.init "bills" []).state
    , asked = False
    , views = ListViews.init
    , summary = Remote.NotAsked |> Remote.refresh
    , confirm = ConfirmDialog.init "bill-bulk-dialog"
    , pending = Nothing
    , outcome = Nothing
    , keys = KlarApi.keys ""
    , openings = KlarApi.keys ""
    }


statuses : List String
statuses =
    [ "draft", "submitted", "approved", "paid", "rejected", "void" ]


paramSpecs : List ListFilters.Param
paramSpecs =
    [ { name = "status", accepts = \v -> List.member v statuses }
    , { name = "approver", accepts = \v -> v == "me" }
    , { name = "due", accepts = \v -> List.member v [ "overdue", "week" ] }
    ]


viewsSource : ListViews.Source
viewsSource =
    { list = "bills", builtIn = fixedViews }


{-| The views everybody has. They are not stored: the person's own come after them. The key says which
one is the person's default, whatever the language calls it.
-}
fixedViews : Locale -> List SavedViews.SavedView
fixedViews locale =
    let
        fixed key name rule =
            SavedViews.savedView name rule |> SavedViews.withKey key |> SavedViews.asLocked
    in
    [ fixed "awaiting-me" (B.awaitingMe locale) (Rule.allOf [ Rule.is "approver" "me" ])
    , fixed "due-this-week" (B.dueThisWeek locale) (Rule.allOf [ Rule.is "due" "week" ])
    , fixed "approved-unpaid" (B.approvedUnpaid locale) (Rule.allOf [ Rule.is "status" "approved" ])
    ]


loadSummary : Cmd Msg
loadSummary =
    Ui.get "/api/bills/summary" Api.Bills.summaryDecoder GotSummary


enter : Settings.Settings -> String -> String -> Model -> ( Model, Cmd Msg, Effect )
enter settings seed query start =
    let
        model =
            if start.asked then
                start

            else
                { start | keys = KlarApi.keys seed, openings = KlarApi.keys seed }

        first =
            ServerList.fromQueryString query model.list

        step =
            case ListFilters.legacyRule paramSpecs query of
                Just rule ->
                    if ListFilters.hasRule query then
                        first

                    else
                        let
                            second =
                                ServerList.setRule rule first.state
                        in
                        if List.isEmpty second.requests then
                            first

                        else
                            { second | cmd = Cmd.batch [ first.cmd, second.cmd ] }

                Nothing ->
                    first

        ( views, viewsCmd ) =
            ListViews.open viewsSource settings seed model.views

        ( next, cmd, effect ) =
            follow { model | views = views, summary = Remote.refresh model.summary }
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    ( next, Cmd.batch [ cmd, Cmd.map ViewsMsg viewsCmd, loadSummary ], effect )


{-| The language changed after the page was opened: the names of the fixed views come in the new one.
-}
reworded : Settings.Settings -> Model -> ( Model, Cmd Msg )
reworded settings model =
    if model.asked then
        ListViews.open viewsSource settings "" model.views
            |> Tuple.mapBoth (\views -> { model | views = views }) (Cmd.map ViewsMsg)

    else
        ( model, Cmd.none )


update : Settings.Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        ViewsMsg inner ->
            let
                answer =
                    ListViews.update viewsSource inner model.list model.views

                ( next, cmd, effect ) =
                    follow { model | views = answer.views } answer.step
            in
            ( next
            , Cmd.batch [ cmd, Cmd.map ViewsMsg answer.cmd ]
            , if answer.ended then
                Unauthorized

              else
                effect
            )

        GotSummary result ->
            let
                ( summary, effect ) =
                    Ui.settle model.summary result
            in
            ( { model | summary = summary }, Cmd.none, effect )

        ReloadSummary ->
            ( { model | summary = Remote.refresh model.summary }, loadSummary, NoEffect )

        AskBulk ->
            case bulkTarget model of
                Just pending ->
                    let
                        ( openings, keys ) =
                            KlarApi.newKeys model.openings

                        ( dialog, cmd ) =
                            ConfirmDialog.open "bill-bulk-approve" (ConfirmDialog.clearFailure model.confirm)
                    in
                    ( { model | confirm = dialog, pending = Just pending, keys = keys, openings = openings }, Cmd.map ConfirmMsg cmd, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        CancelBulk ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                closeDialog model

        ConfirmMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect )

        ConfirmBulk ->
            case ( model.pending, ConfirmDialog.isBusy model.confirm ) of
                ( Just pending, False ) ->
                    let
                        ( keys, request ) =
                            KlarApi.write { method = "POST", url = "/api/bills/bulk/approve", body = Just pending.body } Api.Bills.bulkDecoder model.keys
                    in
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }
                    , Transport.send (Settings.locale settings) request Bulked
                    , NoEffect
                    )

                _ ->
                    ( model, Cmd.none, NoEffect )

        Bulked reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok outcome ->
                    let
                        ( closed, closeCmd, _ ) =
                            closeDialog { model | keys = keys, outcome = Just outcome, summary = Remote.refresh model.summary }

                        cleared =
                            ServerList.mapTable Table.clearSelection closed.list

                        ( refreshed, listCmd, effect ) =
                            follow closed (ServerList.refresh cleared.state)
                    in
                    ( refreshed, Cmd.batch [ closeCmd, Cmd.map ListMsg cleared.cmd, listCmd, loadSummary ], effect )

                Err failure ->
                    ( { model | confirm = ConfirmDialog.setFailed failure model.confirm, keys = keys }, Cmd.none, Ui.unauthorized failure )

        DismissOutcome ->
            ( { model | outcome = Nothing }, Cmd.none, NoEffect )

        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )


closeDialog : Model -> ( Model, Cmd Msg, Effect )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.confirm
    in
    ( { model | confirm = dialog, pending = Nothing }, Cmd.map ConfirmMsg cmd, NoEffect )


{-| The bills ticked, or everything the list matches but the ones taken out again.
-}
bulkTarget : Model -> Maybe Pending
bulkTarget model =
    case ServerList.target Ids.int model.list of
        Just (ServerList.Picked ids) ->
            Just { body = Encode.object [ ( "ids", Encode.list Encode.int ids ) ], count = Just (List.length ids) }

        Just (ServerList.Matching { except }) ->
            Just
                { body = Encode.object [ ( "query", Encode.string (String.dropLeft 1 (Url.Builder.toQuery (filterParams model))) ), ( "except", Encode.list Encode.int except ) ]
                , count = Nothing
                }

        Nothing ->
            Nothing


filterParams : Model -> List Url.Builder.QueryParameter
filterParams model =
    let
        text =
            String.trim (ServerList.query model.list).search

        search =
            if String.isEmpty text then
                []

            else
                [ Url.Builder.string "q" text ]
    in
    search ++ List.map (\( name, value ) -> Url.Builder.string name value) (ListFilters.paramsOf paramSpecs (ServerList.rule model.list))


follow : Model -> ServerList.Step Int Bill -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( views, viewsCmd ) =
            ListViews.keep viewsSource step.save model.views

        ( state, cmd, effect ) =
            ListKit.followRule
                { path = "bills"
                , route = Route.Bills
                , params = ListFilters.paramsOf paramSpecs (ServerList.rule step.state)
                , decoder = Api.Bills.billDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, views = views, asked = model.asked || not (List.isEmpty step.requests) }
    , Cmd.batch [ cmd, Cmd.map ViewsMsg viewsCmd ]
    , effect
    )


fields : Locale -> List (Rule.Field Bill)
fields locale =
    [ Rule.choiceField "status"
        (Lists.status locale)
        (List.map (\s -> { value = s, label = B.statusName locale s }) statuses)
        (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "approver" (B.awaitingWho locale) [ { value = "me", label = B.myApproval locale } ] (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "due"
        (B.dueFilter locale)
        [ { value = "overdue", label = B.dueOverdue locale }, { value = "week", label = B.dueWeek locale } ]
        (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    ]


{-| The status as a badge: an unpaid bill past its due date says so.
-}
status : Locale -> Bill -> ( Theme.Tone, String )
status locale b =
    if b.overdue then
        ( Theme.Danger, B.dueOverdue locale )

    else
        ( case b.status of
            "approved" ->
                Theme.Info

            "paid" ->
                Theme.Success

            "submitted" ->
                Theme.Warning

            "rejected" ->
                Theme.Danger

            _ ->
                Theme.Neutral
        , B.statusName locale b.status
        )


exportUrl : Model -> String
exportUrl model =
    ListKit.exportUrl "bills" (ListFilters.paramsOf paramSpecs (ServerList.rule model.list)) model.list


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        mayApprove =
            Context.can context "bill.approve"

        awaitingMe =
            List.member ( "approver", "me" ) (ListFilters.paramsOf paramSpecs (ServerList.rule model.list))

        columns =
            [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 120, Table.cell (\b -> ListKit.link settings (Route.BillDetail b.id) b.number) ]
            , Table.text (Table.columnId "supplier") (B.supplier locale) .supplierName [ Table.minWidth 220 ]
            , Table.text (Table.columnId "billDate") (B.billDate locale) (\b -> Ui.date settings b.billDate) [ Table.width 130 ]
            , Table.text (Table.columnId "dueDate") (B.dueDate locale) (\b -> Ui.date settings b.dueDate) [ Table.width 130 ]
            , Table.money (Table.columnId "gross") (Lists.gross locale) .gross []
            , Table.badge (Table.columnId "status") (Lists.status locale) (status locale) [ Table.width 190 ]
            ]
    in
    ListKit.frame context
        { title = B.bills locale
        , intro = B.intro locale
        , actions =
            Button.view [ Button.secondary, Button.icon Icon.creditCard, Button.id "bill-pay-runs", Button.href (Link.internal (Route.href Route.PaymentRuns)), Button.settings settings ] (P.title locale)
                :: ListKit.newButton context "bill.enter" Route.BillNew (B.newBill locale)
        }
        (Layout.stack [ Layout.gap 3 ]
            [ tiles settings mayApprove model.summary
            , viewOutcome settings model.outcome
            , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ ListViews.view { label = Words.views, list = ListMsg, views = ViewsMsg } settings model.views model.list
                , Layout.spacer
                , Button.view
                    [ Button.secondary
                    , Button.small
                    , Button.icon Icon.download
                    , Button.id "bill-export"
                    , Button.href (Link.serverFile { url = exportUrl model, fileName = "bills.csv" })
                    , Button.settings settings
                    ]
                    (Words.exportCsv locale)
                ]
            , ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.settings settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                ([ Table.ariaLabel (B.label locale)
                 , Table.settings settings
                 , Table.columns columns
                 , Table.rowId Ids.int .id
                 , Table.searchable
                 , Table.searchPlaceholder (Lists.search locale)
                 , Table.pageSizes [ 25, 50, 100 ]
                 ]
                    ++ (if awaitingMe then
                            [ Table.noMatchState [ EmptyState.title (B.nothingWaits locale), EmptyState.description (B.nothingWaitsText locale) ] ]

                        else
                            []
                       )
                    ++ (if mayApprove then
                            [ Table.selectable
                            , Table.bulkActions
                                [ Button.view [ Button.small, Button.icon Icon.check, Button.id "bill-bulk-approve", Button.onClick AskBulk, Button.settings settings ] (B.approveSelected locale) ]
                            ]

                        else
                            []
                       )
                )
                model.list
            ]
        )


{-| What waits for the reader (only for whoever may approve), what is owed, and what is due.
-}
tiles : Settings.Settings -> Bool -> Remote Api.Bills.Summary -> Html Msg
tiles settings mayApprove summary =
    let
        locale =
            Settings.locale settings

        tile id label sum count query =
            Stat.view
                [ Stat.label label
                , Stat.id id
                , Stat.onRetry ReloadSummary
                , Stat.remote summary
                    (\s ->
                        [ Stat.money (sum s)
                        , Stat.caption (B.tileCount locale (count s))
                        , Stat.href (Link.internal (Route.href Route.Bills ++ query))
                        ]
                    )
                , Stat.settings settings
                ]
    in
    Stat.row
        ((if mayApprove then
            [ tile "bill-tile-mine" (B.tileMine locale) .mineGross .mine "?approver=me" ]

          else
            []
         )
            ++ [ tile "bill-tile-owed" (B.tileOwed locale) .owed .owedCount "?status=approved"
               , tile "bill-tile-overdue" (B.tileOverdue locale) .overdue .overdueCount "?due=overdue"
               , tile "bill-tile-week" (B.tileWeek locale) .week .weekCount "?due=week"
               ]
        )


{-| What the last bulk approval did, with every refused bill by its number.
-}
viewOutcome : Settings.Settings -> Maybe Api.Bills.BulkSummary -> Html Msg
viewOutcome settings outcome =
    case outcome of
        Nothing ->
            Html.text ""

        Just o ->
            Alert.view
                [ Alert.tone
                    (if o.refused == 0 then
                        Theme.Success

                     else
                        Theme.Warning
                    )
                , Alert.title (B.bulkResult (Settings.locale settings) o.approved o.refused)
                , Alert.id "bill-bulk-result"
                , Alert.onDismiss DismissOutcome
                , Alert.settings settings
                ]
                (o.results |> List.filter (not << .ok) |> List.map (\r -> B.bulkRow r.number r.message) |> String.join " ")


overlays : Settings.Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (B.bulkText locale)
        , ConfirmDialog.confirmLabel (B.approveNow locale)
        , ConfirmDialog.cancelLabel (Copy.cancel locale)
        , ConfirmDialog.onConfirm ConfirmBulk
        , ConfirmDialog.onCancel CancelBulk
        , ConfirmDialog.settings settings
        ]
        model.confirm
        (case Maybe.andThen .count model.pending of
            Just n ->
                B.approveTitle locale n

            Nothing ->
                B.approveAll locale
        )
    ]
