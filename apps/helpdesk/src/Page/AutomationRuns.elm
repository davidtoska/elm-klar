module Page.AutomationRuns exposing (Msg, Out(..), State, init, open, openList, openWizard, overlays, update, view, viewList, viewWizard)

{-| The run log (screen 21, slice S22): what each run changed, field by field, in a drawer.
It also holds the state of the list of rules (screen 19) and of the wizard (screen 20),
slice S29, so that the three screens share one place in the model: viewList, viewWizard,
openList and openWizard are theirs, and their messages are wrapped here.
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
import Page.Automation
import Page.Automations
import Route
import Time


type Out
    = Stay
    | Expired
    | Navigate Route.Route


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


type alias State =
    { list : ServerList.State Int Run
    , rules : Page.Automations.State
    , wizard : Page.Automation.State
    , drawer : Drawer.State
    , selected : Maybe Run
    }


type Msg
    = ListMsg (ServerList.Msg Run)
    | GotList ServerList.Request (Result Api.Failure (ServerList.Answer Run))
    | RulesMsg Page.Automations.Msg
    | WizardMsg Page.Automation.Msg
    | OpenRun Run
    | DrawerMsg Drawer.Msg
    | CloseDrawer


init : State
init =
    { list = (ServerList.init "automation-runs" []).state
    , rules = Page.Automations.init
    , wizard = Page.Automation.init Klar.Locale.default
    , drawer = Drawer.init "run-drawer"
    , selected = Nothing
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


open : Locale -> State -> ( State, Cmd Msg, Out )
open l state =
    follow l (ServerList.refresh state.list) state


openList : Locale -> State -> ( State, Cmd Msg, Out )
openList l state =
    let
        ( list, cmd ) =
            Page.Automations.open l state.rules
    in
    ( { state | rules = list }, Cmd.map RulesMsg cmd, Stay )


openWizard : Locale -> Page.Automation.Target -> State -> ( State, Cmd Msg, Out )
openWizard l target state =
    let
        ( wizard, cmd ) =
            Page.Automation.open l target state.wizard
    in
    ( { state | wizard = wizard }, Cmd.map WizardMsg cmd, Stay )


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

        RulesMsg inner ->
            let
                ( list, cmd, out ) =
                    Page.Automations.update l seed inner state.rules
            in
            ( { state | rules = list }
            , Cmd.map RulesMsg cmd
            , if out == Page.Automations.Expired then
                Expired

              else
                Stay
            )

        WizardMsg inner ->
            let
                ( wizard, cmd, out ) =
                    Page.Automation.update l seed inner state.wizard
            in
            ( { state | wizard = wizard }
            , Cmd.map WizardMsg cmd
            , case out of
                Page.Automation.Expired ->
                    Expired

                Page.Automation.Done _ ->
                    Navigate Route.Automations

                Page.Automation.Cancelled ->
                    Navigate Route.Automations

                Page.Automation.Stay ->
                    Stay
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



-- VIEW


viewList : Settings -> Api.User -> State -> Html Msg
viewList settings user state =
    Page.Automations.view settings user state.rules |> Html.map RulesMsg


viewWizard : Settings -> State -> Html Msg
viewWizard settings state =
    Page.Automation.view settings state.wizard |> Html.map WizardMsg


view : Settings -> Api.User -> State -> Html Msg
view settings _ state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Kjøringer av automatiseringer" "Automation run log")
            , PageHeader.subtitle (Copy.p l "Hva hver kjøring endret. Nyeste først." "What each run changed. Newest first.")
            , PageHeader.backLink { href = Route.href Route.Automations, label = Copy.p l "Automatiseringer" "Automations" }
            ]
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
