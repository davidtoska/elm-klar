module Page.Tenants exposing (Model, Msg, enter, init, update, view)

{-| The Tenants list: a `ServerList` whose query lives in the address
(`/tenants?sort=mrr&page=2`), with a filter bar on the server's filters.
-}

import Api
import Api.Json as Json
import Api.Tenants as Tenants exposing (Tenant)
import Context exposing (Context, Out(..))
import Copy
import Copy.Tenants as Texts
import Html exposing (Html)
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Route
import Ui


type alias Model =
    { list : ServerList.State Int Tenant
    , shown : Maybe String
    , asked : Maybe ServerList.Request
    }


type Msg
    = ListMsg (ServerList.Msg Tenant)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer Tenant))


{-| Nothing is asked until `enter`: the model is made before anyone is signed in.
-}
init : Model
init =
    { list = (ServerList.init "tenants" []).state, shown = Nothing, asked = Nothing }


{-| The route was entered, or its address changed: put the list where the address says.

`shown` is the query the list last wrote into the address. The `replaceUrl` of `follow`
comes back through `AppShell.update` as a new address; before the first answer
`ServerList.fromQueryString` always asks again, and the new request makes the pending answer
old, so following that echo would ask and replace without end (the page stopped answering
after sign-in). An address that says what the list already shows is therefore left alone.

-}
enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    if model.shown == Just (ServerList.toQueryString step.state) then
        ( model, Cmd.none, [] )

    else
        follow context model step


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        follow context model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

                Ok answer ->
                    follow context model (ServerList.update (ServerList.got request (Ok answer)) model.list)


{-| The one place that turns a step of the list into commands and, when the step asked the
server, into the address that describes the list now.
-}
follow : Context -> Model -> ServerList.Step Int Tenant -> ( Model, Cmd Msg, List Out )
follow context model step =
    ( { model
        | list = step.state
        , shown =
            if List.isEmpty step.requests then
                model.shown

            else
                Just (ServerList.toQueryString step.state)
        , asked = List.head (List.reverse step.requests) |> Maybe.map Just |> Maybe.withDefault model.asked
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.request
                        { locale = Settings.locale context.settings
                        , method = "GET"
                        , path = Api.listUrl "tenants" (Tenants.listParams (fields (Settings.locale context.settings)) request) request
                        , key = ""
                        , body = Nothing
                        , decoder = Json.answer Tenants.tenantDecoder
                        , toMsg = Answered request
                        }
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (withQuery (ServerList.toQueryString step.state)) ]
    )


withQuery : String -> String
withQuery query =
    if String.isEmpty query then
        Route.href Route.Tenants

    else
        Route.href Route.Tenants ++ "?" ++ query


choices : (String -> String) -> List String -> List Rule.Choice
choices label values =
    List.map (\value -> { value = value, label = label value }) values


fields : Locale -> List (Rule.Field Tenant)
fields locale =
    let
        pick id label options read =
            Rule.choiceField id label options read |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ pick "status" (Texts.filterStatus locale) (choices (Copy.statusName locale) Tenants.statuses) .status
    , pick "plan" (Texts.filterPlan locale) (choices (Copy.planName locale) Tenants.plans) .planKey
    , pick "country" (Texts.filterCountry locale) (choices (Copy.country locale) Tenants.countries) .country
    , pick "region" (Texts.filterRegion locale) (choices (Texts.regionName locale) Tenants.regions) .region
    , Rule.textField "tag" (Texts.filterTag locale) (\t -> String.join "," t.tags)
        |> Rule.withOperators [ Rule.Is ]
    , Rule.dateField "created" (Texts.filterCreated locale) (\_ -> Nothing)
        |> Rule.withOperators [ Rule.OnOrAfter, Rule.OnOrBefore ]
    , Rule.numberField "mrr" (Texts.filterMrr locale) (\_ -> Nothing)
        |> Rule.withOperators [ Rule.GreaterOrEqual, Rule.LessOrEqual ]
    ]


columns : Locale -> List (Table.Column Tenant Msg)
columns locale =
    [ Table.text (Table.columnId "name")
        (Texts.colName locale)
        .name
        [ Table.minWidth 260
        , Table.cell
            (\t ->
                Layout.stack [ Layout.gap 0 ]
                    [ Text.strong t.name
                    , Text.caption t.slug
                    ]
            )
        ]
    , Table.badge (Table.columnId "status") (Texts.colStatus locale) (\t -> ( Ui.statusTone t.status, Copy.statusName locale t.status )) [ Table.width 150 ]
    , Table.text (Table.columnId "plan") (Texts.colPlan locale) (\t -> Copy.planName locale t.planKey) [ Table.width 120 ]
    , Table.text (Table.columnId "country") (Texts.colCountry locale) (\t -> Copy.country locale t.country) [ Table.unsortable, Table.width 140 ]
    , Table.int (Table.columnId "seats") (Texts.colSeats locale) .seats [ Table.alignRight, Table.width 100 ]
    , Table.money (Table.columnId "mrr") (Texts.colMrr locale) .mrr [ Table.width 140 ]
    , Table.dateTime (Table.columnId "created") (Texts.colCreated locale) .createdAt [ Table.width 170 ]
    , Table.dateTime (Table.columnId "lastActivity") (Texts.colLastActivity locale) .lastActivityAt [ Table.width 170 ]
    ]


{-| The CSV of every tenant the list's filters, search and sort match (not only this page): the
same query as the list, at `export.csv` (COMMON 1.18). Main loads `/api/` links as files.
-}
exportLink : Context -> Model -> List (Html Msg)
exportLink context model =
    case model.asked of
        Just request ->
            [ Button.view
                [ Button.secondary
                , Button.id "tenants-export"
                , Button.icon Icon.download
                , Button.href (Link.internal (Api.listUrl "tenants/export.csv" (Tenants.listParams (fields (Settings.locale context.settings)) request) request))
                , Button.settings context.settings
                ]
                (Texts.exportCsv (Settings.locale context.settings))
            ]

        Nothing ->
            []


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header =
        Ui.pageHeader { title = Copy.tenants locale, subtitle = Texts.intro locale, actions = exportLink context model }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.ariaLabel (Texts.filterBarLabel locale)
                , FilterBar.settings context.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (Texts.tableLabel locale)
                , Table.settings context.settings
                , Table.columns (columns locale)
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (Texts.searchPlaceholder locale)
                , Table.pageSizes [ 25, 50, 100 ]
                ]
                model.list
            ]
    }
