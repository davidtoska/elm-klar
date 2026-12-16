module Page.AutomationRuns exposing (Msg, Out(..), State, init, open, overlays, update, view)

{-| Automations and their run log (screen 21, slice S22): the rules read-only with an
active switch for a team lead, and what each run changed, field by field, in a drawer.
Editing the rules is the wizard of slice S29.
-}

import Api
import Api.Session as Api
import Copy
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Time


type Out
    = Stay
    | Expired


type alias Change =
    { field : String, from : String, to : String }


type alias Run =
    { id : Int
    , automation : String
    , ticketId : Int
    , subject : String
    , at : Time.Posix
    , outcome : String
    , detail : String
    , changes : List Change
    }


type alias Rule =
    { id : Int
    , name : String
    , description : String
    , kind : String
    , event : String
    , active : Bool
    , runCount : Int
    , lastRunAt : Maybe Time.Posix
    , version : Int
    }


type alias State =
    { list : ServerList.State Int Run
    , rules : Remote (List Rule)
    , drawer : Drawer.State
    , selected : Maybe Run
    , busy : Maybe Int
    , notice : Maybe String
    , writes : Int
    }


type Msg
    = ListMsg (ServerList.Msg Run)
    | GotList ServerList.Request (Result Api.Failure (ServerList.Answer Run))
    | GotRules (Result Api.Failure (List Rule))
    | Toggle Rule Bool
    | Toggled (Result Api.Failure Rule)
    | OpenRun Run
    | DrawerMsg Drawer.Msg
    | CloseDrawer
    | Retry


init : State
init =
    { list = (ServerList.init "automation-runs" []).state
    , rules = Remote.NotAsked
    , drawer = Drawer.init "run-drawer"
    , selected = Nothing
    , busy = Nothing
    , notice = Nothing
    , writes = 0
    }


change : Decoder Change
change =
    D.map3 Change (D.field "field" D.string) (D.field "from" D.string) (D.field "to" D.string)


run : Decoder Run
run =
    D.map8 Run
        (D.field "id" D.int)
        (D.field "automation" D.string)
        (D.field "ticketId" D.int)
        (D.field "subject" D.string)
        (D.field "at" Api.moment)
        (D.field "outcome" D.string)
        (D.field "detail" D.string)
        (D.field "changes" (D.list change))


rule : Decoder Rule
rule =
    D.map8 Rule
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "description" D.string)
        (D.field "kind" D.string)
        (D.field "event" D.string)
        (D.field "active" D.bool)
        (D.field "runCount" D.int)
        (D.field "lastRunAt" (D.nullable Api.moment))
        |> D.andThen (\partial -> D.map partial (D.field "version" D.int))


open : Locale -> State -> ( State, Cmd Msg, Out )
open l state =
    let
        ( next, cmd, out ) =
            follow l (ServerList.refresh state.list) state
    in
    ( { next | rules = Remote.refresh state.rules, notice = Nothing }, Cmd.batch [ cmd, loadRules l ], out )


loadRules : Locale -> Cmd Msg
loadRules l =
    Api.get l "/api/automations" (D.field "items" (D.list rule)) GotRules


follow : Locale -> ServerList.Step Int Run -> State -> ( State, Cmd Msg, Out )
follow l plan state =
    ( { state | list = plan.state }
    , Cmd.batch (Cmd.map ListMsg plan.cmd :: List.map (fetch l) plan.requests)
    , Stay
    )


fetch : Locale -> ServerList.Request -> Cmd Msg
fetch l request =
    Api.get l
        (Api.listUrl "automation-runs" [] [] [] request)
        (D.map2 ServerList.Answer (D.field "items" (D.list run)) (D.map Just (D.field "total" D.int)))
        (GotList request)


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    case msg of
        ListMsg inner ->
            follow l (ServerList.update inner state.list) state

        GotList request (Ok answer) ->
            follow l (ServerList.update (ServerList.got request (Ok answer)) state.list) state

        GotList request (Err error) ->
            if Remote.kind error.problem == Remote.unauthorized then
                ( state, Cmd.none, Expired )

            else
                follow l (ServerList.update (ServerList.got request (Err error.problem)) state.list) state

        GotRules (Ok rules) ->
            ( { state | rules = Remote.settle state.rules (Ok rules) }, Cmd.none, Stay )

        GotRules (Err error) ->
            if error.status == 401 then
                ( state, Cmd.none, Expired )

            else
                ( { state | rules = Remote.settle state.rules (Err error.problem) }, Cmd.none, Stay )

        Retry ->
            ( { state | rules = Remote.refresh state.rules }, loadRules l, Stay )

        Toggle target active ->
            ( { state | busy = Just target.id, notice = Nothing, writes = state.writes + 1 }
            , Api.write l
                "PUT"
                (seed ++ "-automation-" ++ String.fromInt (state.writes + 1))
                ("/api/automations/" ++ String.fromInt target.id)
                (E.object [ ( "active", E.bool active ), ( "version", E.int target.version ) ])
                rule
                Toggled
            , Stay
            )

        Toggled (Ok saved) ->
            ( { state | busy = Nothing, rules = Remote.map (List.map (\r -> pick saved r)) state.rules }, Cmd.none, Stay )

        Toggled (Err error) ->
            if error.status == 401 then
                ( state, Cmd.none, Expired )

            else
                ( { state | busy = Nothing, notice = Just (Copy.p l "Noen andre har endret regelen. Listen er lastet på nytt." "Someone else changed the rule. The list is loaded again.") }
                , loadRules l
                , Stay
                )

        OpenRun target ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" state.drawer
            in
            ( { state | drawer = drawer, selected = Just target }, Cmd.map DrawerMsg cmd, Stay )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner state.drawer
            in
            ( { state | drawer = drawer }, Cmd.map DrawerMsg cmd, Stay )

        CloseDrawer ->
            let
                ( drawer, cmd ) =
                    Drawer.close state.drawer
            in
            ( { state | drawer = drawer }, Cmd.map DrawerMsg cmd, Stay )


pick : Rule -> Rule -> Rule
pick saved r =
    if saved.id == r.id then
        saved

    else
        r



-- VIEW


view : Settings -> Api.User -> State -> Html Msg
view settings user state =
    let
        l =
            Settings.locale settings

        canWrite =
            List.member "automation.write" user.permissions
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Automatiseringer" "Automations")
            , PageHeader.subtitle (Copy.p l "Reglene og hva hver kjøring endret. Nyeste først." "The rules and what each run changed. Newest first.")
            ]
        , state.notice
            |> Maybe.map (\text -> Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] text)
            |> Maybe.withDefault (Html.text "")
        , Layout.stack [ Layout.gap 8, Layout.id "automation-rules" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "rules-region", RemoteView.loadingLabel (Copy.p l "Laster regler" "Loading rules"), RemoteView.settings settings ]
                state.rules
                (\rules ->
                    if List.isEmpty rules then
                        [ EmptyState.view [ EmptyState.title (Copy.p l "Ingen regler ennå" "No rules yet"), EmptyState.settings settings ] ]

                    else
                        List.map (ruleRow settings canWrite state.busy) rules
                )
            )
        , Layout.stack [ Layout.gap 8, Layout.id "automation-log" ]
            [ Text.headingAt 2 (Copy.p l "Kjøringer" "Runs")
            , ServerList.viewTable ListMsg
                [ Table.columns (columns settings)
                , Table.rowId Ids.int .id
                , Table.rowLabel (\r -> r.automation ++ " #" ++ String.fromInt r.ticketId)
                , Table.onRowClick OpenRun
                , Table.searchable
                , Table.searchPlaceholder (Copy.p l "Søk i kjøringer" "Search the runs")
                , Table.ariaLabel (Copy.p l "Kjøringer av automatiseringer" "Automation runs")
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.settings settings
                , Table.emptyState [ EmptyState.title (Copy.p l "Ingen kjøringer passer" "No runs match"), EmptyState.settings settings ]
                ]
                state.list
            ]
        ]


ruleRow : Settings -> Bool -> Maybe Int -> Rule -> Html Msg
ruleRow settings canWrite busy r =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.title r.name, Card.headingLevel 3 ]
        [ Layout.row [ Layout.gap 12, Layout.wrap, Layout.alignCenter ]
            [ Switch.view
                [ Switch.ariaLabel (Copy.p l "Aktiv: " "Active: " ++ r.name)
                , Switch.checked r.active
                , Switch.onCheck (Toggle r)
                , Switch.loading (busy == Just r.id)
                , Switch.disabled (not canWrite)
                , Switch.id ("rule-active-" ++ String.fromInt r.id)
                , Switch.settings settings
                ]
            , Badge.status Theme.Neutral (kindText l r)
            , Text.paragraph r.description
            , Text.paragraph (String.fromInt r.runCount ++ Copy.p l " kjøringer" " runs" ++ lastRun settings r)
            ]
        ]


lastRun : Settings -> Rule -> String
lastRun settings r =
    r.lastRunAt
        |> Maybe.map (\at -> ", " ++ Copy.p (Settings.locale settings) "sist " "last " ++ Fmt.dateTime settings at)
        |> Maybe.withDefault ""


kindText : Locale -> Rule -> String
kindText l r =
    if r.kind == "time" then
        Copy.p l "Hver time" "Hourly"

    else
        Copy.p l "Ved hendelse: " "On event: " ++ r.event


outcomeTone : String -> Theme.Tone
outcomeTone outcome =
    case outcome of
        "applied" ->
            Theme.Success

        "failed" ->
            Theme.Danger

        _ ->
            Theme.Warning


outcomeText : Locale -> String -> String
outcomeText l outcome =
    case outcome of
        "applied" ->
            Copy.p l "Utført" "Applied"

        "failed" ->
            Copy.p l "Feilet" "Failed"

        _ ->
            Copy.p l "Hoppet over" "Skipped"


columns : Settings -> List (Table.Column Run msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.text (id "at") (Copy.p l "Tid" "Time") (.at >> Fmt.dateTime settings) [ Table.width 170 ]
    , Table.text (id "automation") (Copy.p l "Regel" "Rule") .automation [ Table.minWidth 220 ]
    , Table.custom (id "ticket")
        (Copy.p l "Sak" "Ticket")
        (\r -> Html.a [ Attr.href (Route.href (Route.Ticket r.ticketId)) ] [ Html.text ("#" ++ String.fromInt r.ticketId ++ " " ++ r.subject) ])
        [ Table.minWidth 240, Table.unsortable ]
    , Table.status (id "outcome") (Copy.p l "Utfall" "Outcome") (\r -> ( outcomeTone r.outcome, outcomeText l r.outcome )) [ Table.width 130 ]
    ]


overlays : Settings -> State -> List (Overlay.Overlay Msg)
overlays settings state =
    case state.selected of
        Nothing ->
            []

        Just r ->
            let
                l =
                    Settings.locale settings
            in
            [ Drawer.view DrawerMsg
                [ Drawer.subtitle (Fmt.dateTime settings r.at)
                , Drawer.onRequestClose CloseDrawer
                , Drawer.footer [ Button.view [ Button.onClick CloseDrawer, Button.settings settings ] (Copy.p l "Lukk" "Close") ]
                , Drawer.settings settings
                ]
                state.drawer
                r.automation
                [ DescriptionList.view [ DescriptionList.settings settings ]
                    [ DescriptionList.text (Copy.p l "Utfall" "Outcome") (outcomeText l r.outcome)
                    , DescriptionList.html (Copy.p l "Sak" "Ticket")
                        (Html.a [ Attr.href (Route.href (Route.Ticket r.ticketId)) ] [ Html.text ("#" ++ String.fromInt r.ticketId ++ " " ++ r.subject) ])
                    , DescriptionList.maybe (Copy.p l "Merknad" "Note")
                        (if String.isEmpty r.detail then
                            Nothing

                         else
                            Just r.detail
                        )
                    ]
                , if List.isEmpty r.changes then
                    Text.paragraph (Copy.p l "Kjøringen endret ingenting." "The run changed nothing.")

                  else
                    Diff.viewStatic [ Diff.ariaLabel (Copy.p l "Endringer" "Changes"), Diff.showUnchangedFields, Diff.settings settings ]
                        (Diff.fields
                            (List.map
                                (\c ->
                                    { label = c.field
                                    , before = nonEmpty c.from
                                    , after = nonEmpty c.to
                                    }
                                )
                                r.changes
                            )
                        )
                ]
            ]


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty text then
        Nothing

    else
        Just text
