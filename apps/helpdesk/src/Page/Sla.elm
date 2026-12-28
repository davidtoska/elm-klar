module Page.Sla exposing (Msg, State, init, isDirty, isForm, keepDraft, open, overlays, update, view)

{-| SLA plans and business hours (screen 22, S36). `/sla` lists the plans in the order they
are tried (`Sortable`), the calendars they count in, and "Recalculate active tickets" with
the count in its confirmation. The editors are `Page.Sla.Plan` and `Page.Sla.Calendar`;
their state lives here, beside the lists they choose from.
-}

import Api
import Api.Sla as Sla
import Api.Tickets as Tickets exposing (QueueInfo)
import Context exposing (Context, Out(..))
import Copy
import Copy.SlaAdmin as Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Sortable as Sortable
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Sla.Calendar as CalendarEdit
import Page.Sla.Plan as PlanEdit
import Route
import Route.Sla exposing (Place(..))


type alias State =
    { place : Place
    , plans : Remote (List Sla.Plan)
    , calendars : Remote (List Sla.Calendar)
    , queues : Remote (List QueueInfo)
    , sortable : Sortable.State Int
    , undo : Maybe (List Int)
    , confirm : ConfirmDialog.State
    , count : Maybe Int
    , plan : PlanEdit.State
    , calendar : CalendarEdit.State
    , keys : KlarApi.Keys
    }


type Msg
    = Focused
    | GotPlans (Result Remote.Problem (List Sla.Plan))
    | GotCalendars (Result Remote.Problem (List Sla.Calendar))
    | GotQueues (Result Remote.Problem (List QueueInfo))
    | Retry
    | SortMsg Sortable.Msg
    | Undo
    | Ordered (KlarApi.Reply (List Sla.Plan))
    | AskRecalculate
    | GotCount (Result Remote.Problem Int)
    | ConfirmMsg ConfirmDialog.Msg
    | Recalculate
    | CancelRecalculate
    | Recalculated (KlarApi.Reply { active : Int, changed : Int })
    | PlanMsg PlanEdit.Msg
    | CalendarMsg CalendarEdit.Msg


{-| Whether a message is of an editor, which begins anew at every address.
-}
isForm : Msg -> Bool
isForm msg =
    case msg of
        PlanMsg _ ->
            True

        CalendarMsg _ ->
            True

        _ ->
            False


init : KlarApi.Keys -> State
init before =
    let
        ( keys, part ) =
            Api.parts before
    in
    { place = Overview
    , plans = Remote.NotAsked
    , calendars = Remote.NotAsked
    , queues = Remote.NotAsked
    , sortable = Sortable.init "sla-order"
    , undo = Nothing
    , confirm = ConfirmDialog.init "sla-recalculate-dialog"
    , count = Nothing
    , plan = PlanEdit.init (part "plan")
    , calendar = CalendarEdit.init (part "calendar")
    , keys = keys
    }


isDirty : State -> Bool
isDirty state =
    PlanEdit.isDirty state.plan || CalendarEdit.isDirty state.calendar


{-| A fresh page that keeps what someone was editing when the session ended.
-}
keepDraft : State -> State
keepDraft state =
    { state | plans = Remote.NotAsked, calendars = Remote.NotAsked, queues = Remote.NotAsked, undo = Nothing }


open : Context -> Place -> State -> ( State, Cmd Msg, Maybe Out )
open context place state =
    ( { state
        | place = place
        , plans = Remote.refresh state.plans
        , calendars = Remote.refresh state.calendars
        , queues = Remote.refresh state.queues
        , undo = Nothing
      }
        |> show context
    , load (Context.locale context)
    , Nothing
    )


load : Locale -> Cmd Msg
load l =
    Cmd.batch
        [ Api.get l "/api/sla/plans" Sla.plans GotPlans
        , Api.get l "/api/calendars" Sla.calendars GotCalendars
        , Api.get l "/api/queues" Tickets.queue GotQueues
        ]


{-| Put the opened plan or calendar in its editor.
-}
show : Context -> State -> State
show context state =
    let
        find id list =
            Remote.toMaybe list |> Maybe.withDefault [] |> List.filter (\item -> item.id == id) |> List.head
    in
    case state.place of
        Overview ->
            state

        Plan id ->
            find id state.plans |> Maybe.map (\plan -> { state | plan = PlanEdit.fill plan state.plan }) |> Maybe.withDefault state

        Calendar id ->
            find id state.calendars |> Maybe.map (\calendar -> { state | calendar = CalendarEdit.fill context.settings calendar state.calendar }) |> Maybe.withDefault state


ended : Result Remote.Problem a -> Maybe Out
ended result =
    case result of
        Err error ->
            expired error

        Ok _ ->
            Nothing


expired : Remote.Problem -> Maybe Out
expired error =
    if KlarApi.sessionEnded error then
        Just SessionEnded

    else
        Nothing


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        l =
            Context.locale context
    in
    case msg of
        Focused ->
            ( state, Cmd.none, Nothing )

        GotPlans result ->
            ( show context { state | plans = Remote.settle state.plans result }, Cmd.none, ended result )

        GotCalendars result ->
            ( show context { state | calendars = Remote.settle state.calendars result }, Cmd.none, ended result )

        GotQueues result ->
            ( { state | queues = Remote.settle state.queues result }, Cmd.none, ended result )

        Retry ->
            open context state.place state

        SortMsg inner ->
            let
                ( sortable, cmd ) =
                    Sortable.update inner state.sortable

                before =
                    Remote.toMaybe state.plans |> Maybe.withDefault []

                after =
                    Sortable.reorder Ids.int .id state.sortable sortable before
            in
            if List.map .id after == List.map .id before then
                ( { state | sortable = sortable }, Cmd.map SortMsg cmd, Nothing )

            else
                let
                    ( next, saveCmd ) =
                        saveOrder l (List.map .id after) state
                in
                ( { next | sortable = sortable, plans = Remote.map (\_ -> after) state.plans, undo = Just (List.map .id before) }
                , Cmd.batch [ Cmd.map SortMsg cmd, saveCmd ]
                , Nothing
                )

        Undo ->
            case state.undo of
                Just previous ->
                    let
                        ( next, cmd ) =
                            saveOrder l previous state
                    in
                    ( { next | undo = Nothing }, Cmd.batch [ cmd, Klar.focus "sla-plans-region" Focused ], Nothing )

                Nothing ->
                    ( state, Cmd.none, Nothing )

        Ordered reply ->
            case Api.settle reply state of
                ( next, Ok plans ) ->
                    ( { next | plans = Remote.settle next.plans (Ok plans) }, Cmd.none, Nothing )

                ( next, Err error ) ->
                    ( { next | undo = Nothing }
                    , Api.get l "/api/sla/plans" Sla.plans GotPlans
                    , if KlarApi.sessionEnded error then
                        Just SessionEnded

                      else
                        Just (Notify Theme.Danger (Api.message l error))
                    )

        AskRecalculate ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open "sla-recalculate" state.confirm
            in
            ( { state | confirm = confirm, count = Nothing }
            , Cmd.batch [ Cmd.map ConfirmMsg cmd, Api.get l "/api/sla/recalculate" (D.field "active" D.int) GotCount ]
            , Nothing
            )

        GotCount (Ok count) ->
            ( { state | count = Just count }, Cmd.none, Nothing )

        GotCount (Err error) ->
            ( { state | confirm = ConfirmDialog.setFailed error state.confirm }, Cmd.none, expired error )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner state.confirm
            in
            ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, Nothing )

        Recalculate ->
            if ConfirmDialog.isBusy state.confirm then
                ( state, Cmd.none, Nothing )

            else
                let
                    ( next, cmd ) =
                        Api.writeAnew l { method = "POST", url = "/api/sla/recalculate", body = Nothing } Sla.recalculated Recalculated state
                in
                ( { next | confirm = ConfirmDialog.setBusy state.confirm }, cmd, Nothing )

        CancelRecalculate ->
            if ConfirmDialog.isBusy state.confirm then
                ( state, Cmd.none, Nothing )

            else
                closeConfirm state

        Recalculated reply ->
            case Api.settle reply state of
                ( settled, Ok done ) ->
                    let
                        ( next, cmd, _ ) =
                            closeConfirm settled
                    in
                    ( next
                    , cmd
                    , Just
                        (Notify Theme.Success
                            (Copy.p l
                                (String.fromInt done.active ++ " aktive saker er regnet ut på nytt; " ++ String.fromInt done.changed ++ " fikk nye frister.")
                                (String.fromInt done.active ++ " active tickets were recalculated; " ++ String.fromInt done.changed ++ " got new due times.")
                            )
                        )
                    )

                ( settled, Err error ) ->
                    ( { settled | confirm = ConfirmDialog.setFailed error settled.confirm }, Cmd.none, expired error )

        PlanMsg inner ->
            let
                ( plan, cmd, out ) =
                    PlanEdit.update context inner state.plan
            in
            ( { state | plan = plan }, Cmd.map PlanMsg cmd, out )

        CalendarMsg inner ->
            let
                ( calendar, cmd, out ) =
                    CalendarEdit.update context inner state.calendar
            in
            ( { state | calendar = calendar }, Cmd.map CalendarMsg cmd, out )


closeConfirm : State -> ( State, Cmd Msg, Maybe Out )
closeConfirm state =
    let
        ( confirm, cmd ) =
            ConfirmDialog.close state.confirm
    in
    ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, Nothing )


{-| The order says where every plan stands, so sending it twice does no harm.
-}
saveOrder : Locale -> List Int -> State -> ( State, Cmd Msg )
saveOrder l order =
    Api.writeAnew l { method = "PUT", url = "/api/sla/plans/order", body = Just (E.object [ ( "ids", E.list E.int order ) ]) } Sla.plans Ordered



-- VIEW


view : Context -> Place -> State -> Html Msg
view context place state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings
    in
    case place of
        Overview ->
            overview settings state

        Plan id ->
            editor settings
                state
                { title = nameIn id state.plans |> Maybe.withDefault (Route.Sla.title l place)
                , subtitle = Copy.p l "SLA-avtale" "SLA plan"
                , found = nameIn id state.plans /= Nothing
                , source = Remote.map (\_ -> ()) state.plans
                }
                (PlanEdit.view settings
                    { calendars = state.calendars
                    , queues = state.queues
                    , isLast = (Remote.toMaybe state.plans |> Maybe.withDefault [] |> List.reverse |> List.head |> Maybe.map .id) == Just id
                    , onRetry = Retry
                    , toMsg = PlanMsg
                    }
                    state.plan
                )

        Calendar id ->
            editor settings
                state
                { title = nameIn id state.calendars |> Maybe.withDefault (Route.Sla.title l place)
                , subtitle = Route.Sla.title l place
                , found = nameIn id state.calendars /= Nothing
                , source = Remote.map (\_ -> ()) state.calendars
                }
                (CalendarEdit.view settings state.calendar |> List.map (Html.map CalendarMsg))


nameIn : Int -> Remote (List { a | id : Int, name : String }) -> Maybe String
nameIn id list =
    Remote.toMaybe list |> Maybe.withDefault [] |> List.filter (\item -> item.id == id) |> List.head |> Maybe.map .name


editor : Settings -> State -> { title : String, subtitle : String, found : Bool, source : Remote () } -> List (Html Msg) -> Html Msg
editor settings _ config content =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title config.title
            , PageHeader.subtitle config.subtitle
            , PageHeader.backLink (Route.back l (Route.Sla Overview))
            ]
        , Layout.stack [ Layout.gap 4, Layout.id "sla-editor" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "sla-editor-region", RemoteView.loadingLabel (Copy.p l "Laster" "Loading"), RemoteView.settings settings ]
                config.source
                (\_ ->
                    if config.found then
                        content

                    else
                        [ Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Copy.p l "Den finnes ikke." "It does not exist.") ]
                )
            )
        ]


overview : Settings -> State -> Html Msg
overview settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Route.Sla.title l Overview)
            , PageHeader.subtitle (Copy.p l "Den første aktive avtalen som passer en sak, bestemmer fristene." "The first active plan that matches a ticket sets its due times.")
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.id "sla-recalculate", Button.icon Icon.refresh, Button.onClick AskRecalculate, Button.settings settings ] (Copy.p l "Regn ut aktive saker på nytt" "Recalculate active tickets") ]
            ]
        , case state.undo of
            Just _ ->
                Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.id "sla-order-saved" ]
                    [ Text.paragraph (Copy.p l "Rekkefølgen er lagret." "The order is saved.")
                    , Button.view [ Button.secondary, Button.small, Button.id "sla-order-undo", Button.onClick Undo, Button.settings settings ] (Copy.p l "Angre" "Undo")
                    ]

            Nothing ->
                Html.text ""
        , Layout.stack [ Layout.gap 2, Layout.id "sla-plans" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "sla-plans-region", RemoteView.loadingLabel (Copy.p l "Laster SLA-avtaler" "Loading SLA plans"), RemoteView.settings settings ]
                state.plans
                (\plans -> [ planList settings state plans ])
            )
        , Text.heading (Copy.p l "Åpningstider og fridager" "Hours and holidays")
        , Layout.stack [ Layout.gap 2, Layout.id "sla-calendars" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "sla-calendars-region", RemoteView.loadingLabel (Copy.p l "Laster kalendere" "Loading calendars"), RemoteView.settings settings ]
                state.calendars
                (\calendars -> [ Layout.grid [ Layout.minColumn 280, Layout.gap 3 ] (List.map (calendarCard settings) calendars) ])
            )
        ]


{-| The last plan catches what the others leave, so it stays last.
-}
planList : Settings -> State -> List Sla.Plan -> Html Msg
planList settings state plans =
    let
        l =
            Settings.locale settings

        last =
            List.length plans - 1

        item index plan =
            Sortable.item Ids.int plan.id plan.name (planCard settings state (index == last) plan)
                |> (if index == last then
                        Sortable.fixed

                    else
                        identity
                   )
    in
    Sortable.view SortMsg
        [ Sortable.ariaLabel (Copy.p l "Rekkefølge på SLA-avtalene" "Order of the SLA plans")
        , Sortable.moveButtons
        , Sortable.settings settings
        ]
        state.sortable
        (List.indexedMap item plans)


planCard : Settings -> State -> Bool -> Sla.Plan -> Html Msg
planCard settings state isLast plan =
    let
        l =
            Settings.locale settings

        targetLine t =
            Copy.priorityName l t.priority ++ ": " ++ String.join " / " (List.map (Copy.duration l) [ t.first, t.next, t.resolution ])
    in
    Card.view
        [ Card.title plan.name
        , Card.headingLevel 2
        , Card.actions
            [ if plan.active then
                Badge.status Theme.Success (Copy.p l "Aktiv" "Active")

              else
                Badge.status Theme.Neutral (Copy.p l "Av" "Off")
            , Button.view [ Button.secondary, Button.small, Button.id ("sla-plan-edit-" ++ String.fromInt plan.id), Button.href (Link.internal (Route.href (Route.Sla (Plan plan.id)))), Button.ariaLabel (Copy.p l "Rediger " "Edit " ++ plan.name), Button.settings settings ] (Copy.p l "Rediger" "Edit")
            ]
        ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Text.paragraph
                (if isLast then
                    Copy.matches l Nothing plan

                 else if plan.matchPlan == "" && plan.matchQueue == Nothing then
                    Copy.p l "Gjelder alle saker" "Applies to every ticket"

                 else
                    Copy.matches l (Maybe.map (queueWords l state.queues) plan.matchQueue) plan
                )
            , Text.paragraph (Copy.p l "Åpningstider: " "Business hours: " ++ plan.calendarName)
            , Text.caption (Copy.p l "Første svar / neste svar / løsning" "First response / next response / resolution")
            , Layout.row [ Layout.gap 4, Layout.wrap ] (List.map (targetLine >> Text.secondary) plan.targets)
            ]
        ]


{-| The queue of a plan in a sentence. The server lists every queue but the restricted ones this
person is not in.
-}
queueWords : Locale -> Remote (List QueueInfo) -> Int -> String
queueWords l queues id =
    case ( nameIn id queues, Remote.toMaybe queues ) of
        ( Nothing, Just _ ) ->
            Copy.aRestrictedQueue l

        ( name, _ ) ->
            Copy.p l "køen " "the queue " ++ Maybe.withDefault ("#" ++ String.fromInt id) name


calendarCard : Settings -> Sla.Calendar -> Html Msg
calendarCard settings calendar =
    let
        l =
            Settings.locale settings
    in
    Card.view
        [ Card.title calendar.name
        , Card.headingLevel 3
        , Card.actions [ Button.view [ Button.secondary, Button.small, Button.id ("sla-calendar-edit-" ++ String.fromInt calendar.id), Button.href (Link.internal (Route.href (Route.Sla (Calendar calendar.id)))), Button.ariaLabel (Copy.p l "Rediger " "Edit " ++ calendar.name), Button.settings settings ] (Copy.p l "Rediger" "Edit") ]
        ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Text.paragraph (Copy.hours l calendar.hours)
            , Text.secondary (String.fromInt (List.length calendar.holidays) ++ Copy.p l " fridager" " holidays")
            ]
        ]


overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    let
        l =
            Settings.locale settings
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.settings settings
        , ConfirmDialog.message
            (case state.count of
                Just count ->
                    Copy.p l
                        (String.fromInt count ++ " aktive saker får avtale og frister regnet ut på nytt fra avtalene og kalenderne slik de er nå. Løste og lukkede saker endres ikke.")
                        (String.fromInt count ++ " active tickets get their plan and due times worked out again from the plans and calendars as they are now. Solved and closed tickets do not change.")

                Nothing ->
                    Copy.p l "Teller aktive saker …" "Counting active tickets …"
            )
        , ConfirmDialog.confirmLabel (Copy.p l "Regn ut på nytt" "Recalculate")
        , ConfirmDialog.confirmDisabled (state.count == Nothing)
        , ConfirmDialog.onConfirm Recalculate
        , ConfirmDialog.onCancel CancelRecalculate
        ]
        state.confirm
        (Copy.p l "Regne ut aktive saker på nytt?" "Recalculate active tickets?")
    ]
