module Page.Service exposing (Model, Msg, init, update, urlChanged, view)

{-| Screen 4: one service. Facts above, then the tabs Dependencies, Deploys and History. The tab is in
the address (`?tab=deploys`). The Overview tab with the golden signals is added by slice S8.
-}

import Api
import Api.Catalogue as Catalogue exposing (Dependency, Deploy, ServiceDetail)
import Context exposing (Context, Out(..))
import Copy
import Copy.Catalogue as Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Tag as Tag
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Route
import Ui


type Tab
    = Dependencies
    | Deploys
    | History


type alias Model =
    { key : String
    , tabs : Tabs.State Tab
    , service : Remote ServiceDetail
    , deploys : ServerList.State Int Deploy
    }


type Msg
    = TabsMsg (Tabs.Msg Tab)
    | GotService String (Result Api.Failure ServiceDetail)
    | Retry
    | DeploysMsg (ServerList.Msg Deploy)
    | GotDeploys String ServerList.Request (Result Api.Failure (ServerList.Answer Deploy))


tabName : Tab -> String
tabName tab =
    case tab of
        Dependencies ->
            "dependencies"

        Deploys ->
            "deploys"

        History ->
            "history"


tabFromQuery : String -> Tab
tabFromQuery query =
    if String.contains "tab=deploys" query then
        Deploys

    else if String.contains "tab=history" query then
        History

    else
        Dependencies


init : Context -> String -> String -> ( Model, Cmd Msg, List Out )
init ctx key query =
    let
        step =
            ServerList.init ("deploys-" ++ key) []
    in
    ( { key = key
      , tabs = Tabs.init "service-tabs" (tabFromQuery query)
      , service = Remote.Loading
      , deploys = step.state
      }
    , Cmd.batch (loadService ctx key :: Cmd.map DeploysMsg step.cmd :: List.map (fetchDeploys ctx key) step.requests)
    , []
    )


loadService : Context -> String -> Cmd Msg
loadService ctx key =
    Api.get (Settings.locale ctx.settings) ("/services/" ++ key) Catalogue.serviceDecoder (GotService key)


fetchDeploys : Context -> String -> ServerList.Request -> Cmd Msg
fetchDeploys ctx key request =
    Api.get (Settings.locale ctx.settings)
        (Api.listUrl ("/services/" ++ key ++ "/deploys") request)
        (Catalogue.answerDecoder Catalogue.deployDecoder)
        (GotDeploys key request)


urlChanged : String -> Model -> Model
urlChanged query model =
    { model | tabs = Tabs.setActive (tabFromQuery query) model.tabs }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                changed =
                    Tabs.active tabs /= Tabs.active model.tabs
            in
            ( { model | tabs = tabs }
            , Cmd.map TabsMsg cmd
            , if changed then
                [ Replace ("/services/" ++ model.key ++ "?tab=" ++ tabName (Tabs.active tabs)) ]

              else
                []
            )

        GotService key result ->
            if key /= model.key then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        ( { model | service = Remote.settle model.service (Ok detail) }, Cmd.none, [] )

                    Err failure ->
                        if Api.endsSession failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | service = Remote.settle model.service (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | service = Remote.refresh model.service }, loadService ctx model.key, [] )

        DeploysMsg inner ->
            followDeploys ctx model (ServerList.update inner model.deploys)

        GotDeploys key request result ->
            if key /= model.key then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if Api.endsSession failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            followDeploys ctx model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.deploys)

                    Ok answer ->
                        followDeploys ctx model (ServerList.update (ServerList.got request (Ok answer)) model.deploys)


followDeploys : Context -> Model -> ServerList.Step Int Deploy -> ( Model, Cmd Msg, List Out )
followDeploys ctx model step =
    ( { model | deploys = step.state }
    , Cmd.batch (Cmd.map DeploysMsg step.cmd :: List.map (fetchDeploys ctx model.key) step.requests)
    , []
    )


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        detail =
            Remote.toMaybe model.service

        title =
            case detail of
                Just d ->
                    d.row.name

                Nothing ->
                    model.key
    in
    { header =
        PageHeader.view
            ([ PageHeader.title title
             , PageHeader.backLink { href = Route.href Route.Services, label = Copy.breadcrumbServices l }
             ]
                ++ (case detail of
                        Just d ->
                            [ PageHeader.subtitle d.row.key
                            , PageHeader.badges [ Ui.statusBadge ctx.settings d.row.status, Ui.tierBadge ctx.settings d.row.tier ]
                            , PageHeader.actions (editAction ctx d)
                            ]

                        Nothing ->
                            []
                   )
            )
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "service", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.service
                (\d -> [ facts ctx d, tabsView ctx model d ])
            )
    , overlays = []
    }


{-| Edit, for a person with `service.edit`: open to an administrator and to a member of the owning team;
anyone else sees it disabled with the team that owns the service (the server answers 403 `notYourTeam`).
-}
editAction : Context -> ServiceDetail -> List (Html Msg)
editAction ctx d =
    let
        l =
            Settings.locale ctx.settings

        owns =
            ctx.user.role == "admin" || List.any (\t -> t.key == d.row.team.key) ctx.user.teams

        edit =
            Button.view
                [ Button.id "edit-service"
                , Button.href (Link.internal (Route.href (Route.ServiceEdit d.row.key)))
                , Button.disabled (not owns)
                , Button.settings ctx.settings
                ]
                (Copy.editService l)
    in
    if not (ctx.can "service.edit") then
        []

    else if owns then
        [ edit ]

    else
        [ Html.span [] [ Text.text (Copy.ownedBy l d.row.team.name) ], edit ]


facts : Context -> ServiceDetail -> Html Msg
facts ctx d =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view [ Card.title (Copy.factsAria l), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ]
            ([ DescriptionList.text (Copy.teamLabel l) d.row.team.name
             , DescriptionList.text (Copy.kindColumn l) (Copy.kindName l d.row.kind)
             , DescriptionList.text (Copy.languageLabel l) d.row.language
             , DescriptionList.html (Copy.statusColumn l) (Ui.statusBadge ctx.settings d.row.status)
             , DescriptionList.text (Copy.statusSinceLabel l) (Ui.timeText ctx.settings d.row.statusSince)
             , DescriptionList.text (Copy.openIncidentsLabel l) (String.fromInt d.counts.openIncidents)
             , DescriptionList.text (Copy.hostsLabel l) (String.fromInt d.counts.hosts)
             , DescriptionList.text (Copy.repoLabel l) (orDash d.repo)
             , DescriptionList.text (Copy.runbookLabel l) (orDash d.runbookUrl)
             , DescriptionList.values (Copy.tagsLabel l) (List.map (\tag -> Tag.view [ Tag.settings ctx.settings ] tag) d.row.tags)
             ]
                ++ [ DescriptionList.fullWidth (DescriptionList.text (Copy.descriptionLabel l) (orDash d.description)) ]
            )
        ]


orDash : String -> String
orDash text =
    if String.isEmpty text then
        Copy.dash

    else
        text


tabsView : Context -> Model -> ServiceDetail -> Html Msg
tabsView ctx model d =
    let
        l =
            Settings.locale ctx.settings
    in
    Tabs.view TabsMsg
        [ Tabs.ariaLabel (Copy.tabsAria l)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ Tabs.tab Dependencies (Copy.dependenciesTab l)
                |> Tabs.withCount (d.counts.dependencies + d.counts.dependents)
                |> Tabs.withPanel (\() -> dependencies ctx d)
            , Tabs.tab Deploys (Copy.deploysTab l)
                |> Tabs.withCount d.counts.deploys
                |> Tabs.withPanel (\() -> deploys ctx model)
            , Tabs.tab History (Copy.historyTab l)
                |> Tabs.withPanel (\() -> history ctx d)
            ]
        ]
        model.tabs


dependencies : Context -> ServiceDetail -> Html Msg
dependencies ctx d =
    let
        l =
            Settings.locale ctx.settings

        group heading items =
            Card.view [ Card.title heading, Card.headingLevel 2 ]
                [ if List.isEmpty items then
                    Text.muted (Copy.dependenciesEmpty l)

                  else
                    Layout.stack [ Layout.gap 2 ] (List.map (edge ctx) items)
                ]
    in
    Layout.grid [ Layout.columns 2, Layout.gap 4 ]
        [ group (Copy.dependsOnHeading l) d.dependsOn
        , group (Copy.dependentsHeading l) d.dependents
        ]


edge : Context -> Dependency -> Html Msg
edge ctx dep =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
        ([ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service dep.key))) dep.name
         , Ui.statusBadge ctx.settings dep.status
         , Text.caption (Copy.modeName l dep.mode)
         ]
            ++ (if dep.critical then
                    [ Badge.view [ Badge.tone Theme.Warning, Badge.settings ctx.settings ] (Copy.critical l) ]

                else
                    []
               )
        )


deploys : Context -> Model -> Html Msg
deploys ctx model =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    ServerList.viewTable DeploysMsg
        [ Table.columns
            [ Table.text (id "version") (Copy.versionColumn l) .versionTag [ Table.width 140 ]
            , Table.text (id "author") (Copy.authorColumn l) .authorName [ Table.width 160 ]
            , Table.text (id "at") (Copy.whenColumn l) (.at >> Ui.timeText ctx.settings) [ Table.width 190 ]
            , Table.badge (id "status")
                (Copy.statusColumn l)
                (\row ->
                    ( if row.status == "rolled_back" then
                        Theme.Warning

                      else
                        Theme.Success
                    , Copy.deployStatus l row.status
                    )
                )
                [ Table.width 130 ]
            , Table.text (id "note") (Copy.noteColumn l) .note [ Table.minWidth 200, Table.unsortable ]
            ]
        , Table.rowId Ids.int .id
        , Table.rowLabel .versionTag
        , Table.ariaLabel (Copy.deploysAria l)
        , Table.settings ctx.settings
        ]
        model.deploys


history : Context -> ServiceDetail -> Html Msg
history ctx d =
    let
        l =
            Settings.locale ctx.settings
    in
    Timeline.view
        [ Timeline.ariaLabel (Copy.historyAria l)
        , Timeline.emptyTitle (Copy.historyEmpty l)
        , Timeline.headingLevel 3
        , Timeline.settings ctx.settings
        ]
        (List.map
            (\note ->
                Timeline.event (String.fromInt note.id) note.at (Copy.actionLabel l note.action ++ ": " ++ note.summary)
                    |> Timeline.withAuthor note.userName
            )
            d.trail
        )
