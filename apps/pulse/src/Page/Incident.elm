module Page.Incident exposing (Model, Msg, carryDraft, init, isDirty, shortcuts, subscriptions, update, view)

{-| Screen 16: one incident, as far as reading and responding. The header with the clock since it opened,
the timeline (newest first, "Load more"), the note composer, the state machine with its three events
(`a` acknowledge, `m` mitigated, `r` resolve after a question, `n` note) and the side cards. A refused
event (a second acknowledge) shows the server's sentence and the incident as it is now.
-}

import Api
import Api.Incidents as Incidents exposing (Detail, Event)
import Api.Telemetry as Telemetry exposing (Query)
import Browser.Dom
import Browser.Events
import Context exposing (Context, Out(..))
import Copy.Incidents as Copy
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Accordion as Accordion
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Format as Format
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.StateMachine as Machine
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Page.Incident.Actions as Actions
import Page.Incident.Cards as Cards
import Page.Incident.Events as Events
import Page.Incident.Side as Side
import Page.Incident.Status as Status exposing (Action(..))
import Page.Incident.Title as Title
import Page.Incident.Update as PublicUpdate
import Route
import Task
import Time
import TimeRange
import Ui
import Ui.Signals as Signals


type alias Model =
    { number : Int
    , detail : Remote Detail
    , events : Remote (List Event)
    , next : Maybe Int
    , total : Int
    , more : Remote Bool
    , metric : Remote Query
    , note : MarkdownEditor.State
    , noting : Bool
    , busy : Bool
    , pressed : Bool
    , confirm : ConfirmDialog.State
    , force : Maybe String
    , keys : KlarApi.Keys
    , actions : Actions.Model
    , title : InlineEdit.State
    , narrow : Bool
    , side : Accordion.State Side.Group
    , publicUpdate : PublicUpdate.Model
    }


type Msg
    = GotDetail Int (Result Remote.Problem Detail)
    | GotEvents Int (Result Remote.Problem Incidents.EventsPage)
    | GotMore Int (Result Remote.Problem Incidents.EventsPage)
    | GotMetric Int (Result Remote.Problem Query)
    | LoadMore
    | Retry
    | NoteMsg MarkdownEditor.Msg
    | AddNote
    | NoteAdded (KlarApi.Reply Event)
    | Do Action
    | Press Action
    | Done Action (KlarApi.Reply Detail)
    | ConfirmMsg ConfirmDialog.Msg
    | ResolveConfirmed
    | FocusNote
    | Focused
    | ActionsMsg Actions.Msg
    | TitleMsg InlineEdit.Msg
    | TitleSaved (KlarApi.Reply Detail)
    | Width Int
    | SideMsg (Accordion.Msg Side.Group)
    | UpdateMsg PublicUpdate.Msg


init : Context -> Int -> ( Model, Cmd Msg, List Out )
init ctx number =
    ( { number = number
      , detail = Remote.Loading
      , events = Remote.Loading
      , next = Nothing
      , total = 0
      , more = Remote.NotAsked
      , metric = Remote.NotAsked
      , note = MarkdownEditor.init "incident-note"
      , noting = False
      , busy = False
      , pressed = False
      , confirm = ConfirmDialog.init "resolve-dialog"
      , force = Nothing
      , keys = KlarApi.keys ctx.keySeed
      , actions = Actions.init ctx.keySeed
      , title = InlineEdit.init "incident-title" ""
      , narrow = False
      , side = Accordion.init "incident-side"
      , publicUpdate = PublicUpdate.init ctx.keySeed
      }
    , Cmd.batch [ loadDetail ctx number, loadEvents ctx number, Task.perform (\v -> Width (round v.viewport.width)) Browser.Dom.getViewport, loadPublic ctx number ]
    , []
    )


{-| The button of the state card that was pressed is off afterwards: the focus goes to the card. An action by its
key leaves the focus where the person has it.
-}
focusState : Bool -> Model -> Cmd Msg
focusState fromDialog model =
    if model.pressed || fromDialog then
        Klar.focus Status.machineId Focused

    else
        Cmd.none


loadPublic : Context -> Int -> Cmd Msg
loadPublic ctx number =
    if ctx.can "status.post" then
        Cmd.map UpdateMsg (PublicUpdate.load ctx number)

    else
        Cmd.none


subscriptions : Sub Msg
subscriptions =
    Browser.Events.onResize (\w _ -> Width w)


loadDetail : Context -> Int -> Cmd Msg
loadDetail ctx number =
    Api.get (Settings.locale ctx.settings) ("/incidents/" ++ String.fromInt number) Incidents.detailDecoder (GotDetail number)


loadEvents : Context -> Int -> Cmd Msg
loadEvents ctx number =
    Api.get (Settings.locale ctx.settings) (Incidents.eventsPath number Nothing) Incidents.eventsDecoder (GotEvents number)


{-| The error rate of the primary service from one hour before the incident opened to its end.
-}
loadMetric : Context -> Detail -> Cmd Msg
loadMetric ctx d =
    let
        opened =
            Time.posixToMillis d.row.openedAt

        until =
            Maybe.map Time.posixToMillis d.row.resolvedAt |> Maybe.withDefault (Time.posixToMillis (Signals.nowOf ctx.settings))
    in
    Telemetry.query (Settings.locale ctx.settings)
        { metric = "error_rate"
        , services = [ d.row.service.key ]
        , since = opened - 3600000
        , until = max (opened + 600000) until + 300000
        , compare = TimeRange.NoCompare
        }
        (GotMetric d.row.number)


{-| The note typed on the same incident before the session ended (Pages.carryDraft).
-}
carryDraft : Model -> Model -> Model
carryDraft old new =
    if old.number == new.number then
        { new | note = MarkdownEditor.setValue (MarkdownEditor.value old.note) new.note, publicUpdate = PublicUpdate.carryDraft old.publicUpdate new.publicUpdate }

    else
        new


{-| A note or a public update that is written and not sent.
-}
isDirty : Model -> Bool
isDirty model =
    not (String.isEmpty (String.trim (MarkdownEditor.value model.note))) || PublicUpdate.isDirty model.publicUpdate


shortcuts : Context -> (Msg -> msg) -> List (Shortcut.Shortcut msg)
shortcuts ctx wrap =
    let
        l =
            Settings.locale ctx.settings

        key letter label msg =
            Shortcut.shortcut (Shortcut.char letter) (Copy.shortcutGroup l) label (wrap msg)
    in
    (if ctx.can "incident.respond" then
        [ key 'a' (Copy.ackLabel l) (Do Ack)
        , key 'm' (Copy.mitigateLabel l) (Do Mitigate)
        , key 'r' (Copy.resolveLabel l) (Do Resolve)
        , key 'e' (Copy.escalateNow l) (ActionsMsg Actions.escalate)
        , key '+' (Copy.addResponder l) (ActionsMsg Actions.addResponder)
        ]

     else
        []
    )
        ++ (if ctx.can "incident.manage" then
                [ key 's' (Copy.severityShortcut l) (ActionsMsg Actions.changeSeverity), key 'c' (Copy.commanderShortcut l) (ActionsMsg Actions.assignCommander) ]

            else
                []
           )
        ++ [ Shortcut.shortcut (Shortcut.shift (Shortcut.char 'P')) (Copy.shortcutGroup l) (Copy.printShortcut l) (wrap (ActionsMsg Actions.print)) ]
        ++ (if ctx.can "incident.note" then
                [ key 'n' (Copy.noteShortcut l) FocusNote
                , Shortcut.shortcut (Shortcut.mod Shortcut.enter) (Copy.shortcutGroup l) (Copy.saveNoteShortcut l) (wrap AddNote) |> Shortcut.inInputs
                ]

            else
                []
           )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        ActionsMsg inner ->
            case Remote.toMaybe model.detail of
                Just d ->
                    let
                        ( actions, cmd, ( outs, changed ) ) =
                            Actions.update ctx d inner model.actions
                    in
                    ( { model | actions = actions }
                    , Cmd.batch
                        [ Cmd.map ActionsMsg cmd
                        , if changed then
                            Cmd.batch [ loadDetail ctx model.number, loadEvents ctx model.number ]

                          else
                            Cmd.none
                        ]
                    , outs
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        GotDetail number result ->
            if number /= model.number then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        ( { model
                            | detail = Remote.settle model.detail (Ok detail)
                            , metric = Remote.refresh model.metric |> loadingIfNew
                            , title = Title.sync detail model.title
                          }
                        , loadMetric ctx detail
                        , []
                        )

                    Err failure ->
                        ( { model | detail = Remote.settle model.detail (Err failure) }, Cmd.none, endsOn failure )

        Width w ->
            ( { model | narrow = w < Side.narrowBelow }, Cmd.none, [] )

        UpdateMsg inner ->
            let
                ( next, cmd, result ) =
                    PublicUpdate.update ctx model.number inner model.publicUpdate
            in
            ( { model | publicUpdate = next }
            , Cmd.batch [ Cmd.map UpdateMsg cmd, onlyWhenCmd result.fetch (loadEvents ctx model.number) ]
            , result.outs
            )

        SideMsg inner ->
            Accordion.update inner model.side |> (\( side, cmd ) -> ( { model | side = side }, Cmd.map SideMsg cmd, [] ))

        TitleMsg inner ->
            let
                ( edited, cmd ) =
                    InlineEdit.update inner model.title

                ( title, toSend ) =
                    Remote.toMaybe model.detail
                        |> Maybe.map (\d -> Title.confirmed l d { before = model.title, after = edited })
                        |> Maybe.withDefault ( edited, Nothing )

                ( keys, sent ) =
                    case ( toSend, Remote.toMaybe model.detail ) of
                        ( Just text, Just d ) ->
                            Api.send l "PATCH" ("/incidents/" ++ String.fromInt model.number) (Just (E.object [ ( "title", E.string text ), ( "version", E.int d.row.version ) ])) Incidents.detailDecoder TitleSaved model.keys

                        _ ->
                            ( model.keys, Cmd.none )
            in
            ( { model | title = title, keys = keys }, Cmd.batch [ Cmd.map TitleMsg cmd, sent ], [] )

        TitleSaved reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> titleSaved ctx l result { model | keys = keys })

        GotEvents number result ->
            if number /= model.number then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok page ->
                        ( { model | events = Remote.Loaded page.items, next = page.nextBefore, total = page.total, more = Remote.Loaded (page.nextBefore /= Nothing) }, Cmd.none, [] )

                    Err failure ->
                        ( { model | events = Remote.settle model.events (Err failure) }, Cmd.none, endsOn failure )

        GotMore number result ->
            if number /= model.number then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok page ->
                        ( { model
                            | events = Remote.map (\old -> old ++ page.items) model.events
                            , next = page.nextBefore
                            , total = page.total
                            , more = Remote.Loaded (page.nextBefore /= Nothing)
                          }
                        , Cmd.none
                        , []
                        )

                    Err failure ->
                        ( { model | more = Remote.Failed failure }, Cmd.none, endsOn failure )

        GotMetric number result ->
            if number /= model.number then
                ( model, Cmd.none, [] )

            else
                case Api.settle model.metric result of
                    ( remote, ended ) ->
                        ( { model | metric = remote }, Cmd.none, onlyIf ended SessionEnded )

        LoadMore ->
            ( { model | more = Remote.Loading }
            , Api.get l (Incidents.eventsPath model.number model.next) Incidents.eventsDecoder (GotMore model.number)
            , []
            )

        Retry ->
            ( { model | detail = Remote.refresh model.detail, events = Remote.refresh model.events }
            , Cmd.batch [ loadDetail ctx model.number, loadEvents ctx model.number ]
            , []
            )

        NoteMsg inner ->
            let
                ( note, cmd ) =
                    MarkdownEditor.update inner model.note
            in
            ( { model | note = note }, Cmd.map NoteMsg cmd, [] )

        Focused ->
            ( model, Cmd.none, [] )

        FocusNote ->
            ( model, Cmd.map NoteMsg (MarkdownEditor.focus model.note), [] )

        AddNote ->
            let
                body =
                    String.trim (MarkdownEditor.value model.note)
            in
            if String.isEmpty body || model.noting then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, cmd ) =
                        Incidents.addNote l model.number body NoteAdded model.keys
                in
                ( { model | noting = True, keys = keys }, cmd, [] )

        NoteAdded reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> noteAdded l result { model | keys = keys })

        Do action ->
            case currentStatus model |> Maybe.andThen (\status -> Machine.transition action (Status.machine l status)) of
                Nothing ->
                    ( model, Cmd.none, [] )

                Just _ ->
                    if model.busy then
                        ( model, Cmd.none, [] )

                    else if action == Resolve then
                        let
                            ( confirm, cmd ) =
                                ConfirmDialog.open (Status.eventId l Resolve (currentStatus model |> Maybe.withDefault "triggered")) model.confirm
                        in
                        ( { model | confirm = confirm, force = Nothing }, Cmd.map ConfirmMsg cmd, [] )

                    else
                        send ctx action False model

        Press action ->
            -- Resolve asks first, and its dialog says itself when it is done
            update ctx (Do action) { model | pressed = action /= Resolve }

        ResolveConfirmed ->
            send ctx Resolve (model.force /= Nothing) { model | confirm = ConfirmDialog.setBusy model.confirm }

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        Done action reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> done ctx l action result { model | keys = keys })


done : Context -> Locale -> Action -> Result Remote.Problem Detail -> Model -> ( Model, Cmd Msg, List Out )
done ctx l action result model =
    case result of
        Ok detail ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm
            in
            ( { model | busy = False, pressed = False, confirm = confirm, force = Nothing, detail = Remote.Loaded detail, metric = Remote.refresh model.metric }
            , Cmd.batch [ Cmd.map ConfirmMsg cmd, loadEvents ctx model.number, loadMetric ctx detail, focusState (action == Resolve) model ]
            , [ Notify Theme.Success (Copy.done l (Status.actionName action) (Copy.label model.number)), PagesChanged ]
            )

        Err failure ->
            let
                current =
                    Remote.extension "current" Incidents.detailDecoder failure

                next =
                    { model | busy = False, pressed = False, detail = Maybe.map Remote.Loaded current |> Maybe.withDefault model.detail }
            in
            if KlarApi.code failure == "alertStillFiring" then
                -- the same question with what is in the way, and Resolve anyway: not a failure beside it
                ( { next | force = Just (Api.explain l failure), confirm = ConfirmDialog.setFailed failure model.confirm |> ConfirmDialog.clearFailure }, Cmd.none, [] )

            else if KlarApi.sessionEnded failure then
                ( next, Cmd.none, [ SessionEnded ] )

            else
                let
                    ( confirm, cmd ) =
                        ConfirmDialog.close model.confirm
                in
                ( { next | confirm = confirm, force = Nothing }
                , Cmd.batch [ Cmd.map ConfirmMsg cmd, loadEvents ctx model.number, focusState False model ]
                , [ Notify Theme.Danger (Api.explain l failure) ]
                )


noteAdded : Locale -> Result Remote.Problem Event -> Model -> ( Model, Cmd Msg, List Out )
noteAdded l result model =
    case result of
        Ok event ->
            ( { model
                | noting = False
                , note = MarkdownEditor.setValue "" model.note
                , events = Remote.map ((::) event) model.events
                , total = model.total + 1
              }
            , Cmd.none
            , [ Notify Theme.Success (Copy.noteAdded l) ]
            )

        Err failure ->
            ( { model | noting = False }, Cmd.none, failed l failure )


titleSaved : Context -> Locale -> Result Remote.Problem Detail -> Model -> ( Model, Cmd Msg, List Out )
titleSaved ctx l result model =
    case result of
        Ok detail ->
            ( { model | detail = Remote.Loaded detail, title = InlineEdit.setValue detail.row.title model.title |> InlineEdit.saved }
            , loadEvents ctx model.number
            , []
            )

        Err failure ->
            let
                current =
                    Remote.extension "current" Incidents.detailDecoder failure
            in
            ( { model
                | title = Title.refused l current failure model.title
                , detail = Maybe.map Remote.Loaded current |> Maybe.withDefault model.detail
              }
            , Cmd.none
            , onlyIf (KlarApi.sessionEnded failure) SessionEnded
            )


loadingIfNew : Remote a -> Remote a
loadingIfNew remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other


send : Context -> Action -> Bool -> Model -> ( Model, Cmd Msg, List Out )
send ctx action force model =
    case Remote.toMaybe model.detail of
        Just d ->
            let
                ( keys, cmd ) =
                    Incidents.transition (Settings.locale ctx.settings) d.row (Status.actionName action) force (Done action) model.keys
            in
            ( { model | busy = True, keys = keys }, cmd, [] )

        Nothing ->
            ( model, Cmd.none, [] )


endsOn : Remote.Problem -> List Out
endsOn failure =
    onlyIf (KlarApi.sessionEnded failure) SessionEnded


failed : Locale -> Remote.Problem -> List Out
failed l failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger (Api.explain l failure) ]


onlyWhenCmd : Bool -> Cmd msg -> Cmd msg
onlyWhenCmd yes cmd =
    if yes then
        cmd

    else
        Cmd.none


onlyWhen : Bool -> String -> Maybe String
onlyWhen yes text =
    if yes then
        Just text

    else
        Nothing


onlyIf : Bool -> a -> List a
onlyIf yes value =
    if yes then
        [ value ]

    else
        []


currentStatus : Model -> Maybe String
currentStatus model =
    Remote.toMaybe model.detail |> Maybe.map (.row >> .status)


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        d =
            Remote.toMaybe model.detail

        now =
            Signals.nowOf ctx.settings

        age row =
            let
                ms =
                    Time.posixToMillis (Maybe.withDefault now row.resolvedAt) - Time.posixToMillis row.openedAt
            in
            if ms < 60000 then
                Copy.underAMinute l

            else
                Format.duration l ms
    in
    { header =
        PageHeader.view
            ([ PageHeader.title (Copy.label model.number ++ (Maybe.map (\x -> " " ++ x.row.title) d |> Maybe.withDefault ""))
             , PageHeader.backLink { href = Route.href Route.Incidents, label = Copy.backToList l }
             ]
                ++ (case d of
                        Just x ->
                            [ PageHeader.badges
                                [ Badge.view [ Badge.tone (Cards.tone x.row.severity), Badge.settings ctx.settings ] (Copy.severityName l x.row.severity)
                                , Badge.view [ Badge.tone (Cards.tone x.row.status), Badge.dot, Badge.settings ctx.settings ] (Copy.statusName l x.row.status)
                                ]
                            , PageHeader.subtitle (Copy.openedAgo l (Ui.timeText ctx.settings x.row.openedAt) (age x.row) (x.row.resolvedAt /= Nothing))
                            , PageHeader.actions
                                [ Html.map ActionsMsg (Actions.menu ctx x model.actions)
                                , Link.view [ Link.id "print-incident", Link.newTab, Link.settings ctx.settings ] (Link.internal (Route.href (Route.PrintIncident model.number))) (Copy.print l)
                                ]
                            ]

                        Nothing ->
                            []
                   )
            )
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "incident", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.detail
                (\x -> [ columns ctx model x ])
            )
    , overlays = resolveDialog ctx model :: (Maybe.map (\x -> Actions.overlays ctx x model.actions |> List.map (Overlay.map ActionsMsg)) d |> Maybe.withDefault [])
    }


resolveDialog : Context -> Model -> Overlay Msg
resolveDialog ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (Maybe.withDefault (Copy.resolveBody l) model.force)
        , ConfirmDialog.confirmLabel
            (if model.force /= Nothing then
                Copy.resolveAnyway l

             else
                Copy.resolveLabel l
            )
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.onConfirm ResolveConfirmed
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (Copy.resolveTitle l (Copy.label model.number))


columns : Context -> Model -> Detail -> Html Msg
columns ctx model d =
    let
        side =
            Side.view ctx model.narrow SideMsg model.side d (Html.map ActionsMsg (Actions.rollbackButton ctx d))

        state =
            Status.card ctx { busy = model.busy, onAction = Press } d.row.status
    in
    if model.narrow then
        -- one column: the timeline and its cards first, the side cards in the accordion after them
        Layout.stack [ Layout.gap 4 ] (state :: main_ ctx model d ++ [ side ])

    else
        -- the state over the whole width: its boxes need it (see Page.Incident.Status)
        Layout.stack [ Layout.gap 4 ]
            [ state
            , Layout.grid [ Layout.gap 4, Layout.columns 3, Layout.minColumn 280 ]
                [ Layout.stack [ Layout.gap 4, Layout.columnSpan 2 ] (main_ ctx model d)
                , side
                ]
            ]


main_ : Context -> Model -> Detail -> List (Html Msg)
main_ ctx model d =
    let
        l =
            Settings.locale ctx.settings
    in
    [ Card.view [ Card.title (Copy.titleEdit l), Card.headingLevel 2 ]
        [ InlineEdit.view TitleMsg
            [ InlineEdit.ariaLabel (Copy.titleEdit l)
            , InlineEdit.required
            , InlineEdit.maxLength 140
            , InlineEdit.validate (\text -> Locale.pick l { en = "Use 5 to 140 characters.", nb = "Bruk 5 til 140 tegn." } |> onlyWhen (String.length (String.trim text) < 5))
            , InlineEdit.disabled (not (ctx.can "incident.respond"))
            , InlineEdit.settings ctx.settings
            ]
            model.title
        ]
    , if String.isEmpty d.summary then
        Html.text ""

      else
        Card.view [ Card.title (Copy.summaryHeading l), Card.headingLevel 2 ] [ Html.text d.summary ]
    , if ctx.can "incident.note" && ctx.can "status.post" then
        PublicUpdate.view ctx UpdateMsg model.publicUpdate (composer ctx model)

      else if ctx.can "incident.note" then
        composer ctx model

      else
        Html.text ""
    , Html.map ActionsMsg (Actions.postmortemCard ctx d model.actions)
    , Cards.chart ctx d model.metric Retry
    , Card.view [ Card.title (Copy.timelineHeading l), Card.headingLevel 2 ] [ timeline ctx model d ]
    ]


composer : Context -> Model -> Html Msg
composer ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view [ Card.title (Copy.noteHeading l), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 2 ]
            [ MarkdownEditor.view NoteMsg
                [ MarkdownEditor.label (Copy.noteHeading l)
                , MarkdownEditor.labelHidden
                , MarkdownEditor.placeholder (Copy.notePlaceholder l)
                , MarkdownEditor.rows 4
                , MarkdownEditor.maxLength 4000
                , MarkdownEditor.onCtrlEnter AddNote
                , MarkdownEditor.settings ctx.settings
                ]
                model.note
            , Layout.row [ Layout.justifyEnd ]
                [ Button.view
                    [ Button.primary
                    , Button.id "note-add"
                    , Button.loading model.noting
                    , Button.onClick AddNote
                    , Button.settings ctx.settings
                    ]
                    (Copy.addNote l)
                ]
            ]
        ]


timeline : Context -> Model -> Detail -> Html Msg
timeline ctx model d =
    let
        l =
            Settings.locale ctx.settings
    in
    Timeline.viewRemote
        [ Timeline.id "incident-timeline"
        , Timeline.ariaLabel (Copy.timelineHeading l)
        , Timeline.emptyTitle (Copy.noEvents l)
        , Timeline.headingLevel 3
        , Timeline.total model.total
        , Timeline.loadMore LoadMore model.more
        , Timeline.onRetry Retry
        , Timeline.settings ctx.settings
        ]
        (Remote.map (withSuspect l model d >> List.map (Events.view ctx.settings)) model.events)


{-| The deploy the server suspects is a row of the timeline too, at its own time, once the oldest events are in.
-}
withSuspect : Locale -> Model -> Detail -> List Event -> List Event
withSuspect l model d events =
    case ( d.suspect, model.next ) of
        ( Just s, Nothing ) ->
            events ++ [ { id = -s.id, at = s.at, kind = "deploy", actor = s.author, body = Copy.deployEvent l s.serviceName s.versionTag, isPublic = False } ]

        _ ->
            events
