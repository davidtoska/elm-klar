module Page.Automations exposing (Msg, Out(..), State, init, open, update, view)

{-| The automation list (screen 19, slice S29): two tabs, Triggers and Time-based, each an
ordered list (the order is the order the rules run in) with the rule as a sentence, its
actions, how often it ran, and an active switch. A reorder is saved at once and can be
undone. The run log is `Page.AutomationRuns`.
-}

import Api
import Api.Automations as Automations exposing (Automation, Options)
import Api.Session as Session
import Copy
import Copy.Names as Names
import Fmt
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Sortable as Sortable
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.Theme as Theme
import Route


type Out
    = Stay
    | Expired


type alias State =
    { rules : Remote (List Automation)
    , options : Options
    , tab : String
    , sortable : Sortable.State Int
    , busy : Maybe Int
    , notice : Maybe ( Theme.Tone, String )
    , undo : Maybe (List Int)
    , keys : KlarApi.Keys
    }


type Msg
    = Focused
    | GotRules (Result Remote.Problem (List Automation))
    | GotPairs String (Result Remote.Problem (List ( String, String )))
    | SetTab String
    | SortMsg Sortable.Msg
    | Toggle Automation Bool
    | Toggled (KlarApi.Reply Automation)
    | Ordered (KlarApi.Reply (List Automation))
    | Undo
    | Dismiss
    | Retry


init : KlarApi.Keys -> State
init keys =
    { rules = Remote.NotAsked
    , options = Automations.emptyOptions
    , tab = "trigger"
    , sortable = Sortable.init "automation-order"
    , busy = Nothing
    , notice = Nothing
    , undo = Nothing
    , keys = keys
    }


open : Locale -> State -> ( State, Cmd Msg )
open l state =
    ( { state | rules = Remote.refresh state.rules, notice = Nothing, undo = Nothing }
    , Cmd.batch (Api.get l "/api/automations" Automations.list GotRules :: Automations.optionRequests l GotPairs)
    )


expired : Remote.Problem -> Out
expired error =
    if KlarApi.sessionEnded error then
        Expired

    else
        Stay


ids : Ids.Ids Int
ids =
    Ids.int


inTab : String -> List Automation -> List Automation
inTab tab =
    List.filter (\a -> a.kind == tab)


update : Locale -> Msg -> State -> ( State, Cmd Msg, Out )
update l msg state =
    case msg of
        Focused ->
            ( state, Cmd.none, Stay )

        GotRules (Ok rules) ->
            ( { state | rules = Remote.settle state.rules (Ok rules) }, Cmd.none, Stay )

        GotRules (Err error) ->
            ( { state | rules = Remote.settle state.rules (Err error) }, Cmd.none, expired error )

        GotPairs name (Ok found) ->
            ( { state | options = Automations.withPair name found state.options }, Cmd.none, Stay )

        GotPairs _ (Err error) ->
            ( state, Cmd.none, expired error )

        Retry ->
            let
                ( next, cmd ) =
                    open l state
            in
            ( next, cmd, Stay )

        SetTab tab ->
            ( { state | tab = tab }, Cmd.none, Stay )

        Dismiss ->
            ( { state | notice = Nothing }, Cmd.none, Stay )

        SortMsg inner ->
            let
                ( sortable, cmd ) =
                    Sortable.update inner state.sortable

                before =
                    Remote.toMaybe state.rules |> Maybe.withDefault [] |> inTab state.tab

                after =
                    Sortable.reorder ids .id state.sortable sortable before
            in
            if List.map .id after == List.map .id before then
                ( { state | sortable = sortable }, Cmd.map SortMsg cmd, Stay )

            else
                let
                    ( next, saveCmd ) =
                        saveOrder l (List.map .id after) state
                in
                ( { next
                    | sortable = sortable
                    , rules = Remote.map (replaceTab state.tab after) state.rules
                    , undo = Just (List.map .id before)
                  }
                , Cmd.batch [ Cmd.map SortMsg cmd, saveCmd ]
                , Stay
                )

        Undo ->
            case state.undo of
                Just previous ->
                    let
                        ( next, cmd ) =
                            saveOrder l previous state
                    in
                    ( { next | undo = Nothing, rules = Remote.map (reorderTo state.tab previous) state.rules }
                    , Cmd.batch [ cmd, Klar.focus "rules-region" Focused ]
                    , Stay
                    )

                Nothing ->
                    ( state, Cmd.none, Stay )

        Ordered reply ->
            case Api.settle reply state of
                ( next, Ok rules ) ->
                    ( { next | rules = Remote.settle next.rules (Ok rules), notice = Nothing }, Cmd.none, Stay )

                ( next, Err error ) ->
                    ( { next | notice = Just ( Theme.Warning, Copy.p l "Rekkefølgen ble ikke lagret. Listen lastes på nytt." "The order was not saved. The list is loaded again." ), undo = Nothing }
                    , Api.get l "/api/automations" Automations.list GotRules
                    , expired error
                    )

        Toggle target active ->
            let
                ( next, cmd ) =
                    Api.write l
                        { method = "PUT"
                        , url = "/api/automations/" ++ String.fromInt target.id
                        , body = Just (E.object [ ( "active", E.bool active ), ( "version", E.int target.version ) ])
                        }
                        Automations.automation
                        Toggled
                        state
            in
            ( { next | busy = Just target.id, notice = Nothing }, cmd, Stay )

        Toggled reply ->
            case Api.settle reply state of
                ( next, Ok saved ) ->
                    ( { next | busy = Nothing, rules = Remote.map (List.map (\r -> pick saved r)) next.rules }, Cmd.none, Stay )

                ( next, Err error ) ->
                    ( { next
                        | busy = Nothing
                        , notice =
                            if Remote.kind error == Remote.conflict then
                                Just ( Theme.Warning, Copy.p l "Noen andre har endret regelen. Listen er lastet på nytt." "Someone else changed the rule. The list is loaded again." )

                            else
                                Just ( Theme.Danger, Api.message l error )
                      }
                    , Api.get l "/api/automations" Automations.list GotRules
                    , expired error
                    )


{-| The order says where every rule stands, so sending it twice does no harm.
-}
saveOrder : Locale -> List Int -> State -> ( State, Cmd Msg )
saveOrder l order =
    Api.writeAnew l { method = "PUT", url = "/api/automations/order", body = Just (E.object [ ( "ids", E.list E.int order ) ]) } Automations.list Ordered


{-| The rules of one tab replaced, in the places that tab's rules had, by a new order.
-}
replaceTab : String -> List Automation -> List Automation -> List Automation
replaceTab tab ordered all =
    let
        step a ( queue, out ) =
            if a.kind == tab then
                case queue of
                    next :: rest ->
                        ( rest, next :: out )

                    [] ->
                        ( queue, a :: out )

            else
                ( queue, a :: out )
    in
    List.foldl step ( ordered, [] ) all |> Tuple.second |> List.reverse


reorderTo : String -> List Int -> List Automation -> List Automation
reorderTo tab order all =
    let
        mine =
            inTab tab all

        sorted =
            List.filterMap (\id -> List.filter (\a -> a.id == id) mine |> List.head) order
    in
    replaceTab tab sorted all


pick : Automation -> Automation -> Automation
pick saved r =
    if saved.id == r.id then
        saved

    else
        r



-- VIEW


view : Settings -> Session.User -> State -> Html Msg
view settings user state =
    let
        l =
            Settings.locale settings

        canWrite =
            List.member "automation.write" user.permissions
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Automatiseringer" "Automations")
            , PageHeader.subtitle
                (if canWrite then
                    Copy.p l "Reglene kjører i denne rekkefølgen. Dra i håndtaket eller bruk pilene for å endre den." "The rules run in this order. Drag the handle or use the arrows to change it."

                 else
                    Copy.p l "Reglene kjører i denne rekkefølgen. Rollen din kan lese dem, ikke endre dem." "The rules run in this order. Your role can read them, not change them."
                )
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.id "automation-runs-link", Button.href (Link.internal (Route.href Route.AutomationRuns)), Button.settings settings ] (Copy.p l "Kjøringer" "Run log")
                , if canWrite then
                    Button.view [ Button.primary, Button.id "automation-new", Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.AutomationNew)), Button.settings settings ] (Copy.p l "Ny automatisering" "New automation")

                  else
                    Html.text ""
                ]
            ]
        , state.notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss Dismiss, Alert.settings settings ] text)
            |> Maybe.withDefault (Html.text "")
        , case state.undo of
            Just _ ->
                Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.id "automation-order-saved" ]
                    [ Text.paragraph (Copy.p l "Rekkefølgen er lagret." "The order is saved.")
                    , Button.view [ Button.secondary, Button.id "automation-order-undo", Button.onClick Undo, Button.settings settings ] (Copy.p l "Angre" "Undo")
                    ]

            Nothing ->
                Html.text ""
        , SegmentedControl.view
            [ SegmentedControl.id "automation-tabs"
            , SegmentedControl.settings settings
            , SegmentedControl.label (Copy.p l "Type regel" "Kind of rule")
            , SegmentedControl.options
                [ SegmentedControl.option "trigger" (Copy.p l "Utløsere" "Triggers")
                , SegmentedControl.option "time" (Copy.p l "Tidsbasert" "Time-based")
                ]
            , SegmentedControl.selected state.tab
            , SegmentedControl.onChange SetTab
            ]
        , Layout.stack [ Layout.gap 2, Layout.id "automation-rules" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "rules-region", RemoteView.loadingLabel (Copy.p l "Laster regler" "Loading rules"), RemoteView.settings settings ]
                state.rules
                (\rules ->
                    case inTab state.tab rules of
                        [] ->
                            [ EmptyState.view [ EmptyState.title (Copy.p l "Ingen regler her ennå" "No rules here yet"), EmptyState.settings settings ] ]

                        mine ->
                            if canWrite then
                                [ Sortable.view SortMsg
                                    [ Sortable.ariaLabel (Copy.p l "Rekkefølge på reglene" "Order of the rules")
                                    , Sortable.moveButtons
                                    , Sortable.settings settings
                                    ]
                                    state.sortable
                                    (List.map (\r -> Sortable.item ids r.id r.name (ruleCard settings canWrite state r)) mine)
                                ]

                            else
                                List.map (ruleCard settings canWrite state) mine
                )
            )
        ]


ruleCard : Settings -> Bool -> State -> Automation -> Html Msg
ruleCard settings canWrite state r =
    let
        l =
            Settings.locale settings

        sentence =
            Automations.sentence l state.options (Automations.fromWire r.combinator r.conditions)
    in
    Card.view [ Card.title r.name, Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 6 ]
            [ Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignCenter ]
                [ if not canWrite then
                    -- A switch says "press me"; the reader gets the fact.
                    Badge.status
                        (if r.active then
                            Theme.Success

                         else
                            Theme.Neutral
                        )
                        (if r.active then
                            Copy.p l "Aktiv" "Active"

                         else
                            Copy.p l "Slått av" "Switched off"
                        )

                  else
                    Switch.view
                        [ Switch.ariaLabel (Copy.p l "Aktiv: " "Active: " ++ r.name)
                        , Switch.checked r.active
                        , Switch.onCheck (Toggle r)
                        , Switch.loading (state.busy == Just r.id)
                        , Switch.id ("rule-active-" ++ String.fromInt r.id)
                        , Switch.settings settings
                        ]
                , Badge.status Theme.Neutral
                    (if r.kind == "time" then
                        Copy.p l "Hver time" "Hourly"

                     else
                        Names.eventName l r.event
                    )
                , if canWrite then
                    Button.view [ Button.secondary, Button.id ("rule-edit-" ++ String.fromInt r.id), Button.href (Link.internal (Route.href (Route.AutomationEdit r.id))), Button.settings settings ] (Copy.p l "Rediger" "Edit")

                  else
                    Html.text ""
                ]
            , Text.paragraph (Copy.p l "Når: " "When: " ++ sentence)
            , Text.paragraph (Copy.p l "Gjør: " "Does: " ++ Automations.summary l state.options r.actions)
            , Text.paragraph (Copy.counted l r.runCount { nb = ( "kjøring", "kjøringer" ), en = ( "run", "runs" ) } ++ Copy.p l ", sist " ", last " ++ (r.lastRunAt |> Maybe.map (Fmt.dateTime settings) |> Maybe.withDefault "–"))
            ]
        ]
