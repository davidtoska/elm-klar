module Page.Dashboard exposing (Model, Msg, enter, init, update, view)

{-| The staff dashboard (S3, S22): eight tiles, each with its own endpoint, its own `Remote` and
its own retry, so one failing tile leaves the others drawn; four charts, two of which open the
list they count; the attention list. The order of the sections follows the staff role.
-}

import Api
import Api.Dashboard as Dashboard exposing (Counts, Tile(..))
import Api.DashboardMore as More exposing (Attention, DeliverySeries, MrrSeries, MrrTile, Overdue, Requests, Signups, Webhooks)
import Context exposing (Context, Out(..))
import Copy
import Copy.Dashboard as MoreTexts
import Copy.Overview as Texts
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar.Alert as Alert
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Stat as Stat
import Page.DashboardCharts as Charts
import Route
import Ui
import Url


type alias Model =
    { tenants : Remote Counts
    , trials : Remote Counts
    , members : Remote Counts
    , invitations : Remote Counts
    , mrr : Remote MrrTile
    , overdue : Remote Overdue
    , webhooks : Remote Webhooks
    , requests : Remote Requests
    , mrrSeries : Remote MrrSeries
    , signups : Remote Signups
    , deliveries : Remote DeliverySeries
    , attention : Remote Attention
    }


{-| The parts beyond the four counts, each with its own request.
-}
type Part
    = PMrr
    | POverdue
    | PWebhooks
    | PRequests
    | PMrrSeries
    | PSignups
    | PDeliveries
    | PAttention


type Msg
    = Got Tile (Result Api.Failure Counts)
    | Retry Tile
    | Open Tile
    | GotMrr (Result Api.Failure MrrTile)
    | GotOverdue (Result Api.Failure Overdue)
    | GotWebhooks (Result Api.Failure Webhooks)
    | GotRequests (Result Api.Failure Requests)
    | GotMrrSeries (Result Api.Failure MrrSeries)
    | GotSignups (Result Api.Failure Signups)
    | GotDeliveries (Result Api.Failure DeliverySeries)
    | GotAttention (Result Api.Failure Attention)
    | RetryPart Part
    | RetryAll
    | OpenWebhooks
    | OpenOverdue
    | OpenStep Int
    | OpenDelivery Int


init : Model
init =
    { tenants = Remote.NotAsked
    , trials = Remote.NotAsked
    , members = Remote.NotAsked
    , invitations = Remote.NotAsked
    , mrr = Remote.NotAsked
    , overdue = Remote.NotAsked
    , webhooks = Remote.NotAsked
    , requests = Remote.NotAsked
    , mrrSeries = Remote.NotAsked
    , signups = Remote.NotAsked
    , deliveries = Remote.NotAsked
    , attention = Remote.NotAsked
    }


read : Tile -> Model -> Remote Counts
read tile model =
    case tile of
        ActiveTenants ->
            model.tenants

        TrialsEnding ->
            model.trials

        ActiveMembers ->
            model.members

        PendingInvitations ->
            model.invitations


write : Tile -> Remote Counts -> Model -> Model
write tile remote model =
    case tile of
        ActiveTenants ->
            { model | tenants = remote }

        TrialsEnding ->
            { model | trials = remote }

        ActiveMembers ->
            { model | members = remote }

        PendingInvitations ->
            { model | invitations = remote }


fetch : Context -> Tile -> Cmd Msg
fetch context tile =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = Dashboard.path tile
        , key = ""
        , body = Nothing
        , decoder = Dashboard.countsDecoder tile
        , toMsg = Got tile
        }


get : Context -> String -> Decoder a -> (Result Api.Failure a -> Msg) -> Cmd Msg
get context path decoder toMsg =
    Api.request { locale = Settings.locale context.settings, method = "GET", path = path, key = "", body = Nothing, decoder = decoder, toMsg = toMsg }


fetchPart : Context -> Part -> Cmd Msg
fetchPart context part =
    case part of
        PMrr ->
            get context "/api/dashboard/mrr" More.mrrDecoder GotMrr

        POverdue ->
            get context "/api/dashboard/overdue" More.overdueDecoder GotOverdue

        PWebhooks ->
            get context "/api/dashboard/webhooks" More.webhooksDecoder GotWebhooks

        PRequests ->
            get context "/api/dashboard/requests" More.requestsDecoder GotRequests

        PMrrSeries ->
            get context "/api/dashboard/mrrByPlan" More.mrrSeriesDecoder GotMrrSeries

        PSignups ->
            get context "/api/dashboard/signups" More.signupsDecoder GotSignups

        PDeliveries ->
            get context "/api/dashboard/deliveries14" More.deliveriesDecoder GotDeliveries

        PAttention ->
            get context "/api/attention" More.attentionDecoder GotAttention


parts : List Part
parts =
    [ PMrr, POverdue, PWebhooks, PRequests, PMrrSeries, PSignups, PDeliveries, PAttention ]


refreshPart : Part -> Model -> Model
refreshPart part model =
    case part of
        PMrr ->
            { model | mrr = Remote.refresh model.mrr }

        POverdue ->
            { model | overdue = Remote.refresh model.overdue }

        PWebhooks ->
            { model | webhooks = Remote.refresh model.webhooks }

        PRequests ->
            { model | requests = Remote.refresh model.requests }

        PMrrSeries ->
            { model | mrrSeries = Remote.refresh model.mrrSeries }

        PSignups ->
            { model | signups = Remote.refresh model.signups }

        PDeliveries ->
            { model | deliveries = Remote.refresh model.deliveries }

        PAttention ->
            { model | attention = Remote.refresh model.attention }


{-| Every visit asks for all of it again; what was drawn stays until the answer comes.
-}
enter : Context -> Model -> ( Model, Cmd Msg, List Out )
enter context model =
    let
        counted =
            List.foldl (\tile m -> write tile (Remote.refresh (read tile m)) m) model Dashboard.all
    in
    ( List.foldl refreshPart counted parts
    , Cmd.batch (List.map (fetch context) Dashboard.all ++ List.map (fetchPart context) parts)
    , []
    )


settled : Remote a -> Result Api.Failure a -> Remote a
settled remote result =
    Remote.settle remote (Result.mapError Api.toProblem result)


ended : Result Api.Failure a -> List Out
ended result =
    case result of
        Err failure ->
            if failure.status == 401 then
                [ SessionEnded ]

            else
                []

        Ok _ ->
            []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        Got tile result ->
            ( write tile (settled (read tile model) result) model, Cmd.none, ended result )

        Retry tile ->
            ( write tile (Remote.refresh (read tile model)) model, fetch context tile, [] )

        Open tile ->
            ( model, Cmd.none, [ Go (tileHref tile) ] )

        GotMrr result ->
            ( { model | mrr = settled model.mrr result }, Cmd.none, ended result )

        GotOverdue result ->
            ( { model | overdue = settled model.overdue result }, Cmd.none, ended result )

        GotWebhooks result ->
            ( { model | webhooks = settled model.webhooks result }, Cmd.none, ended result )

        GotRequests result ->
            ( { model | requests = settled model.requests result }, Cmd.none, ended result )

        GotMrrSeries result ->
            ( { model | mrrSeries = settled model.mrrSeries result }, Cmd.none, ended result )

        GotSignups result ->
            ( { model | signups = settled model.signups result }, Cmd.none, ended result )

        GotDeliveries result ->
            ( { model | deliveries = settled model.deliveries result }, Cmd.none, ended result )

        GotAttention result ->
            ( { model | attention = settled model.attention result }, Cmd.none, ended result )

        RetryPart part ->
            ( refreshPart part model, fetchPart context part, [] )

        RetryAll ->
            enter context model

        OpenWebhooks ->
            ( model, Cmd.none, [ Go (Route.href Route.Deliveries) ] )

        OpenOverdue ->
            ( model, Cmd.none, [ Go (invoicesWhere [ ( "overdue", "true" ) ]) ] )

        OpenStep step ->
            ( model, Cmd.none, [ Go (invoicesWhere [ ( "overdue", "true" ), ( "dunning", String.fromInt step ) ]) ] )

        OpenDelivery _ ->
            ( model, Cmd.none, [ Go (Route.href Route.Deliveries) ] )


{-| An address of a list that keeps its filter as a rule (the way the tenant overview links to
open invoices).
-}
listWhere : Route.Route -> List ( String, String ) -> String
listWhere route conditions =
    let
        condition ( field, value ) =
            "{\"type\":\"condition\",\"field\":\"" ++ field ++ "\",\"operator\":\"is\",\"values\":[\"" ++ value ++ "\"]}"

        rule =
            "{\"type\":\"group\",\"combinator\":\"all\",\"not\":false,\"children\":[" ++ String.join "," (List.map condition conditions) ++ "]}"
    in
    Route.href route ++ "?rule=" ++ Url.percentEncode rule


invoicesWhere : List ( String, String ) -> String
invoicesWhere =
    listWhere Route.Invoices


tileHref : Tile -> String
tileHref tile =
    case tile of
        ActiveTenants ->
            listWhere Route.Tenants [ ( "status", "active" ) ]

        TrialsEnding ->
            listWhere Route.Tenants [ ( "status", "trial" ) ]

        _ ->
            Route.href Route.Tenants



-- VIEW


viewTile : Context -> Model -> Tile -> Html Msg
viewTile context model which =
    let
        locale =
            Settings.locale context.settings

        label =
            case which of
                ActiveTenants ->
                    Texts.tileActiveTenants locale

                TrialsEnding ->
                    Texts.tileTrials locale

                ActiveMembers ->
                    Texts.tileMembers locale

                PendingInvitations ->
                    Texts.tileInvitations locale

        caption counts =
            case which of
                ActiveTenants ->
                    Texts.tileActiveCaption locale counts.other

                TrialsEnding ->
                    Texts.tileTrialsCaption locale counts.other

                ActiveMembers ->
                    Texts.tileMembersCaption locale counts.other

                PendingInvitations ->
                    Texts.tileInvitationsCaption locale counts.other

        icon =
            case which of
                ActiveTenants ->
                    Icon.building

                TrialsEnding ->
                    Icon.clock

                ActiveMembers ->
                    Icon.users

                PendingInvitations ->
                    Icon.mail
    in
    Stat.view
        [ Stat.label label
        , Stat.icon icon
        , Stat.id ("tile-" ++ Dashboard.path which)
        , Stat.settings context.settings
        , Stat.onClick (Open which)
        , Stat.onRetry (Retry which)
        , Stat.remote (read which model) (\counts -> [ Stat.int counts.main, Stat.caption (caption counts) ])
        ]


nok : Int -> Money.Money
nok minor =
    Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok)


{-| The sum of the last and the one before the last month of the MRR series, once it is there.
-}
mrrChange : Remote MrrSeries -> List (Stat.Attribute Msg)
mrrChange series =
    case Remote.toMaybe series of
        Just data ->
            let
                month index =
                    List.sum (List.filterMap (\s -> s.values |> List.drop index |> List.head) data.series)

                last =
                    List.length data.months - 1
            in
            if last >= 1 then
                [ Stat.moneyChange { current = nok (month last), previous = nok (month (last - 1)) } ]

            else
                []

        Nothing ->
            []


tiles : Context -> Model -> List (Html Msg)
tiles context model =
    let
        locale =
            Settings.locale context.settings

        successRate w =
            if w.deliveries == 0 then
                100

            else
                toFloat ((w.deliveries - w.failed) * 1000 // w.deliveries) / 10
    in
    [ Stat.view
        ([ Stat.label (MoreTexts.tileMrr locale)
         , Stat.icon Icon.creditCard
         , Stat.id "tile-mrr"
         , Stat.settings context.settings
         , Stat.onClick (Open ActiveTenants)
         , Stat.onRetry (RetryPart PMrr)
         , Stat.remote model.mrr (\m -> [ Stat.money (nok m.nokMinor), Stat.caption (MoreTexts.tileMrrCaption locale m.paying) ])
         ]
            ++ mrrChange model.mrrSeries
        )
    , viewTile context model ActiveTenants
    , viewTile context model TrialsEnding
    , Stat.view
        [ Stat.label (MoreTexts.tileOverdue locale)
        , Stat.icon Icon.fileText
        , Stat.id "tile-overdue"
        , Stat.settings context.settings
        , Stat.onClick OpenOverdue
        , Stat.onRetry (RetryPart POverdue)
        , Stat.lowerIsBetter
        , Stat.remote model.overdue (\o -> [ Stat.money (nok o.nokMinor), Stat.caption (MoreTexts.tileOverdueCaption locale o.count) ])
        ]
    , Stat.view
        [ Stat.label (MoreTexts.tileWebhooks locale)
        , Stat.icon Icon.send
        , Stat.id "tile-webhooks"
        , Stat.settings context.settings
        , Stat.onClick OpenWebhooks
        , Stat.onRetry (RetryPart PWebhooks)
        , Stat.remote model.webhooks
            (\w -> [ Stat.decimal 1 (successRate w), Stat.unit "%", Stat.caption (MoreTexts.tileWebhooksCaption locale w.failed w.deliveries) ])
        ]
    , Stat.view
        [ Stat.label (MoreTexts.tileRequests locale)
        , Stat.icon Icon.activity
        , Stat.id "tile-requests"
        , Stat.settings context.settings
        , Stat.onRetry (RetryPart PRequests)
        , Stat.remote model.requests (\r -> [ Stat.int r.last24h, Stat.caption (MoreTexts.tileRequestsCaption locale r.errors24h) ])
        ]
    , viewTile context model ActiveMembers
    , viewTile context model PendingInvitations
    ]


{-| The names of the parts whose last refresh failed and whose old figures are still drawn.
-}
staleNames : Model -> List String
staleNames model =
    List.concat
        [ Remote.staleIn "MRR" model.mrr
        , Remote.staleIn "overdue" model.overdue
        , Remote.staleIn "webhooks" model.webhooks
        , Remote.staleIn "requests" model.requests
        , Remote.staleIn "attention" model.attention
        , Remote.staleIn "MRR chart" model.mrrSeries
        , Remote.staleIn "signups" model.signups
        , Remote.staleIn "deliveries" model.deliveries
        ]


type Section
    = SAttention
    | STiles
    | SCharts (List String)


{-| What comes first follows the role: support starts with attention and webhook health,
billing with the overdue amount, an engineer with the deliveries.
-}
order : String -> List Section
order role =
    case role of
        "billing" ->
            [ STiles, SCharts [ "overdue", "mrr", "signups", "deliveries" ], SAttention ]

        "engineer" ->
            [ SCharts [ "deliveries" ], STiles, SAttention, SCharts [ "mrr", "overdue", "signups" ] ]

        _ ->
            [ SAttention, STiles, SCharts [ "deliveries", "overdue", "mrr", "signups" ] ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        settings =
            context.settings

        chart name =
            case name of
                "mrr" ->
                    Charts.mrrChart settings (RetryPart PMrrSeries) model.mrrSeries

                "signups" ->
                    Charts.signupsChart settings (RetryPart PSignups) model.signups

                "deliveries" ->
                    Charts.deliveriesChart settings (RetryPart PDeliveries) OpenDelivery model.deliveries

                _ ->
                    Charts.overdueChart settings (RetryPart POverdue) OpenStep model.overdue

        section s =
            case s of
                SAttention ->
                    Charts.attentionList settings (RetryPart PAttention) model.attention

                STiles ->
                    Layout.grid [ Layout.minColumn 220, Layout.gap 4 ] (tiles context model)

                SCharts names ->
                    Layout.grid [ Layout.minColumn 360, Layout.gap 4 ] (List.map chart names)
    in
    { header = Ui.pageHeader { title = Copy.dashboard locale, subtitle = Texts.dashboardIntro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (Alert.stale [ Alert.settings settings ] RetryAll (staleNames model)
                :: List.map section (order (Maybe.withDefault "" context.user.staffRole))
            )
    }
