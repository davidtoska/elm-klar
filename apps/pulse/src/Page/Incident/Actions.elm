module Page.Incident.Actions exposing (Model, Msg, addResponder, assignCommander, changeSeverity, escalate, init, menu, overlays, postmortemCard, print, rollbackButton, update)

{-| The incident's menu (S19): Escalate now (`e`), Add responder (`+`, a person searched on the server, in a
`Modal`), Change severity, Assign commander (sent with the incident's version) and Merge into (an open incident searched
on the server), all three `incident.manage`, and
Roll back on the Suspect deploy card behind a `ConfirmDialog`. Every answer that changed the incident is told
to the page, which loads the incident and its timeline again.
-}

import Api
import Api.Incidents as Incidents exposing (Detail)
import Api.Postmortems as Postmortems
import Context exposing (Context, Out(..))
import Copy.Incidents exposing (label, severityName)
import Copy.OnCall exposing (ownedBy)
import Copy.Paging as Paging
import Copy.Postmortems as Learn
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Teams
import Time
import Ui.Signals as Signals
import Url


type Dialog
    = Responder
    | Severity
    | Commander
    | Merge


type alias Model =
    { menu : Menu.State
    , modal : Modal.State
    , dialog : Dialog
    , person : Select.State Int
    , severity : Select.State String
    , people : Remote (List (Select.Option Int))
    , missing : Bool
    , busy : Bool
    , rollback : ConfirmDialog.State
    , reopen : ConfirmDialog.State
    , counter : Int
    }


{-| What a request asked for, so the answer can say it.
-}
type Asked
    = SomeonePaged
    | NewCommander
    | NewSeverity


type Msg
    = MenuMsg Menu.Msg
    | ModalMsg Modal.Msg
    | Open Dialog
    | PersonMsg (Select.Msg Int)
    | SeverityMsg (Select.Msg String)
    | GotPeople String (Result Api.Failure (List (Select.Option Int)))
    | RetryPeople
    | Apply
    | Focused
    | Escalate
    | Print
    | Applied Asked (Result Api.Failure Detail)
    | MergedInto (Result Api.Failure Int)
    | AskRollback
    | ConfirmMsg ConfirmDialog.Msg
    | RollbackConfirmed Int
    | RolledBack (Result Api.Failure ())
    | AskReopen
    | ReopenMsg ConfirmDialog.Msg
    | ReopenConfirmed
    | Reopened (Result Api.Failure Detail)
    | StartPostmortem
    | Started (Result Api.Failure Postmortems.Detail)


init : Model
init =
    { menu = Menu.init "incident-menu"
    , modal = Modal.init "incident-action"
    , dialog = Responder
    , person = Select.init "action-person"
    , severity = Select.init "action-severity"
    , people = Remote.NotAsked
    , missing = False
    , busy = False
    , rollback = ConfirmDialog.init "rollback-dialog"
    , reopen = ConfirmDialog.init "reopen-dialog"
    , counter = 0
    }


escalate : Msg
escalate =
    Escalate


addResponder : Msg
addResponder =
    Open Responder


changeSeverity : Msg
changeSeverity =
    Open Severity


assignCommander : Msg
assignCommander =
    Open Commander


{-| Opens the print document (COMMON 1.19); the key is Shift+P, since `p` pauses refresh elsewhere.
-}
print : Msg
print =
    Print


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


searchPeople : Locale -> String -> Cmd Msg
searchPeople l q =
    Api.get l
        ("/users?active=1&pageSize=20&sort=name&dir=asc&q=" ++ Url.percentEncode q)
        (D.field "items" (D.list (D.map2 Select.option (D.field "id" D.int) (D.field "name" D.string))))
        (GotPeople q)


{-| The open incidents this one can be merged into, by number, title or service.
-}
searchIncidents : Locale -> Int -> String -> Cmd Msg
searchIncidents l self q =
    Api.get l
        ("/incidents?pageSize=20&sort=number&dir=desc&rule="
            ++ Url.percentEncode (E.encode 0 (Rule.encode (Rule.allOf [ Rule.anyOf (List.map (Rule.is "status") [ "triggered", "acknowledged", "mitigated" ]) ])))
            ++ "&q="
            ++ Url.percentEncode q
        )
        (D.field "items" (D.list Incidents.rowDecoder)
            |> D.map (List.filter (\r -> r.number /= self) >> List.map (\r -> Select.option r.number (label r.number ++ ": " ++ r.title)))
        )
        (GotPeople q)


post : Context -> Model -> Asked -> String -> String -> Maybe E.Value -> Cmd Msg
post ctx model asked method path body =
    Api.send (Settings.locale ctx.settings) method path (ctx.keySeed ++ "-action-" ++ String.fromInt model.counter) body Incidents.detailDecoder (Applied asked)


{-| The third value is True when the incident changed and the page should load it again.
-}
update : Context -> Detail -> Msg -> Model -> ( Model, Cmd Msg, ( List Out, Bool ) )
update ctx d msg model =
    let
        l =
            Settings.locale ctx.settings

        path =
            "/incidents/" ++ String.fromInt d.row.number

        search q =
            if model.dialog == Merge then
                searchIncidents l d.row.number q

            else
                searchPeople l q

        quiet ( m, c ) =
            ( m, c, ( [], False ) )

        counted =
            { model | counter = model.counter + 1, busy = True }
    in
    case msg of
        MenuMsg inner ->
            Menu.update inner model.menu |> Tuple.mapBoth (\m -> { model | menu = m }) (Cmd.map MenuMsg) |> quiet

        ModalMsg inner ->
            Modal.update inner model.modal |> Tuple.mapBoth (\m -> { model | modal = m }) (Cmd.map ModalMsg) |> quiet

        Open dialog ->
            let
                ( modal, cmd ) =
                    Modal.open (Menu.triggerId model.menu) model.modal
            in
            ( { model
                | dialog = dialog
                , modal = modal
                , person = Select.clear model.person
                , missing = False
                , severity = Select.setValue (Just d.row.severity) model.severity
                , people =
                    if dialog == Merge then
                        Remote.Loading

                    else
                        Remote.NotAsked
              }
            , Cmd.batch
                [ Cmd.map ModalMsg cmd
                , if dialog == Merge then
                    searchIncidents l d.row.number ""

                  else
                    Cmd.none
                ]
            , ( [], False )
            )

        PersonMsg inner ->
            let
                ( person, cmd ) =
                    Select.update inner model.person

                q =
                    Select.query person

                missing =
                    model.missing && Select.value person == Nothing
            in
            if q /= Select.query model.person && (String.length q >= 1 || model.dialog == Merge) then
                ( { model | person = person, missing = missing, people = Remote.refresh model.people }, Cmd.batch [ Cmd.map PersonMsg cmd, search q ], ( [], False ) )

            else
                ( { model | person = person, missing = missing }, Cmd.map PersonMsg cmd, ( [], False ) )

        SeverityMsg inner ->
            Select.update inner model.severity |> Tuple.mapBoth (\s -> { model | severity = s }) (Cmd.map SeverityMsg) |> quiet

        GotPeople q result ->
            if q /= Select.query model.person then
                ( model, Cmd.none, ( [], False ) )

            else
                case Api.settle model.people result of
                    ( people, ended ) ->
                        ( { model | people = people }, Cmd.none, ( ifEnded ended, False ) )

        RetryPeople ->
            ( { model | people = Remote.refresh model.people }, search (Select.query model.person), ( [], False ) )

        Apply ->
            if model.busy then
                ( model, Cmd.none, ( [], False ) )

            else
                case ( model.dialog, Select.value model.person, Select.value model.severity ) of
                    ( Responder, Just id, _ ) ->
                        ( counted, post ctx model SomeonePaged "POST" (path ++ "/responders") (Just (E.object [ ( "userId", E.int id ) ])), ( [], False ) )

                    ( Commander, Just id, _ ) ->
                        ( counted, post ctx model NewCommander "PATCH" path (Just (E.object [ ( "commanderId", E.int id ), ( "version", E.int d.row.version ) ])), ( [], False ) )

                    ( Merge, Just into, _ ) ->
                        ( counted
                        , Api.send l "POST" (path ++ "/merge") (ctx.keySeed ++ "-action-" ++ String.fromInt model.counter) (Just (E.object [ ( "intoNumber", E.int into ) ])) (D.succeed into) MergedInto
                        , ( [], False )
                        )

                    ( Severity, _, Just sev ) ->
                        ( counted, post ctx model NewSeverity "PATCH" path (Just (E.object [ ( "severity", E.string sev ), ( "version", E.int d.row.version ) ])), ( [], False ) )

                    _ ->
                        ( { model | missing = True }, Klar.focus "action-person" Focused, ( [], False ) )

        Focused ->
            ( model, Cmd.none, ( [], False ) )

        Print ->
            ( model, Cmd.none, ( [ Go (Route.PrintIncident d.row.number) ], False ) )

        Escalate ->
            if model.busy || not (List.member d.row.status [ "triggered", "acknowledged" ]) then
                ( model, Cmd.none, ( [], False ) )

            else
                ( counted, post ctx model SomeonePaged "POST" (path ++ "/escalate") Nothing, ( [], False ) )

        Applied asked result ->
            let
                ( modal, cmd ) =
                    Modal.close model.modal
            in
            case result of
                Ok changed ->
                    ( { model | busy = False, modal = modal }, Cmd.map ModalMsg cmd, ( [ said l asked changed, PagesChanged ], True ) )

                Err failure ->
                    ( { model | busy = False }, Cmd.none, ( failed failure, True ) )

        MergedInto (Ok into) ->
            ( { model | busy = False, modal = Modal.init "incident-action" }
            , Cmd.none
            , ( [ Notify Theme.Success (pick l (label d.row.number ++ " was merged into " ++ label into ++ ".") (label d.row.number ++ " ble slått sammen med " ++ label into ++ ".")), Go (Route.Incident into) ], False )
            )

        MergedInto (Err failure) ->
            ( { model | busy = False }, Cmd.none, ( failed failure, False ) )

        AskRollback ->
            ConfirmDialog.open "rollback-deploy" model.rollback |> Tuple.mapBoth (\c -> { model | rollback = c }) (Cmd.map ConfirmMsg) |> quiet

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.rollback |> Tuple.mapBoth (\c -> { model | rollback = c }) (Cmd.map ConfirmMsg) |> quiet

        RollbackConfirmed id ->
            ( { counted | rollback = ConfirmDialog.setBusy model.rollback }
            , Api.send l "POST" ("/deploys/" ++ String.fromInt id ++ "/rollback") (ctx.keySeed ++ "-rollback-" ++ String.fromInt model.counter) Nothing (D.succeed ()) RolledBack
            , ( [], False )
            )

        RolledBack (Ok ()) ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.rollback
            in
            -- a badge takes the place of the button that opened the question
            ( { model | busy = False, rollback = confirm }, Cmd.batch [ Cmd.map ConfirmMsg cmd, Klar.focus "suspect-deploy" Focused ], ( [ Notify Theme.Success (pick l "Rolled back." "Rullet tilbake.") ], True ) )

        RolledBack (Err failure) ->
            ( { model | busy = False, rollback = ConfirmDialog.setFailed (Api.toProblem failure) model.rollback }, Cmd.none, ( ifEnded (Api.endsSession failure), False ) )

        AskReopen ->
            ConfirmDialog.open (Menu.triggerId model.menu) model.reopen |> Tuple.mapBoth (\c -> { model | reopen = c }) (Cmd.map ReopenMsg) |> quiet

        ReopenMsg inner ->
            ConfirmDialog.update inner model.reopen |> Tuple.mapBoth (\c -> { model | reopen = c }) (Cmd.map ReopenMsg) |> quiet

        ReopenConfirmed ->
            ( { counted | reopen = ConfirmDialog.setBusy model.reopen }
            , Incidents.transition l (ctx.keySeed ++ "-reopen-" ++ String.fromInt model.counter) d.row.number "reopen" False Reopened
            , ( [], False )
            )

        Reopened (Ok _) ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.reopen
            in
            ( { model | busy = False, reopen = confirm }
            , Cmd.map ReopenMsg cmd
            , ( [ Notify Theme.Success (pick l (label d.row.number ++ " is open again.") (label d.row.number ++ " er åpen igjen.")), PagesChanged ], True )
            )

        Reopened (Err failure) ->
            ( { model | busy = False, reopen = ConfirmDialog.setFailed (Api.toProblem failure) model.reopen }, Cmd.none, ( ifEnded (Api.endsSession failure), False ) )

        StartPostmortem ->
            if model.busy then
                ( model, Cmd.none, ( [], False ) )

            else
                ( counted, Postmortems.start l (ctx.keySeed ++ "-postmortem-" ++ String.fromInt model.counter) d.row.number Started, ( [], False ) )

        Started (Ok made) ->
            ( { model | busy = False }, Cmd.none, ( [ Notify Theme.Success (Learn.started l), Go (Route.Postmortem made.row.id) ], False ) )

        Started (Err failure) ->
            -- somebody else may have started it: the page loads again and offers to open it
            ( { model | busy = False }, Cmd.none, ( failed failure, True ) )


{-| What was done, with the name: the row it adds is easily missed, also under the toast itself.
-}
said : Locale -> Asked -> Detail -> Out
said l asked d =
    case asked of
        SomeonePaged ->
            case d.paged of
                Just p ->
                    Notify Theme.Success (Paging.paged l { name = Maybe.map .name p.user |> Maybe.withDefault "-", level = p.level })

                Nothing ->
                    Notify Theme.Warning (Paging.nobodyLeft l)

        NewCommander ->
            Notify Theme.Success (Paging.commander l (Maybe.map .name d.row.commander |> Maybe.withDefault "-"))

        NewSeverity ->
            Notify Theme.Success (Paging.severity l (label d.row.number) (severityName l d.row.severity))


ifEnded : Bool -> List Out
ifEnded ended =
    if ended then
        [ SessionEnded ]

    else
        []


failed : Api.Failure -> List Out
failed failure =
    if Api.endsSession failure then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


menu : Context -> Detail -> Model -> Html Msg
menu ctx d model =
    let
        l =
            Settings.locale ctx.settings

        open =
            List.member d.row.status [ "triggered", "acknowledged" ]

        respond =
            if ctx.can "incident.respond" then
                [ Menu.item (pick l "Escalate now" "Eskaler nå") Escalate |> Menu.withShortcut (Shortcut.char 'e') |> disabledUnless open
                , Menu.item (pick l "Add responder" "Legg til responder") (Open Responder) |> Menu.withShortcut (Shortcut.char '+')
                ]

            else
                []

        -- the server reopens for seven days, and never an incident that was merged into another
        canReopen =
            case d.row.resolvedAt of
                Just at ->
                    d.row.mergedInto == Nothing && Time.posixToMillis (Signals.nowOf ctx.settings) - Time.posixToMillis at <= 7 * 86400000

                Nothing ->
                    False

        reopenItem =
            if d.row.status /= "resolved" then
                []

            else if canReopen then
                [ Menu.item (pick l "Reopen ..." "Gjenåpne ...") AskReopen ]

            else
                [ Menu.item (pick l "Reopen" "Gjenåpne") AskReopen
                    |> Menu.withHint
                        (if d.row.mergedInto == Nothing then
                            pick l "within 7 days only" "bare innen 7 dager"

                         else
                            pick l "merged" "slått sammen"
                        )
                    |> Menu.disabledItem
                ]

        manage =
            if ctx.can "incident.manage" then
                [ Menu.separator ]
                    ++ reopenItem
                    ++ [ Menu.item (pick l "Change severity" "Endre alvorlighet") (Open Severity) |> Menu.withShortcut (Shortcut.char 's')
                       , Menu.item (pick l "Assign commander" "Velg leder") (Open Commander) |> Menu.withShortcut (Shortcut.char 'c')
                       , Menu.item (pick l "Merge into ..." "Slå sammen med ...") (Open Merge) |> disabledUnless (d.row.status /= "resolved")
                       ]

            else
                []
    in
    if List.isEmpty respond && List.isEmpty manage then
        Html.text ""

    else
        Menu.view MenuMsg [ Menu.label (pick l "Actions" "Handlinger"), Menu.items (respond ++ manage), Menu.alignEnd, Menu.settings ctx.settings ] model.menu


disabledUnless : Bool -> Menu.Item msg -> Menu.Item msg
disabledUnless ok item =
    if ok then
        item

    else
        Menu.disabledItem item


{-| On a resolved incident (plan X4): the postmortem it has, or the button that starts one. The card has no
button for a person who may not write one.
-}
postmortemCard : Context -> Detail -> Model -> Html Msg
postmortemCard ctx d model =
    let
        l =
            Settings.locale ctx.settings

        card body =
            Card.view [ Card.title (Learn.startTitle l), Card.headingLevel 2, Card.id "incident-postmortem" ] [ Layout.stack [ Layout.gap 3, Layout.alignStart ] body ]
    in
    case d.postmortemId of
        Just id ->
            card [ Button.view [ Button.id "open-postmortem", Button.href (Link.internal (Route.href (Route.Postmortem id))), Button.settings ctx.settings ] (Learn.open l) ]

        Nothing ->
            if d.row.status == "resolved" && ctx.can "postmortem.edit" then
                card
                    [ Text.muted (Learn.startBody l)
                    , Button.view [ Button.primary, Button.id "start-postmortem", Button.loading model.busy, Button.onClick StartPostmortem, Button.settings ctx.settings ] (Learn.start l)
                    ]

            else
                Html.text ""


{-| Roll back: open to the team that owns the service; anyone else sees whose it is.
-}
rollbackButton : Context -> Detail -> Html Msg
rollbackButton ctx d =
    let
        l =
            Settings.locale ctx.settings

        button owned =
            Button.view [ Button.small, Button.id "rollback-deploy", Button.disabled (not owned), Button.onClick AskRollback, Button.settings ctx.settings ] (pick l "Roll back" "Rull tilbake")
    in
    case d.suspect of
        Just s ->
            if ctx.can "service.edit" && not s.rolledBack then
                if Teams.owns ctx s.teamId then
                    button True

                else
                    Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ] [ button False, Text.caption (ownedBy l s.teamName) ]

            else
                Html.text ""

        Nothing ->
            Html.text ""


overlays : Context -> Detail -> Model -> List (Overlay Msg)
overlays ctx d model =
    let
        l =
            Settings.locale ctx.settings

        ( title, field, verb ) =
            case model.dialog of
                Responder ->
                    ( pick l "Add responder" "Legg til responder", personField (pick l "Person to page" "Person som varsles"), pick l "Page the person" "Varsle personen" )

                Commander ->
                    ( pick l "Assign commander" "Velg leder", personField (pick l "Commander" "Leder"), pick l "Assign" "Velg" )

                Merge ->
                    ( pick l "Merge into" "Slå sammen med"
                    , Layout.stack [ Layout.gap 3 ]
                        [ Text.muted (pick l "Its services and alerts move to the other incident, and this one is closed. It cannot be undone." "Tjenestene og varslene flyttes til den andre hendelsen, og denne lukkes. Det kan ikke angres.")
                        , personField (pick l "Open incident" "Åpen hendelse")
                        ]
                    , pick l "Merge" "Slå sammen"
                    )

                Severity ->
                    ( pick l "Change severity" "Endre alvorlighet"
                    , Select.view SeverityMsg
                        [ Select.label (pick l "Severity" "Alvorlighet")
                        , Select.options (List.map (\s -> Select.option s (severityName l s)) [ "sev1", "sev2", "sev3", "sev4" ])
                        , Select.settings ctx.settings
                        ]
                        model.severity
                    , pick l "Save" "Lagre"
                    )

        personField text =
            Select.view PersonMsg [ Select.label text, Select.remote model.people, Select.serverSearch, Select.onRetry RetryPeople, Select.errorMaybe missing, Select.settings ctx.settings ] model.person

        missing =
            if not model.missing then
                Nothing

            else if model.dialog == Merge then
                Just (pick l "Choose an incident." "Velg en hendelse.")

            else
                Just (pick l "Choose a person." "Velg en person.")
    in
    [ Modal.view ModalMsg
        [ Modal.subtitle (label d.row.number)
        , Modal.busy model.busy
        , Modal.footer
            [ Button.view [ Button.primary, Button.id "action-apply", Button.loading model.busy, Button.onClick Apply, Button.settings ctx.settings ] verb ]
        , Modal.settings ctx.settings
        ]
        model.modal
        title
        [ field ]
    , ConfirmDialog.view ReopenMsg
        [ ConfirmDialog.message (pick l "The incident is open again, and the people on call are responsible for it until it is resolved." "Hendelsen er åpen igjen, og de som har vakt, har ansvaret til den er løst.")
        , ConfirmDialog.confirmLabel (pick l "Reopen" "Gjenåpne")
        , ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.onConfirm ReopenConfirmed
        , ConfirmDialog.settings ctx.settings
        ]
        model.reopen
        (pick l ("Reopen " ++ label d.row.number ++ "?") ("Gjenåpne " ++ label d.row.number ++ "?"))
    , case d.suspect of
        Just s ->
            ConfirmDialog.view ConfirmMsg
                [ ConfirmDialog.message (pick l ("Roll back " ++ s.serviceName ++ " " ++ s.versionTag ++ "? The previous version is deployed again.") ("Rulle tilbake " ++ s.serviceName ++ " " ++ s.versionTag ++ "? Forrige versjon rulles ut igjen."))
                , ConfirmDialog.confirmLabel (pick l "Roll back" "Rull tilbake")
                , ConfirmDialog.tone Theme.Warning
                , ConfirmDialog.onConfirm (RollbackConfirmed s.id)
                , ConfirmDialog.settings ctx.settings
                ]
                model.rollback
                (pick l "Roll back the deploy" "Rull tilbake utrullingen")

        Nothing ->
            ConfirmDialog.view ConfirmMsg [ ConfirmDialog.settings ctx.settings ] model.rollback ""
    ]
