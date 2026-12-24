module Page.Incident.Actions exposing (Model, Msg, addResponder, assignCommander, changeSeverity, escalate, init, menu, overlays, postmortemCard, print, rollbackButton, update)

{-| The incident's menu (S19): Escalate now (`e`), Add responder (`+`, a person searched on the server, in a
`Modal`), Change severity and Assign commander (both `incident.manage`, sent with the incident's version), and
Roll back on the Suspect deploy card behind a `ConfirmDialog`. Every answer that changed the incident is told
to the page, which loads the incident and its timeline again.
-}

import Api
import Api.Incidents as Incidents exposing (Detail)
import Api.Postmortems as Postmortems
import Context exposing (Context, Out(..))
import Copy.Incidents exposing (label, severityName)
import Copy.Postmortems as Learn
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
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
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Url


type Dialog
    = Responder
    | Severity
    | Commander


type alias Model =
    { menu : Menu.State
    , modal : Modal.State
    , dialog : Dialog
    , person : Select.State Int
    , severity : Select.State String
    , people : Remote (List (Select.Option Int))
    , busy : Bool
    , rollback : ConfirmDialog.State
    , counter : Int
    }


type Msg
    = MenuMsg Menu.Msg
    | ModalMsg Modal.Msg
    | Open Dialog
    | PersonMsg (Select.Msg Int)
    | SeverityMsg (Select.Msg String)
    | GotPeople String (Result Api.Failure (List (Select.Option Int)))
    | RetryPeople
    | Apply
    | Escalate
    | Print
    | Applied (Result Api.Failure Detail)
    | AskRollback
    | ConfirmMsg ConfirmDialog.Msg
    | RollbackConfirmed Int
    | RolledBack (Result Api.Failure ())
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
    , busy = False
    , rollback = ConfirmDialog.init "rollback-dialog"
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


post : Context -> Model -> String -> String -> Maybe E.Value -> Cmd Msg
post ctx model method path body =
    Api.send (Settings.locale ctx.settings) method path (ctx.keySeed ++ "-action-" ++ String.fromInt model.counter) body Incidents.detailDecoder Applied


{-| The third value is True when the incident changed and the page should load it again.
-}
update : Context -> Detail -> Msg -> Model -> ( Model, Cmd Msg, ( List Out, Bool ) )
update ctx d msg model =
    let
        l =
            Settings.locale ctx.settings

        path =
            "/incidents/" ++ String.fromInt d.row.number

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
                , severity = Select.setValue (Just d.row.severity) model.severity
                , people = Remote.NotAsked
              }
            , Cmd.map ModalMsg cmd
            , ( [], False )
            )

        PersonMsg inner ->
            let
                ( person, cmd ) =
                    Select.update inner model.person

                q =
                    Select.query person
            in
            if q /= Select.query model.person && String.length q >= 1 then
                ( { model | person = person, people = Remote.refresh model.people }, Cmd.batch [ Cmd.map PersonMsg cmd, searchPeople l q ], ( [], False ) )

            else
                ( { model | person = person }, Cmd.map PersonMsg cmd, ( [], False ) )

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
            ( { model | people = Remote.refresh model.people }, searchPeople l (Select.query model.person), ( [], False ) )

        Apply ->
            if model.busy then
                ( model, Cmd.none, ( [], False ) )

            else
                case ( model.dialog, Select.value model.person, Select.value model.severity ) of
                    ( Responder, Just id, _ ) ->
                        ( counted, post ctx model "POST" (path ++ "/responders") (Just (E.object [ ( "userId", E.int id ) ])), ( [], False ) )

                    ( Commander, Just id, _ ) ->
                        ( counted, post ctx model "PATCH" path (Just (E.object [ ( "commanderId", E.int id ), ( "version", E.int d.row.version ) ])), ( [], False ) )

                    ( Severity, _, Just sev ) ->
                        ( counted, post ctx model "PATCH" path (Just (E.object [ ( "severity", E.string sev ), ( "version", E.int d.row.version ) ])), ( [], False ) )

                    _ ->
                        ( model, Cmd.none, ( [ Notify Theme.Warning (pick l "Choose a value first." "Velg en verdi først.") ], False ) )

        Print ->
            ( model, Cmd.none, ( [ Go (Route.PrintIncident d.row.number) ], False ) )

        Escalate ->
            if model.busy || not (List.member d.row.status [ "triggered", "acknowledged" ]) then
                ( model, Cmd.none, ( [], False ) )

            else
                ( counted, post ctx model "POST" (path ++ "/escalate") (Just (E.object [])), ( [], False ) )

        Applied result ->
            let
                ( modal, cmd ) =
                    Modal.close model.modal
            in
            case result of
                Ok _ ->
                    ( { model | busy = False, modal = modal }, Cmd.map ModalMsg cmd, ( [ Notify Theme.Success (pick l "Saved." "Lagret.") ], True ) )

                Err failure ->
                    ( { model | busy = False }, Cmd.none, ( failed failure, True ) )

        AskRollback ->
            ConfirmDialog.open "rollback-deploy" model.rollback |> Tuple.mapBoth (\c -> { model | rollback = c }) (Cmd.map ConfirmMsg) |> quiet

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.rollback |> Tuple.mapBoth (\c -> { model | rollback = c }) (Cmd.map ConfirmMsg) |> quiet

        RollbackConfirmed id ->
            ( { counted | rollback = ConfirmDialog.setBusy model.rollback }
            , Api.send l "POST" ("/deploys/" ++ String.fromInt id ++ "/rollback") (ctx.keySeed ++ "-rollback-" ++ String.fromInt model.counter) (Just (E.object [])) (D.succeed ()) RolledBack
            , ( [], False )
            )

        RolledBack (Ok ()) ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.rollback
            in
            ( { model | busy = False, rollback = confirm }, Cmd.map ConfirmMsg cmd, ( [ Notify Theme.Success (pick l "Rolled back." "Rullet tilbake.") ], True ) )

        RolledBack (Err failure) ->
            ( { model | busy = False, rollback = ConfirmDialog.setFailed (Api.toProblem failure) model.rollback }, Cmd.none, ( ifEnded (Api.endsSession failure), False ) )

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

        manage =
            if ctx.can "incident.manage" then
                [ Menu.separator
                , Menu.item (pick l "Change severity" "Endre alvorlighet") (Open Severity) |> Menu.withShortcut (Shortcut.char 's')
                , Menu.item (pick l "Assign commander" "Velg leder") (Open Commander) |> Menu.withShortcut (Shortcut.char 'c')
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


rollbackButton : Context -> Detail -> Html Msg
rollbackButton ctx d =
    case d.suspect of
        Just s ->
            if ctx.can "service.edit" && not s.rolledBack then
                Button.view [ Button.small, Button.id "rollback-deploy", Button.onClick AskRollback, Button.settings ctx.settings ] (pick (Settings.locale ctx.settings) "Roll back" "Rull tilbake")

            else
                Html.text ""

        Nothing ->
            Html.text ""


overlays : Context -> Detail -> Model -> List (Overlay Msg)
overlays ctx d model =
    let
        l =
            Settings.locale ctx.settings

        ( title, field ) =
            case model.dialog of
                Responder ->
                    ( pick l "Add responder" "Legg til responder", personField (pick l "Person to page" "Person som varsles") )

                Commander ->
                    ( pick l "Assign commander" "Velg leder", personField (pick l "Commander" "Leder") )

                Severity ->
                    ( pick l "Change severity" "Endre alvorlighet"
                    , Select.view SeverityMsg
                        [ Select.label (pick l "Severity" "Alvorlighet")
                        , Select.options (List.map (\s -> Select.option s (severityName l s)) [ "sev1", "sev2", "sev3", "sev4" ])
                        , Select.settings ctx.settings
                        ]
                        model.severity
                    )

        personField text =
            Select.view PersonMsg [ Select.label text, Select.remote model.people, Select.serverSearch, Select.onRetry RetryPeople, Select.settings ctx.settings ] model.person
    in
    [ Modal.view ModalMsg
        [ Modal.subtitle (label d.row.number)
        , Modal.busy model.busy
        , Modal.footer
            [ Button.view [ Button.primary, Button.id "action-apply", Button.loading model.busy, Button.onClick Apply, Button.settings ctx.settings ] (pick l "Save" "Lagre") ]
        , Modal.settings ctx.settings
        ]
        model.modal
        title
        [ field ]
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
