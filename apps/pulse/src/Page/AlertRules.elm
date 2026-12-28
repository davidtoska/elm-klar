module Page.AlertRules exposing (Model, Msg, init, update, urlChanged, view)

{-| Screen 11: the alert rules. A `ServerList` whose filter travels as `rule=`; the switch of a row saves
at once with the row's version, and a 409 shows the server's message and the row as it is now.
-}

import Api
import Api.Alerts as Alerts exposing (RuleRow)
import Context exposing (Context, Out(..))
import Copy.Alerts as Copy
import Copy.Catalogue exposing (needsPermission)
import Copy.OnCall exposing (ownedBy)
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Tooltip as Tooltip
import Route
import Teams
import Ui.Rules as Rules


type alias Model =
    { list : ServerList.State Int RuleRow
    , saving : List Int
    , keys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg RuleRow)
    | GotRules ServerList.Request (Result Remote.Problem (ServerList.Answer RuleRow))
    | Toggle RuleRow Bool
    | Toggled RuleRow Bool (KlarApi.Reply RuleRow)
    | Open RuleRow


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        base =
            (ServerList.init "alert-rules" []).state

        asked =
            ServerList.fromQueryString query base

        step =
            if List.isEmpty asked.requests then
                ServerList.refresh asked.state

            else
                asked
    in
    follow ctx { list = base, saving = [], keys = KlarApi.keys ctx.keySeed } step


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    follow ctx model (ServerList.fromQueryString query model.list)


follow : Context -> Model -> ServerList.Step Int RuleRow -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ Replace ("/alert-rules?" ++ ServerList.toQueryString step.state) ]
    )


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Settings.locale ctx.settings)
        (Api.listUrl "/alert-rules" request)
        (KlarApi.pageDecoder Alerts.ruleRowDecoder)
        (GotRules request)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        GotRules request (Err failure) ->
            if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Err failure)) model.list)

        GotRules request (Ok answer) ->
            follow ctx model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        Toggle row on ->
            if List.member row.id model.saving then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, cmd ) =
                        Alerts.setEnabled l row on (Toggled row on) model.keys
                in
                ( { model | saving = row.id :: model.saving, keys = keys }, cmd, [] )

        Toggled row on reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                free =
                    { model | keys = keys, saving = List.filter (\id -> id /= row.id) model.saving }
            in
            case result of
                Ok saved ->
                    let
                        ( next, cmd, outs ) =
                            follow ctx free (ServerList.refresh free.list)
                    in
                    ( next, cmd, Notify Theme.Success (Copy.toggled l saved.name on) :: outs )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( free, Cmd.none, [ SessionEnded ] )

                    else
                        let
                            ( next, cmd, outs ) =
                                follow ctx free (ServerList.refresh free.list)

                            text =
                                if Remote.kind failure == Remote.conflict then
                                    Copy.conflictToggled l (Api.explain l failure)

                                else
                                    Api.explain l failure
                        in
                        ( next, cmd, Notify Theme.Danger text :: outs )

        Open row ->
            ( model, Cmd.none, [ Go (Route.AlertRule row.id) ] )


fields : Locale -> Context -> List (Rule.Field RuleRow)
fields l ctx =
    [ Rule.choiceField "level" (Copy.filterLevel l) (List.map (\v -> { value = v, label = Copy.levelName l v }) [ "critical", "warning", "info" ]) .level
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "action" (Copy.filterAction l) (List.map (\v -> { value = v, label = Copy.actionName l v }) [ "page", "notify", "none" ]) .action
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "team" (Copy.filterTeam l) (List.map (\t -> { value = t.key, label = t.name }) ctx.teams) (.team >> .key)
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    ]


levelTone : String -> Theme.Tone
levelTone level =
    case level of
        "critical" ->
            Theme.Danger

        "warning" ->
            Theme.Warning

        _ ->
            Theme.Info


columns : Context -> Model -> List (Table.Column RuleRow Msg)
columns ctx model =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    [ Table.custom (id "enabled")
        (Copy.enabledColumn l)
        (\row ->
            let
                id_ =
                    "rule-switch-" ++ String.fromInt row.id

                switch refusal =
                    Switch.view
                        [ Switch.checked row.enabled
                        , Switch.onCheck (Toggle row)
                        , Switch.ariaLabel (Copy.switchLabel l row.name)
                        , Switch.id id_
                        , Switch.loading (List.member row.id model.saving)
                        , Switch.disabled refusal
                        , Switch.settings ctx.settings
                        ]

                refused why =
                    -- a disabled switch takes no focus, so its place does and says why
                    Tooltip.wrap [ Tooltip.focusable, Tooltip.id (id_ ++ "-why"), Tooltip.settings ctx.settings ] why (\attrs -> Html.span attrs [ switch True ])
            in
            if not (ctx.can "alert.edit") then
                refused (needsPermission l "alert.edit")

            else if Teams.owns ctx row.team.id then
                switch False

            else
                refused (ownedBy l row.team.name)
        )
        [ Table.width 70 ]
    , Table.custom (id "name")
        (Copy.nameColumn l)
        (\row -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.AlertRule row.id))) row.name)
        [ Table.width 190, Table.sortText .name ]
    , Table.badge (id "level") (Copy.levelColumn l) (\row -> ( levelTone row.level, Copy.levelName l row.level )) [ Table.width 110 ]
    , Table.custom (id "firing")
        (Copy.stateColumn l)
        (\row ->
            Badge.view
                [ Badge.tone
                    (if row.firing > 0 then
                        Theme.Danger

                     else if row.pending > 0 then
                        Theme.Warning

                     else
                        Theme.Success
                    )
                , Badge.settings ctx.settings
                ]
                (Copy.firingText l row.firing row.pending)
        )
        [ Table.width 150 ]
    , Table.text (id "sentence") (Copy.sentenceColumn l) (Rules.describeCondition l) [ Table.minWidth 280, Table.unsortable ]
    , Table.text (id "applies") (Copy.appliesColumn l) (\row -> Rules.describeScope l ctx row.scope) [ Table.width 170, Table.unsortable ]
    , Table.text (id "team") (Copy.teamColumn l) (.team >> .name) [ Table.width 130, Table.hiddenByDefault ]
    , Table.text (id "action") (Copy.filterAction l) (.action >> Copy.actionName l) [ Table.width 120, Table.hiddenByDefault ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.rulesTitle l)
            , PageHeader.subtitle (Copy.rulesLead l)
            , PageHeader.actions
                (if ctx.can "alert.edit" then
                    [ Button.view [ Button.primary, Button.id "new-rule", Button.href (Link.internal (Route.href Route.AlertRuleNew)), Button.settings ctx.settings ] (Copy.newRule l) ]

                 else
                    []
                )
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields l ctx), FilterBar.ariaLabel (Copy.rulesAria l), FilterBar.settings ctx.settings ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.columns (columns ctx model)
                , Table.rowId Ids.int .id
                , Table.rowLabel .name
                , Table.ariaLabel (Copy.rulesAria l)
                , Table.searchable
                , Table.searchPlaceholder (Copy.searchPlaceholder l)
                , Table.onRowClick Open
                , Table.columnChooser
                , Table.settings ctx.settings
                ]
                model.list
            ]
    , overlays = []
    }
