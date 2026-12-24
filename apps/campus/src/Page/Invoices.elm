module Page.Invoices exposing (Model, Msg, enter, init, update, view)

{-| Screen 36, the invoices (S30): the sums of every match per currency, never added together, over a list
that searches, sorts and filters on the server. The selected drafts are issued together.
-}

import Api
import Api.Fees as Data exposing (Invoice, Totals)
import Api.Json
import Context exposing (Context)
import Copy.Fees as Words
import Html exposing (Html)
import Html.Attributes as Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { list : ServerList.State Int Invoice
    , asked : Maybe Filters
    , filters : Filters
    , totals : Remote (List Totals)
    , issuing : Bool
    , problem : Maybe String
    , keys : Api.Keys
    }


type alias Filters =
    { show : String, currency : String }


type Msg
    = ListMsg (ServerList.Msg Invoice)
    | Answered ServerList.Request (Result Api.Failure ( ServerList.Answer Invoice, List Totals ))
    | Show String
    | InCurrency String
    | IssueSelected
    | RemindSelected
    | Reminded (Result Api.Failure ( Int, Int ))
    | Issued (Result Api.Failure ( Int, Int ))


init : String -> Model
init nonce =
    { list = (ServerList.init "invoices" []).state
    , asked = Nothing
    , filters = { show = "", currency = "" }
    , totals = Remote.Loading
    , issuing = False
    , problem = Nothing
    , keys = Api.initKeys nonce
    }


{-| The choice in the bar is one word; in the address and to the server it is the filter it stands for.
-}
params : Filters -> List ( String, String )
params f =
    List.filter (\( _, v ) -> v /= "")
        [ ( "overdue"
          , if f.show == "overdue" then
                "true"

            else
                ""
          )
        , ( "status"
          , case f.show of
                "open" ->
                    "issued,partly_paid"

                "overdue" ->
                    ""

                other ->
                    other
          )
        , ( "currency", f.currency )
        ]


fromQuery : String -> Filters
fromQuery query =
    let
        has part =
            List.member part (String.split "&" (String.replace "%2C" "," query))
    in
    { show =
        if has "overdue=true" then
            "overdue"

        else if has "status=issued,partly_paid" then
            "open"

        else
            [ "draft", "paid", "void" ] |> List.filter (\s -> has ("status=" ++ s)) |> List.head |> Maybe.withDefault ""
    , currency = [ "NOK", "EUR" ] |> List.filter (\c -> has ("currency=" ++ c)) |> List.head |> Maybe.withDefault ""
    }


enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        synced =
            { model | filters = fromQuery query }

        step =
            ServerList.fromQueryString query model.list
    in
    follow context
        synced
        (if List.isEmpty step.requests && model.asked /= Just synced.filters then
            ServerList.refresh model.list

         else
            step
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        refilter filters =
            follow context { model | filters = filters, problem = Nothing } (ServerList.refresh model.list)

        old =
            model.filters
    in
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request (Result.map Tuple.first result) model.list of
                Just step ->
                    follow context
                        { model
                            | totals =
                                case result of
                                    Ok ( _, totals ) ->
                                        Remote.Loaded totals

                                    Err _ ->
                                        model.totals
                        }
                        step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        Show value ->
            refilter { old | show = value }

        InCurrency value ->
            refilter { old | currency = value }

        IssueSelected ->
            case ( model.issuing, ServerList.target Ids.int model.list ) of
                ( False, Just (ServerList.Picked ids) ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey model.keys
                    in
                    ( { model | issuing = True, keys = keys, problem = Nothing }
                    , Api.request
                        { language = Context.language context.settings
                        , method = "POST"
                        , path = "/api/invoices/issue"
                        , key = key
                        , body = Just (Encode.object [ ( "ids", Encode.list Encode.int ids ) ])
                        , decoder = Decode.map2 Tuple.pair (Decode.field "issued" Decode.int) (Decode.field "skipped" Decode.int)
                        , toMsg = Issued
                        }
                    , NoEffect
                    )

                _ ->
                    ( model, Cmd.none, NoEffect )

        RemindSelected ->
            case ( model.issuing, ServerList.target Ids.int model.list ) of
                ( False, Just target ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey model.keys

                        ( query, body ) =
                            case target of
                                ServerList.Picked ids ->
                                    ( "", [ ( "ids", Encode.list Encode.int ids ) ] )

                                ServerList.Matching matching ->
                                    ( Url.Builder.toQuery (List.map (\( name, value ) -> Url.Builder.string name value) (( "q", String.trim matching.query.search ) :: params model.filters))
                                    , [ ( "matching", Encode.bool True ), ( "except", Encode.list Encode.int matching.except ) ]
                                    )
                    in
                    ( { model | issuing = True, keys = keys, problem = Nothing }
                    , Api.request
                        { language = Context.language context.settings
                        , method = "POST"
                        , path = "/api/invoices/remind" ++ query
                        , key = key
                        , body = Just (Encode.object body)
                        , decoder = Decode.map2 Tuple.pair (Decode.field "sent" Decode.int) (Decode.field "recentlyReminded" Decode.int)
                        , toMsg = Reminded
                        }
                    , NoEffect
                    )

                _ ->
                    ( model, Cmd.none, NoEffect )

        Reminded result ->
            let
                locale =
                    Settings.locale context.settings
            in
            written context
                (text locale "Purringer sendt" "Reminders sent")
                (\( sent, recent ) ->
                    String.fromInt sent
                        ++ text locale " sendt" " sent"
                        ++ (if recent > 0 then
                                ", " ++ String.fromInt recent ++ text locale " er purret de siste 14 dagene." " were reminded in the last 14 days."

                            else
                                "."
                           )
                )
                result
                model

        Issued result ->
            let
                locale =
                    Settings.locale context.settings
            in
            written context
                (text locale "Fakturaer utstedt" "Invoices issued")
                (\( issued, skipped ) ->
                    String.fromInt issued
                        ++ text locale " utstedt" " issued"
                        ++ (if skipped > 0 then
                                ", " ++ String.fromInt skipped ++ text locale " var ikke kladder." " were not drafts."

                            else
                                "."
                           )
                )
                result
                model


{-| The answer to a bulk action: the selection goes, the list is read again and a notice says how many.
-}
written : Context -> String -> (( Int, Int ) -> String) -> Result Api.Failure ( Int, Int ) -> Model -> ( Model, Cmd Msg, Effect )
written context title describe result model =
    let
        settled =
            { model | issuing = False, keys = Api.settleKey result model.keys }
    in
    case result of
        Ok counts ->
            let
                ( next, cmd, _ ) =
                    follow context settled (ServerList.refresh (ServerList.mapTable Table.clearSelection model.list).state)
            in
            ( next, cmd, Notice title (describe counts) )

        Err failure ->
            if failure.status == 401 then
                ( settled, Cmd.none, Unauthorized )

            else
                ( { settled | problem = Just failure.message }, Cmd.none, NoEffect )


follow : Context -> Model -> ServerList.Step Int Invoice -> ( Model, Cmd Msg, Effect )
follow context model step =
    ( { model
        | list = step.state
        , asked =
            if List.isEmpty step.requests then
                model.asked

            else
                Just model.filters
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Ui.get context.settings
                        (Api.listUrlWith "invoices" (params model.filters) request)
                        (Decode.map2 Tuple.pair (Api.Json.answer Data.invoiceDecoder) Data.totalsDecoder)
                        (Answered request)
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        NoEffect

      else
        ReplaceUrl (Route.href Route.Invoices ++ ListKit.queryOf (params model.filters) (ServerList.toQueryString step.state))
    )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


columns : Settings.Settings -> Locale -> List (Table.Column Invoice Msg)
columns settings locale =
    [ Table.text (Table.columnId "number")
        (text locale "Nummer" "Number")
        .number
        [ Table.width 150
        , Table.cell
            (\i ->
                ListKit.link settings
                    (Route.InvoiceDetail i.id)
                    (if i.number == "" then
                        text locale "Kladd " "Draft " ++ String.fromInt i.id

                     else
                        i.number
                    )
            )
        ]
    , Table.text (Table.columnId "student") (text locale "Elev" "Student") .student [ Table.minWidth 150 ]
    , Table.text (Table.columnId "guardian") (text locale "Betaler" "Payer") .guardian [ Table.minWidth 150, Table.unsortable ]
    , Table.badge (Table.columnId "status")
        "Status"
        (\i ->
            ( Words.tone i
            , if i.overdue then
                Words.overdue locale

              else
                Words.status locale i.status
            )
        )
        [ Table.width 115 ]
    , Table.text (Table.columnId "dueOn") (text locale "Forfall" "Due") (.dueOn >> Maybe.map (Ui.date settings) >> Maybe.withDefault "-") [ Table.width 115 ]
    , Table.money (Table.columnId "total") (text locale "Beløp" "Total") .total [ Table.width 130 ]
    , Table.money (Table.columnId "balance") (text locale "Rest" "Balance") .balance [ Table.width 130 ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        writes =
            Context.can context "fees.write"
    in
    ListKit.frame
        { title = text locale "Fakturaer" "Invoices"
        , intro = text locale "Skolepenger og andre krav. Beløp i to valutaer legges aldri sammen." "Tuition and other charges. Amounts in two currencies are never added."
        , actions =
            if writes then
                [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "invoice-new", Button.href (Link.internal (Route.href Route.InvoiceNew)), Button.settings settings ]
                    (text locale "Ny faktura" "New invoice")
                ]

            else
                []
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Stat.row (tiles settings locale model)
            , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ SegmentedControl.view
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label (text locale "Vis" "Show")
                    , SegmentedControl.id "invoice-show"
                    , SegmentedControl.options
                        (( "", text locale "Alle" "All" )
                            :: ( "draft", text locale "Kladder" "Drafts" )
                            :: ( "open", text locale "Åpne" "Open" )
                            :: ( "overdue", Words.overdue locale )
                            :: List.map (\s -> ( s, Words.status locale s )) [ "paid", "void" ]
                            |> List.map (\( value, label ) -> SegmentedControl.option value label)
                        )
                    , SegmentedControl.selected model.filters.show
                    , SegmentedControl.onChange Show
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label (text locale "Valuta" "Currency")
                    , SegmentedControl.id "invoice-currency"
                    , SegmentedControl.options
                        [ SegmentedControl.option "" (text locale "Alle" "All"), SegmentedControl.option "NOK" "NOK", SegmentedControl.option "EUR" "EUR" ]
                    , SegmentedControl.selected model.filters.currency
                    , SegmentedControl.onChange InCurrency
                    ]
                , Html.a
                    [ Attributes.href (Api.exportUrl "invoices/export.csv" (params model.filters) (ServerList.query model.list))
                    , Attributes.download ""
                    , Attributes.id "invoice-export"
                    ]
                    [ Html.text (text locale "Eksporter (CSV)" "Export (CSV)") ]
                ]
            , case model.problem of
                Just message ->
                    Alert.view [ Alert.id "invoice-problem", Alert.tone Theme.Danger, Alert.settings settings ] message

                Nothing ->
                    Html.text ""
            , ServerList.viewTable ListMsg
                ([ Table.ariaLabel (text locale "Fakturaer" "Invoices")
                 , Table.settings settings
                 , Table.columns (columns settings locale)
                 , Table.rowId Ids.int .id
                 , Table.searchable
                 , Table.searchPlaceholder (text locale "Søk etter nummer, KID, elev eller betaler" "Search by number, KID, student or payer")
                 , Table.pageSizes [ 25, 50, 100 ]
                 , Table.sortableColumns (List.map Table.columnId [ "number", "student", "status", "dueOn", "total", "balance" ])
                 , Table.emptyState [ EmptyState.title (text locale "Ingen fakturaer passer" "No invoices match") ]
                 ]
                    ++ (if writes && model.filters.show == "draft" then
                            [ Table.selectable
                            , Table.bulkActions
                                [ Button.view [ Button.primary, Button.small, Button.id "invoice-issue-selected", Button.loading model.issuing, Button.onClick IssueSelected, Button.settings settings ]
                                    (text locale "Utsted" "Issue")
                                ]
                            ]

                        else if writes && model.filters.show == "overdue" then
                            [ Table.selectable
                            , Table.bulkActions
                                [ Button.view [ Button.primary, Button.small, Button.id "invoice-remind-selected", Button.loading model.issuing, Button.onClick RemindSelected, Button.settings settings ]
                                    (text locale "Send purring" "Send reminder")
                                ]
                            ]

                        else
                            []
                       )
                )
                model.list
            ]
        )


tiles : Settings.Settings -> Locale -> Model -> List (Html Msg)
tiles settings locale model =
    case Remote.toMaybe model.totals of
        Nothing ->
            [ Stat.view [ Stat.label (text locale "Rest" "Balance"), Stat.remote model.totals (\_ -> []), Stat.settings settings ] ]

        Just totals ->
            List.concatMap
                (\t ->
                    let
                        code =
                            Money.currencyCode (Money.currencyOf t.total)
                    in
                    [ Stat.view [ Stat.id ("invoice-total-" ++ code), Stat.label (text locale "Fakturert, " "Invoiced, " ++ code), Stat.money t.total, Stat.settings settings ]
                    , Stat.view [ Stat.id ("invoice-balance-" ++ code), Stat.label (text locale "Åpent, " "Open, " ++ code), Stat.money t.balance, Stat.settings settings ]
                    ]
                )
                totals
