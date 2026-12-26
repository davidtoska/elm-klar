module Page.Deploys exposing (Model, Msg, init, update, urlChanged, view)

{-| Screen 9: what changed, anywhere. A `ServerList` of every deploy; a row opens a `Drawer` with a
`Compare` of two records, the 30 minutes before and after the deploy, the incidents it may have
caused, and Roll back behind a `ConfirmDialog`.
-}

import Api
import Api.Catalogue as Catalogue
import Api.Deploys as Deploys exposing (Feed, Impact, ImpactWindow)
import Context exposing (Context, Out(..))
import Copy.Catalogue as CatalogueCopy
import Copy.Deploys as Copy exposing (pick)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Compare as Compare
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Drawer as Drawer
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui


type alias Model =
    { list : ServerList.State Int Feed
    , drawer : Drawer.State
    , confirm : ConfirmDialog.State
    , shown : Maybe Feed
    , impact : Remote Impact
    , onlyDifferences : Bool
    , counter : Int
    }


type Msg
    = ListMsg (ServerList.Msg Feed)
    | GotDeploys ServerList.Request (Result Api.Failure (ServerList.Answer Feed))
    | GotViews (Result Api.Failure (List SavedViews.SavedView))
    | SavedViewsDone (Result Api.Failure ())
    | Open Feed
    | DrawerMsg Drawer.Msg
    | GotImpact Int (Result Api.Failure Impact)
    | OnlyDifferences Bool
    | RetryImpact
    | AskRollback
    | ConfirmMsg ConfirmDialog.Msg
    | RollbackConfirmed Int
    | RolledBack (Result Api.Failure ())


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        base =
            (ServerList.init "deploys" []).state

        asked =
            ServerList.fromQueryString query base

        step =
            if List.isEmpty asked.requests then
                ServerList.refresh asked.state

            else
                asked
    in
    let
        ( model, cmd, outs ) =
            follow ctx
                { list = base
                , drawer = Drawer.init "deploy-drawer"
                , confirm = ConfirmDialog.init "deploy-rollback-dialog"
                , shown = Nothing
                , impact = Remote.NotAsked
                , onlyDifferences = False
                , counter = 0
                }
                step
    in
    ( model, Cmd.batch [ cmd, loadViews ctx ], outs )


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    follow ctx model (ServerList.fromQueryString query model.list)


loadViews : Context -> Cmd Msg
loadViews ctx =
    Api.get (Settings.locale ctx.settings)
        "/saved-views/deploys"
        (D.list (D.oneOf [ D.map Just SavedViews.decoder, D.succeed Nothing ]) |> D.map (List.filterMap identity))
        GotViews


saveViews : Context -> Model -> List SavedViews.SavedView -> ( Model, Cmd Msg )
saveViews ctx model views =
    ( { model | counter = model.counter + 1 }
    , Api.send (Settings.locale ctx.settings)
        "PUT"
        "/saved-views/deploys"
        (ctx.keySeed ++ "-deploy-views-" ++ String.fromInt model.counter)
        (Just (E.list SavedViews.encode views))
        (D.succeed ())
        SavedViewsDone
    )


follow : Context -> Model -> ServerList.Step Int Feed -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    let
        ( kept, saveCmd ) =
            case step.save of
                Just views ->
                    saveViews ctx { model | list = step.state } views

                Nothing ->
                    ( { model | list = step.state }, Cmd.none )
    in
    ( kept
    , Cmd.batch (saveCmd :: Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ Replace ("/deploys?" ++ ServerList.toQueryString step.state) ]
    )


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Settings.locale ctx.settings)
        (Api.listUrl "/deploys" request)
        (Catalogue.answerDecoder Deploys.feedDecoder)
        (GotDeploys request)


loadImpact : Context -> Int -> Cmd Msg
loadImpact ctx id =
    Api.get (Settings.locale ctx.settings) ("/deploys/" ++ String.fromInt id ++ "/impact") Deploys.impactDecoder (GotImpact id)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        GotDeploys request (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

        GotDeploys request (Ok answer) ->
            follow ctx model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        GotViews (Ok views) ->
            follow ctx model (ServerList.setViews views model.list)

        GotViews (Err failure) ->
            ( model, Cmd.none, endIf (Api.endsSession failure) )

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
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, shown = Just row, impact = Remote.Loading }
            , Cmd.batch [ Cmd.map DrawerMsg cmd, loadImpact ctx row.id ]
            , []
            )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        GotImpact id result ->
            if Maybe.map .id model.shown /= Just id then
                ( model, Cmd.none, [] )

            else
                let
                    ( impact, ended ) =
                        Api.settle model.impact result
                in
                ( { model | impact = impact }, Cmd.none, endIf ended )

        OnlyDifferences on ->
            ( { model | onlyDifferences = on }, Cmd.none, [] )

        RetryImpact ->
            case model.shown of
                Just row ->
                    ( { model | impact = Remote.refresh model.impact }, loadImpact ctx row.id, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        AskRollback ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open "deploy-rollback" model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        RollbackConfirmed id ->
            ( { model | confirm = ConfirmDialog.setBusy model.confirm, counter = model.counter + 1 }
            , Api.send l "POST" ("/deploys/" ++ String.fromInt id ++ "/rollback") (ctx.keySeed ++ "-deploy-rollback-" ++ String.fromInt model.counter) Nothing (D.succeed ()) RolledBack
            , []
            )

        RolledBack (Ok ()) ->
            let
                ( confirm, confirmCmd ) =
                    ConfirmDialog.close model.confirm

                ( drawer, drawerCmd ) =
                    Drawer.close model.drawer

                ( next, listCmd, outs ) =
                    follow ctx { model | confirm = confirm, drawer = drawer } (ServerList.refresh model.list)
            in
            ( next
            , Cmd.batch [ Cmd.map ConfirmMsg confirmCmd, Cmd.map DrawerMsg drawerCmd, listCmd ]
            , Notify Theme.Success (pick l "Rolled back." "Rullet tilbake.") :: outs
            )

        RolledBack (Err failure) ->
            ( { model | confirm = ConfirmDialog.setFailed (Api.toProblem failure) model.confirm }, Cmd.none, endIf (Api.endsSession failure) )


endIf : Bool -> List Out
endIf ended =
    if ended then
        [ SessionEnded ]

    else
        []


fields : Locale -> Context -> List (Rule.Field Feed)
fields l ctx =
    [ Rule.choiceField "team" (CatalogueCopy.filterTeam l) (List.map (\t -> { value = t.key, label = t.name }) ctx.teams) .teamKey
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "service" (Copy.filterService l) (List.map (\s -> { value = s.key, label = s.name }) ctx.services) .serviceKey
        |> Rule.withOperators [ Rule.Is ]
    , Rule.textField "author" (Copy.filterAuthor l) .authorName
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "status"
        (Copy.statusColumn l)
        [ { value = "succeeded", label = CatalogueCopy.deployStatus l "succeeded" }, { value = "rolled_back", label = CatalogueCopy.deployStatus l "rolled_back" } ]
        .status
        |> Rule.withOperators [ Rule.Is ]
    ]


columns : Context -> List (Table.Column Feed Msg)
columns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    [ Table.custom (id "at") (Copy.timeColumn l) (\row -> Text.text (Ui.timeText ctx.settings row.at)) [ Table.width 190 ]
    , Table.custom (id "service")
        (Copy.serviceColumn l)
        (\row -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service row.serviceKey))) row.serviceName)
        [ Table.minWidth 160 ]
    , Table.text (id "version") (Copy.versionColumn l) .versionTag [ Table.width 110 ]
    , Table.text (id "author") (Copy.authorColumn l) .authorName [ Table.width 160 ]
    , Table.custom (id "status")
        (Copy.statusColumn l)
        (\row ->
            Layout.row [ Layout.gap 2 ]
                (Badge.view
                    [ Badge.tone
                        (if row.status == "rolled_back" then
                            Theme.Warning

                         else
                            Theme.Success
                        )
                    , Badge.settings ctx.settings
                    ]
                    (CatalogueCopy.deployStatus l row.status)
                    :: (if row.followedByFault then
                            [ Badge.view [ Badge.tone Theme.Danger, Badge.settings ctx.settings ] (Copy.followed l) ]

                        else
                            []
                       )
                )
        )
        [ Table.width 260, Table.unsortable ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.deploysTitle l)
            , PageHeader.subtitle (Copy.deploysLead l)
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 2, Layout.alignStart, Layout.wrap ]
                [ ServerList.viewSavedViews ListMsg [ SavedViews.label (Copy.viewsLabel l), SavedViews.settings ctx.settings ] model.list
                , ServerList.viewFilterBar ListMsg
                    [ FilterBar.fields (fields l ctx), FilterBar.ariaLabel (Copy.deploysAria l), FilterBar.settings ctx.settings ]
                    model.list
                ]
            , ServerList.viewTable ListMsg
                [ Table.columns (columns ctx)
                , Table.rowId Ids.int .id
                , Table.rowLabel (\row -> row.serviceName ++ " " ++ row.versionTag)
                , Table.ariaLabel (Copy.deploysAria l)
                , Table.searchable
                , Table.searchPlaceholder (Copy.searchDeploys l)
                , Table.onRowClick Open
                , Table.settings ctx.settings
                ]
                model.list
            ]
    , overlays = overlays ctx model
    }


type alias Record =
    { id : String, label : String, window : ImpactWindow }


{-| Both are in the list from the start, before a deploy is chosen: a closed drawer hears which row has the
focus, and gives it back there.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Settings.locale ctx.settings

        drawer attributes =
            Drawer.view DrawerMsg (Drawer.large :: Drawer.settings ctx.settings :: attributes) model.drawer

        confirm attributes =
            ConfirmDialog.view ConfirmMsg
                (ConfirmDialog.confirmLabel (Copy.rollbackLabel l) :: ConfirmDialog.tone Theme.Warning :: ConfirmDialog.settings ctx.settings :: attributes)
                model.confirm
                (Copy.rollbackLabel l)
    in
    case model.shown of
        Nothing ->
            [ drawer [] (Copy.deploysTitle l) [], confirm [] ]

        Just row ->
            let
                canRollBack =
                    ctx.can "service.edit" && row.status == "succeeded"

                -- the server's rule (403 notYourTeam): an administrator, or a member of the owning team
                owns =
                    ctx.user.role == "admin" || List.any (\t -> t.key == row.teamKey) ctx.user.teams

                owner =
                    if owns then
                        []

                    else
                        ctx.teams |> List.filter (\t -> t.key == row.teamKey) |> List.map (\t -> Text.muted (CatalogueCopy.ownedBy l t.name))
            in
            [ drawer
                [ Drawer.subtitle (Ui.timeText ctx.settings row.at)
                , Drawer.footer
                    (if canRollBack then
                        owner ++ [ Button.view [ Button.danger, Button.id "deploy-rollback", Button.disabled (not owns), Button.onClick AskRollback, Button.settings ctx.settings ] (Copy.rollbackLabel l) ]

                     else
                        []
                    )
                ]
                (row.serviceName ++ " " ++ row.versionTag)
                (drawerBody ctx model row)
            , confirm
                [ ConfirmDialog.message (Copy.rollbackConfirm l row.serviceName row.versionTag)
                , ConfirmDialog.onConfirm (RollbackConfirmed row.id)
                ]
            ]


drawerBody : Context -> Model -> Feed -> List (Html Msg)
drawerBody ctx model row =
    let
        l =
            Settings.locale ctx.settings

        records impact =
            [ { id = "before", label = Copy.before l, window = impact.before }
            , { id = "after", label = Copy.after l, window = impact.after }
            ]

        number places =
            Maybe.map (Format.decimal l places) >> Maybe.withDefault ""
    in
    [ Layout.stack [ Layout.gap 4 ]
        [ if String.isEmpty row.note then
            Text.text (CatalogueCopy.deployStatus l row.status)

          else
            Text.text row.note
        , Compare.viewRemote
            [ Compare.onlyDifferences model.onlyDifferences
            , Compare.onOnlyDifferences OnlyDifferences
            , Compare.onRetry RetryImpact
            , Compare.id "deploy-compare"
            , Compare.settings ctx.settings
            ]
            { ariaLabel = Copy.impactAria l
            , ids = Ids.string
            , id = .id
            , header = \r -> Html.text r.label
            , fields =
                [ Compare.text (pick l "Minutes of data" "Minutter med data") (.window >> .minutes >> String.fromInt)
                , Compare.text (pick l "Error rate (%)" "Feilrate (%)") (.window >> .errorRate >> number 2)
                , Compare.text (pick l "p95 latency (ms)" "p95-latens (ms)") (.window >> .p95 >> number 0)
                , Compare.text (pick l "Requests per minute" "Forespørsler per minutt") (.window >> .requests >> number 0)
                , Compare.text (pick l "CPU (%)" "CPU (%)") (.window >> .cpu >> number 1)
                ]
            }
            (Remote.map records model.impact)
        , incidents ctx model
        ]
    ]


incidents : Context -> Model -> Html Msg
incidents ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case Remote.toMaybe model.impact of
        Nothing ->
            Html.text ""

        Just impact ->
            Layout.stack [ Layout.gap 2 ]
                (Text.headingAt 3 (Copy.incidentsHeading l)
                    :: (if List.isEmpty impact.incidents then
                            [ Text.text (Copy.noIncidents l) ]

                        else
                            List.map
                                (\i ->
                                    Link.view [ Link.settings ctx.settings ]
                                        (Link.internal (Route.href (Route.Incident i.number)))
                                        ("INC-" ++ String.fromInt i.number ++ " " ++ i.title)
                                )
                                impact.incidents
                       )
                )
