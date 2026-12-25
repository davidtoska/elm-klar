module Page.Silences exposing (Model, Msg, init, update, urlChanged, view)

{-| Screen 14: silences, planned work during which a rule is quiet for the services of a scope. A table, a
modal form with a scope `RuleBuilder`, and a confirmation to end one. `/silences?service=payments` opens
the form with that service in the scope (the link of the service page's Alerts tab).
-}

import Api
import Api.Alerts as Alerts exposing (Silence)
import Api.Catalogue as Catalogue
import Context exposing (Context, Out(..))
import Copy.Alerts as Copy
import Html exposing (Html)
import Klar
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DateTimePicker as DateTimePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Rule as Rule
import Klar.RuleBuilder as RuleBuilder
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Time
import Ui
import Ui.Rules as Rules
import Ui.Signals as Signals
import Url


type alias Fields =
    { name : Form.Field String
    , reason : Form.Field String
    , startsAt : Form.Field (Maybe DateTimePicker.DateTime)
    , endsAt : Form.Field (Maybe DateTimePicker.DateTime)
    , onStatusPage : Form.Field Bool
    }


type alias Values =
    { name : String
    , reason : Maybe String
    , startsAt : DateTimePicker.DateTime
    , endsAt : DateTimePicker.DateTime
    , onStatusPage : Bool
    }


form : Form.Form () Fields Values
form =
    Spec.define "silence" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (named "Name" "Navn") |> Spec.required |> Spec.rules [] |> Spec.serverKey "name")
        |> Spec.with (Spec.text "Reason" |> Spec.label (named "Reason" "Begrunnelse") |> Spec.serverKey "reason")
        |> Spec.with (Spec.dateTime "Starts" |> Spec.label (named "Starts" "Starter") |> Spec.required |> Spec.serverKey "startsAt")
        |> Spec.with (Spec.dateTime "Ends" |> Spec.label (named "Ends" "Slutter") |> Spec.required |> Spec.serverKey "endsAt")
        |> Spec.with (Spec.toggle "On status page" |> Spec.label (named "Show as maintenance on the status page" "Vis som vedlikehold på statussiden") |> Spec.serverKey "onStatusPage")
        |> Spec.build


named : String -> String -> Locale -> String
named en nb locale =
    Locale.pick locale { en = en, nb = nb }


fields : Fields
fields =
    Form.fields form


type alias Model =
    { list : ServerList.State Int Silence
    , dialog : Modal.State
    , form : Form.State ()
    , scope : RuleBuilder.State
    , scopeShown : Bool
    , editing : Maybe Silence
    , ending : Maybe Silence
    , confirm : ConfirmDialog.State
    , counter : Int
    }


type Msg
    = ListMsg (ServerList.Msg Silence)
    | GotSilences ServerList.Request (Result Api.Failure (ServerList.Answer Silence))
    | OpenForm
    | Edit Silence
    | SetState String
    | DialogMsg Modal.Msg
    | CloseForm
    | FormMsg Form.Msg
    | ScopeMsg RuleBuilder.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Silence)
    | AskEnd Silence
    | ConfirmMsg ConfirmDialog.Msg
    | EndConfirmed
    | Ended (Result Api.Failure Silence)
    | Focused


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        base =
            (ServerList.init "silences" []).state
                |> ServerList.setParamNames [ "state" ]

        asked =
            ServerList.fromQueryString query base

        step =
            if List.isEmpty asked.requests then
                ServerList.refresh asked.state

            else
                asked

        model =
            { list = base
            , dialog = Modal.init "silence-dialog"
            , form = freshForm ctx
            , scope = RuleBuilder.init "silence-scope"
            , scopeShown = False
            , editing = Nothing
            , ending = Nothing
            , confirm = ConfirmDialog.init "end-silence-dialog"
            , counter = 0
            }

        ( listed, cmd, outs ) =
            follow ctx model step
    in
    case serviceOf query of
        Just key ->
            let
                ( opened, openCmd ) =
                    openForm ctx (Rule.is "service" key) listed
            in
            ( opened, Cmd.batch [ cmd, openCmd ], outs )

        Nothing ->
            ( listed, cmd, outs )


serviceOf : String -> Maybe String
serviceOf query =
    String.split "&" query
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    [ "service", value ] ->
                        Url.percentDecode value

                    _ ->
                        Nothing
            )
        |> List.head


freshForm : Context -> Form.State ()
freshForm ctx =
    let
        now =
            Signals.nowOf ctx.settings

        zone =
            Settings.zone ctx.settings

        at posix =
            Just (DateTimePicker.fromPosix zone posix)
    in
    Form.init form
        |> Form.set fields.startsAt (at now)
        |> Form.set fields.endsAt (at (Time.millisToPosix (Time.posixToMillis now + 3600000)))
        |> Form.markClean


openForm : Context -> Rule.Rule -> Model -> ( Model, Cmd Msg )
openForm ctx scope model =
    let
        ( dialog, cmd ) =
            Modal.open "new-silence" model.dialog
    in
    ( { model
        | dialog = dialog
        , form = freshForm ctx
        , scope = RuleBuilder.setRule scope (RuleBuilder.init "silence-scope")
        , scopeShown = False
        , editing = Nothing
      }
    , Cmd.map DialogMsg cmd
    )


editForm : Context -> Silence -> Model -> ( Model, Cmd Msg )
editForm ctx silence model =
    let
        zone =
            Settings.zone ctx.settings

        at posix =
            Just (DateTimePicker.fromPosix zone posix)

        ( dialog, cmd ) =
            Modal.open ("edit-silence-" ++ String.fromInt silence.id) model.dialog
    in
    ( { model
        | dialog = dialog
        , form =
            Form.init form
                |> Form.set fields.name silence.name
                |> Form.set fields.reason silence.reason
                |> Form.set fields.startsAt (at silence.startsAt)
                |> Form.set fields.endsAt (at silence.endsAt)
                |> Form.set fields.onStatusPage silence.onStatusPage
                |> Form.markClean
        , scope = RuleBuilder.setRule silence.scope (RuleBuilder.init "silence-scope")
        , scopeShown = False
        , editing = Just silence
      }
    , Cmd.map DialogMsg cmd
    )


stateOf : Model -> String
stateOf model =
    ServerList.params model.list
        |> List.filter (\( name, _ ) -> name == "state")
        |> List.head
        |> Maybe.map Tuple.second
        |> Maybe.withDefault ""


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    follow ctx model (ServerList.fromQueryString query model.list)


follow : Context -> Model -> ServerList.Step Int Silence -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ Replace ("/silences?" ++ ServerList.toQueryString step.state) ]
    )


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Settings.locale ctx.settings)
        (Api.listUrl "/silences" request)
        (Catalogue.answerDecoder Alerts.silenceDecoder)
        (GotSilences request)


teamsOf : Context -> List { key : String, name : String }
teamsOf ctx =
    List.map (\t -> { key = t.key, name = t.name }) ctx.teams


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        GotSilences request (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

        GotSilences request (Ok answer) ->
            follow ctx model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        OpenForm ->
            let
                ( next, cmd ) =
                    openForm ctx Rule.emptyGroup model
            in
            ( next, cmd, [] )

        Edit silence ->
            let
                ( next, cmd ) =
                    editForm ctx silence model
            in
            ( next, cmd, [] )

        SetState state ->
            follow ctx model (ServerList.setParams [ ( "state", state ) ] model.list)

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        CloseForm ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        ScopeMsg inner ->
            let
                ( scope, cmd ) =
                    RuleBuilder.update inner model.scope
            in
            ( { model | scope = scope }, Cmd.map ScopeMsg cmd, [] )

        Save ->
            let
                attempt =
                    Form.submit l form model.form

                scope =
                    RuleBuilder.rule model.scope

                scopeOk =
                    Rule.conditionCount scope > 0 && List.isEmpty (Rule.validate l (Rules.scopeFields l (teamsOf ctx)) scope)

                key =
                    ctx.keySeed ++ "-silence-" ++ String.fromInt model.counter
            in
            if not scopeOk then
                ( { model | form = attempt.state, scope = RuleBuilder.showIssues model.scope, scopeShown = True }, Cmd.map FormMsg attempt.cmd, [] )

            else
                ( { model | form = attempt.state, counter = model.counter + 1, scopeShown = True }
                , Cmd.batch
                    [ Cmd.map FormMsg attempt.cmd
                    , case attempt.request of
                        Just request ->
                            case model.editing of
                                Just old ->
                                    Alerts.updateSilence l key old (draft ctx (Just old) scope request.values) (Saved request.ticket)

                                Nothing ->
                                    Alerts.saveSilence l key (draft ctx Nothing scope request.values) (Saved request.ticket)

                        Nothing ->
                            Cmd.none
                    ]
                , []
                )

        Saved ticket result ->
            case result of
                Ok saved ->
                    let
                        text =
                            if model.editing == Nothing then
                                Copy.silenceCreated l saved.name

                            else
                                Copy.silenceSaved l saved.name

                        ( state, cmd ) =
                            Form.finish ticket (Ok text) form model.form

                        ( dialog, dialogCmd ) =
                            Modal.close model.dialog

                        ( next, listCmd, outs ) =
                            follow ctx { model | form = state, dialog = dialog } (ServerList.refresh model.list)
                    in
                    ( next
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DialogMsg dialogCmd, listCmd ]
                    , Notify Theme.Success text :: outs
                    )

                Err failure ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (Err (Api.toSubmission failure)) form model.form

                        ( next, listCmd, outs ) =
                            if failure.status == 409 then
                                follow ctx { model | form = state } (ServerList.refresh model.list)

                            else
                                ( { model | form = state }, Cmd.none, [] )
                    in
                    ( next
                    , Cmd.batch [ Cmd.map FormMsg cmd, listCmd ]
                    , if Api.endsSession failure then
                        SessionEnded :: outs

                      else
                        outs
                    )

        AskEnd silence ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open ("end-silence-" ++ String.fromInt silence.id) model.confirm
            in
            ( { model | ending = Just silence, confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        EndConfirmed ->
            case model.ending of
                Just silence ->
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, counter = model.counter + 1 }
                    , Alerts.endSilence l (ctx.keySeed ++ "-end-" ++ String.fromInt model.counter) silence.id Ended
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        Ended (Ok ended) ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm

                ( next, listCmd, outs ) =
                    follow ctx { model | confirm = confirm, ending = Nothing } (ServerList.refresh model.list)
            in
            ( next, Cmd.batch [ Cmd.map ConfirmMsg cmd, listCmd, Klar.focus "new-silence" Focused ], Notify Theme.Success (Copy.silenceEnded l ended.name) :: outs )

        Ended (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model | confirm = ConfirmDialog.setFailed (Api.toProblem failure) model.confirm }, Cmd.none, [] )

        Focused ->
            ( model, Cmd.none, [] )


draft : Context -> Maybe Silence -> Rule.Rule -> Values -> Alerts.SilenceDraft
draft ctx old scope v =
    let
        zone =
            Settings.zone ctx.settings
    in
    { name = v.name
    , scope = Rule.settled (Rules.scopeFields (Settings.locale ctx.settings) (teamsOf ctx)) scope
    , startsAt = DateTimePicker.toPosix zone v.startsAt
    , endsAt = DateTimePicker.toPosix zone v.endsAt
    , reason = Maybe.withDefault "" v.reason
    , onStatusPage = v.onStatusPage
    , ruleId = Maybe.andThen .ruleId old
    }


stateTone : String -> Theme.Tone
stateTone state =
    case state of
        "active" ->
            Theme.Warning

        "scheduled" ->
            Theme.Info

        _ ->
            Theme.Neutral


stateWord : Locale -> String -> String
stateWord l state =
    case state of
        "active" ->
            Locale.pick l { en = "Active", nb = "Aktiv" }

        "scheduled" ->
            Locale.pick l { en = "Scheduled", nb = "Planlagt" }

        _ ->
            Locale.pick l { en = "Ended", nb = "Avsluttet" }


columns : Context -> List (Table.Column Silence Msg)
columns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    [ Table.text (id "name") (Copy.nameColumn l) .name [ Table.minWidth 160, Table.sortText .name ]
    , Table.badge (id "state") (Copy.stateColumn l) (\s -> ( stateTone s.state, stateWord l s.state )) [ Table.width 100, Table.unsortable ]
    , Table.text (id "scope") (Copy.appliesColumn l) (\s -> Rules.describeScope l (teamsOf ctx) s.scope) [ Table.minWidth 150, Table.unsortable ]
    , Table.text (id "rule") (Copy.ruleColumn l) (\s -> orAll l s.ruleName) [ Table.width 102, Table.unsortable ]
    , Table.int (id "services") (Copy.servicesColumn l) .services [ Table.width 90, Table.alignRight, Table.unsortable, Table.hiddenByDefault ]
    , Table.text (id "startsAt") (Copy.startsColumn l) (.startsAt >> Ui.timeText ctx.settings) [ Table.width 140 ]
    , Table.text (id "endsAt") (Copy.endsColumn l) (.endsAt >> Ui.timeText ctx.settings) [ Table.width 140 ]
    , Table.custom (id "end")
        (Locale.pick l { en = "Actions", nb = "Handlinger" })
        (\s ->
            if s.state /= "ended" && ctx.can "alert.silence" then
                Layout.row [ Layout.gap 2 ]
                    [ Button.view
                        [ Button.small
                        , Button.id ("edit-silence-" ++ String.fromInt s.id)
                        , Button.onClick (Edit s)
                        , Button.settings ctx.settings
                        ]
                        (Copy.editSilenceButton l)
                    , Button.view
                        [ Button.small
                        , Button.id ("end-silence-" ++ String.fromInt s.id)
                        , Button.onClick (AskEnd s)
                        , Button.settings ctx.settings
                        ]
                        (Copy.endNow l)
                    ]

            else
                Html.text ""
        )
        [ Table.width 185, Table.unsortable, Table.alwaysVisible ]
    ]


orAll : Locale -> String -> String
orAll l name =
    if String.isEmpty name then
        Copy.allRules l

    else
        name


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.silencesTitle l)
            , PageHeader.subtitle (Copy.silencesLead l)
            , PageHeader.actions
                (if ctx.can "alert.silence" then
                    [ Button.view [ Button.primary, Button.id "new-silence", Button.onClick OpenForm, Button.settings ctx.settings ] (Copy.newSilence l) ]

                 else
                    []
                )
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ SegmentedControl.view
                [ SegmentedControl.id "silence-state"
                , SegmentedControl.label (Copy.silenceStateFilter l)
                , SegmentedControl.labelHidden
                , SegmentedControl.options (List.map (\v -> SegmentedControl.option v (Copy.silenceStateName l v)) [ "", "active", "scheduled", "ended" ])
                , SegmentedControl.selected (stateOf model)
                , SegmentedControl.onChange SetState
                , SegmentedControl.settings ctx.settings
                ]
            , ServerList.viewTable ListMsg
                [ Table.columns (columns ctx)
                , Table.rowId Ids.int .id
                , Table.rowLabel .name
                , Table.ariaLabel (Copy.silencesAria l)
                , Table.searchable
                , Table.searchPlaceholder (Copy.searchSilences l)
                , Table.columnChooser
                , Table.settings ctx.settings
                ]
                model.list
            ]
    , overlays = [ formDialog ctx model, endDialog ctx model ]
    }


formDialog : Context -> Model -> Overlay Msg
formDialog ctx model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        scopeProblem =
            if model.scopeShown && Rule.conditionCount (RuleBuilder.rule model.scope) == 0 then
                [ RuleBuilder.error (Copy.nowhere l) ]

            else
                []
    in
    Modal.view DialogMsg
        [ Modal.large, Modal.onRequestClose CloseForm, Modal.settings ctx.settings ]
        model.dialog
        (if model.editing == Nothing then
            Copy.newSilence l

         else
            Copy.editSilence l
        )
        [ FormLayout.view [ FormLayout.id "silence-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
            [ Form.summary v
            , FormLayout.grid 2
                [ Form.textInput v fields.name []
                , Form.dateTimePicker v fields.startsAt [ DateTimePicker.settings ctx.settings ]
                , Form.dateTimePicker v fields.endsAt [ DateTimePicker.settings ctx.settings ]
                , Form.switch v fields.onStatusPage []
                , FormLayout.fullRow (Form.textArea v fields.reason [ TextArea.rows 2 ])
                ]
            , RuleBuilder.view ScopeMsg
                ([ RuleBuilder.fields (Rules.scopeFields l (teamsOf ctx))
                 , RuleBuilder.label (Copy.scopeLabel l)
                 , RuleBuilder.ariaLabel (Copy.scopeLabel l)
                 , RuleBuilder.maxDepth 3
                 , RuleBuilder.emptyText (Copy.scopeEmpty l)
                 , RuleBuilder.settings ctx.settings
                 ]
                    ++ scopeProblem
                )
                model.scope
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.onClick CloseForm, Button.settings ctx.settings ] (Copy.cancel l)
                , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "silence-save", Button.settings ctx.settings ]
                    (if model.editing == Nothing then
                        Copy.createSilence l

                     else
                        Copy.saveSilenceButton l
                    )
                ]
            ]
        ]


endDialog : Context -> Model -> Overlay Msg
endDialog ctx model =
    let
        l =
            Settings.locale ctx.settings

        name =
            Maybe.map .name model.ending |> Maybe.withDefault ""
    in
    ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (Copy.endSilenceBody l)
        , ConfirmDialog.confirmLabel (Copy.endNow l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.onConfirm EndConfirmed
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (Copy.endSilence l name)
