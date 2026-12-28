module Page.Tenants exposing (Model, Msg, enter, fixedViews, init, overlays, reworded, update, view)

{-| The Tenants list: a `ServerList` whose query lives in the address
(`/tenants?sort=mrr&page=2`), with a filter bar on the server's filters, quick pills, saved
views (the person's own on the server, the ones everybody has are locked) and a bulk add or remove tag
through `ServerList.target`, and for staff who manage subscriptions a bulk Extend trial (S20).
-}

import Api
import Api.Tenants as Tenants exposing (Tenant)
import Context exposing (Context, Out(..))
import Copy
import Copy.Change as ChangeTexts
import Copy.Tenants as Texts
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.ExtendTrials as ExtendTrials
import Page.ListViews as ListViews
import Route
import Transport
import Ui


type alias Model =
    { list : ServerList.State Int Tenant
    , asked : Maybe ServerList.Request
    , views : ListViews.Model
    , tag : String
    , bulkBusy : Bool
    , keys : KlarApi.Keys
    , extend : ExtendTrials.Model
    }


type Msg
    = ListMsg (ServerList.Msg Tenant)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Tenant))
    | ViewsMsg ListViews.Msg
    | TagTyped String
    | BulkTag String
    | OpenTenant Int
    | BulkDone (KlarApi.Reply { changed : Int, total : Int })
    | OpenExtend
    | ExtendMsg ExtendTrials.Msg


{-| Nothing is asked until `enter`: the model is made before anyone is signed in.
-}
init : Model
init =
    { list = (ServerList.init "tenants" []).state
    , asked = Nothing
    , views = ListViews.init
    , tag = ""
    , bulkBusy = False
    , keys = KlarApi.keys ""
    , extend = ExtendTrials.init
    }


{-| The route was entered, or its address changed: put the list where the address says, and
load the saved views the first time. Every address goes to `ServerList.fromQueryString`,
the echo of the list's own `replaceUrl` too: the library asks for nothing when the address
says what its last step asked for.
-}
enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context query model =
    let
        ( views, viewsCmd ) =
            ListViews.open viewsSource context.settings context.keySeed model.views

        ( listed, cmd, out ) =
            follow context { model | views = views } (Context.openList context query model.list)
    in
    ( listed, Cmd.batch [ cmd, Cmd.map ViewsMsg viewsCmd ], out )


{-| The language changed after the page was opened: the fixed views get their names in the new one.
-}
reworded : Settings -> Model -> ( Model, Cmd Msg )
reworded settings model =
    if model.views.stored == Remote.NotAsked then
        ( model, Cmd.none )

    else
        ListViews.open viewsSource settings "" model.views
            |> Tuple.mapBoth (\views -> { model | views = views }) (Cmd.map ViewsMsg)


viewsSource : ListViews.Source
viewsSource =
    { list = "tenants", builtIn = fixedViews }


{-| The views everybody has: locked, and with a key that never changes, so a person who made one the
default finds it again whatever the language calls it.
-}
fixedViews : Locale -> List SavedView
fixedViews locale =
    [ Tenants.sharedView (Texts.quickTrials locale) "trials" "status=trial&sort=created&dir=desc"
    , Tenants.sharedView (Texts.quickSuspended locale) "suspended" "status=suspended"
    , Tenants.sharedView (Texts.viewTopMrr locale) "top-mrr" "status=active&sort=mrr&dir=desc"
    ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        follow context model (ServerList.update (ServerList.got request (Err failure)) model.list)

                Ok answer ->
                    follow context model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        ViewsMsg inner ->
            let
                answer =
                    ListViews.update viewsSource inner model.list model.views

                ( next, cmd, out ) =
                    follow context { model | views = answer.views } answer.step
            in
            ( next
            , Cmd.batch [ cmd, Cmd.map ViewsMsg answer.cmd ]
            , if answer.ended then
                [ SessionEnded ]

              else
                out
            )

        TagTyped text ->
            ( { model | tag = text }, Cmd.none, [] )

        BulkTag action ->
            bulk context action model

        OpenExtend ->
            ExtendTrials.open model.extend |> (\( next, cmd ) -> ( { model | extend = next }, Cmd.map ExtendMsg cmd, [] ))

        ExtendMsg inner ->
            let
                ( next, cmd, out ) =
                    ExtendTrials.update context (targetOf locale model) inner model.extend
            in
            if next.done then
                let
                    cleared =
                        (ServerList.mapTable Table.clearSelection model.list).state

                    ( listed, more, outMore ) =
                        follow context { model | extend = { next | done = False } } (ServerList.refresh cleared)
                in
                ( listed, Cmd.batch [ Cmd.map ExtendMsg cmd, more ], out ++ outMore )

            else
                ( { model | extend = next }, Cmd.map ExtendMsg cmd, out )

        OpenTenant id ->
            ( model, Cmd.none, [ Go (Route.href (Route.Tenant id)) ] )

        BulkDone reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | bulkBusy = False, keys = keys }
            in
            case result of
                Ok done ->
                    let
                        cleared =
                            (ServerList.mapTable Table.clearSelection model.list).state

                        ( next, cmd, out ) =
                            follow context { settled | tag = "" } (ServerList.refresh cleared)
                    in
                    -- the bulk bar goes, and what had the focus in it
                    ( next, Cmd.batch [ cmd, Cmd.map ListMsg (ServerList.focus next.list) ], Notify Theme.Success (Texts.bulkDone locale done) :: out )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else
                        ( settled, Cmd.none, [ Notify Theme.Danger (Api.message locale failure) ] )


{-| Adds or removes the typed tag on the selection: the ids picked, or every tenant the list's
query matches but the unticked ones (`matching` carries the list's parameters as in the address).
-}
bulk : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
bulk context action model =
    let
        locale =
            Settings.locale context.settings

        tag =
            String.trim model.tag

        target =
            targetOf locale model
    in
    case target of
        Just chosen ->
            if model.bulkBusy then
                ( model, Cmd.none, [] )

            else if String.isEmpty tag then
                ( model, Cmd.none, [ Notify Theme.Warning (Texts.tagMissing locale) ] )

            else
                let
                    ( keys, request ) =
                        Context.writeAnew context
                            { method = "POST", url = "/api/tenants/bulk", body = Just (Tenants.bulkBody { action = action, tag = tag } chosen) }
                            Tenants.bulkDecoder
                            model.keys
                in
                ( { model | bulkBusy = True, keys = keys }, Transport.send locale request BulkDone, [] )

        Nothing ->
            ( model, Cmd.none, [] )


{-| The rows a bulk action is for: the ids picked, or what the list's query matches but the unticked.
-}
targetOf : Locale -> Model -> Maybe Tenants.BulkTarget
targetOf locale model =
    case ( ServerList.target Ids.int model.list, model.asked ) of
        ( Just (ServerList.Picked ids), _ ) ->
            Just (Tenants.Ids ids)

        ( Just (ServerList.Matching m), Just request ) ->
            Just (Tenants.Matching (matching locale { request | query = m.query, rule = m.rule }) m.except)

        _ ->
            Nothing


{-| The dialogs, for `AppShell.overlays`.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    [ Overlay.map ExtendMsg (ExtendTrials.overlay context model.extend) ]


{-| The list's filters and search as the server's query parameters, without page and sort.
-}
matching : Locale -> ServerList.Request -> List ( String, String )
matching locale request =
    Tenants.listParams (fields locale) request
        ++ (if String.isEmpty (String.trim request.query.search) then
                []

            else
                [ ( "q", String.trim request.query.search ) ]
           )
        |> List.filter (\( _, value ) -> value /= "")


{-| The one place that turns a step of the list into commands and, when the step asked the
server, into the address that describes the list now. A step that changed the saved views
stores the person's own.
-}
follow : Context -> Model -> ServerList.Step Int Tenant -> ( Model, Cmd Msg, List Out )
follow context model step =
    let
        locale =
            Settings.locale context.settings

        ( views, viewsCmd ) =
            ListViews.keep viewsSource step.save model.views
    in
    ( { model
        | list = step.state
        , views = views
        , asked = List.head (List.reverse step.requests) |> Maybe.map Just |> Maybe.withDefault model.asked
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: Cmd.map ViewsMsg viewsCmd
            :: List.map
                (\request ->
                    Transport.send locale
                        (KlarApi.get (Api.listUrl "tenants" (Tenants.listParams (fields locale) request) request) (KlarApi.pageDecoder Tenants.tenantDecoder))
                        (Answered request)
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


{-| The quick pills: presets of the filter bar.
-}
quick : Locale -> List ( String, Rule.Rule )
quick locale =
    [ ( Texts.quickTrials locale, Rule.allOf [ Rule.is "status" "trial" ] )
    , ( Texts.quickSuspended locale, Rule.allOf [ Rule.is "status" "suspended" ] )
    , ( Texts.quickEnterprise locale, Rule.allOf [ Rule.is "plan" "enterprise" ] )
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


newTenantLink : Context -> List (Html Msg)
newTenantLink context =
    if Context.can context "tenant.create" then
        [ Button.view
            [ Button.primary
            , Button.id "tenants-new"
            , Button.icon Icon.plus
            , Button.href (Link.internal (Route.href Route.TenantNew))
            , Button.settings context.settings
            ]
            (Copy.newTenant (Settings.locale context.settings))
        ]

    else
        []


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
                , Button.href (Link.serverFile { url = Api.listUrl "tenants/export.csv" (Tenants.listParams (fields (Settings.locale context.settings)) request) request, fileName = "tenants.csv" })
                , Button.settings context.settings
                ]
                (Texts.exportCsv (Settings.locale context.settings))
            ]

        Nothing ->
            []


{-| The bulk bar's own part: the tag and the two actions, for those who may change tenants.
-}
bulkActions : Context -> Model -> List (Html Msg)
bulkActions context model =
    let
        locale =
            Settings.locale context.settings
    in
    if Context.can context "tenant.update" then
        [ TextInput.view
            [ TextInput.id "tenants-bulk-tag"
            , TextInput.label (Texts.bulkTag locale)
            , TextInput.labelHidden
            , TextInput.placeholder (Texts.bulkTag locale)
            , TextInput.size Theme.Small
            , TextInput.value model.tag
            , TextInput.onInput TagTyped
            , TextInput.onEnter (BulkTag "addTag")
            , TextInput.settings context.settings
            ]
        , Button.view
            [ Button.small
            , Button.id "tenants-bulk-add"
            , Button.loading model.bulkBusy
            , Button.onClick (BulkTag "addTag")
            , Button.settings context.settings
            ]
            (Texts.addTag locale)
        , Button.view
            [ Button.small
            , Button.secondary
            , Button.id "tenants-bulk-remove"
            , Button.ariaDisabled model.bulkBusy
            , Button.onClick (BulkTag "removeTag")
            , Button.settings context.settings
            ]
            (Texts.removeTag locale)
        ]
            ++ extendButton context

    else
        extendButton context


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header =
        Ui.pageHeader
            { title = Copy.tenants locale
            , subtitle = Texts.intro locale
            , actions =
                ListViews.view { label = Texts.viewsLabel, list = ListMsg, views = ViewsMsg } context.settings model.views model.list
                    :: newTenantLink context
                    ++ exportLink context model
            }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.quick (quick locale)
                , FilterBar.ariaLabel (Texts.filterBarLabel locale)
                , FilterBar.settings context.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                ([ Table.ariaLabel (Texts.tableLabel locale)
                 , Table.settings context.settings
                 , Table.columns (columns locale)
                 , Table.rowId Ids.int .id
                 , Table.searchable
                 , Table.searchPlaceholder (Texts.searchPlaceholder locale)
                 , Table.pageSizes [ 25, 50, 100 ]
                 , Table.onRowClick (\t -> OpenTenant t.id)
                 ]
                    ++ Ui.bulkActions (bulkActions context model)
                )
                model.list
            ]
    }


extendButton : Context -> List (Html Msg)
extendButton context =
    if Context.can context "subscription.manage" then
        [ Button.view
            [ Button.small
            , Button.secondary
            , Button.id "tenants-bulk-extend"
            , Button.onClick OpenExtend
            , Button.settings context.settings
            ]
            (ChangeTexts.bulkExtend (Settings.locale context.settings))
        ]

    else
        []
