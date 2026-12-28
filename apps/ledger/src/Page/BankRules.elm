module Page.BankRules exposing (Model, Msg, enter, isDirty, overlays, update, view)

{-| The bank rules (S28): a list in the order the rules are tried, moved by dragging or by its
buttons, each one read as a sentence, and a `Drawer` with the form. The conditions are a
`Klar.RuleBuilder` with the fields and operators the server knows, and the open lines they fit are
counted while they are written. `?line=12` opens a new rule drafted from a line coded by hand.
-}

import Api
import Api.Bank
import Api.BankRules as Rules exposing (BankRule)
import Context exposing (Context)
import Copy
import Copy.BankRules as T
import Copy.Customers as Words
import Copy.Reconcile as Reconcile
import Copy.Setup as S
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Drawer as Drawer
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.Settings as Settings exposing (Settings)
import Klar.Sortable as Sortable
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Page.BankRuleForm as RuleForm exposing (form, formOf)
import Page.JournalLines as Lines
import Process
import Route
import Task
import Transport
import Ui exposing (Effect(..))


type alias Model =
    { rules : Remote (List BankRule)
    , accounts : Remote (List Api.Bank.BankAccount)
    , meta : Remote Lines.Meta
    , sortable : Sortable.State Int
    , drawer : Drawer.State
    , editing : Maybe BankRule
    , form : Form.State ()
    , theirs : Maybe BankRule
    , asked : String
    , count : Remote Int
    , confirm : ConfirmDialog.State
    , doomed : Maybe BankRule
    , toasts : Toast.State Msg
    , applying : Bool
    , failure : Maybe Remote.Problem
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = GotRules (Result Remote.Problem (List BankRule))
    | GotAccounts (Result Remote.Problem (List Api.Bank.BankAccount))
    | GotMeta (Result Remote.Problem Lines.Meta)
    | GotDraft (Result Remote.Problem BankRule)
    | Reload
    | ReloadMeta
    | SortableMsg Sortable.Msg
    | Ordered (KlarApi.Reply (List BankRule))
    | New
    | Edit BankRule
    | Close
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | CountDue String
    | Counted String (Result Remote.Problem Int)
    | Save
    | Saved Submission.Ticket (KlarApi.Reply BankRule)
    | LoadTheirs BankRule
    | Apply
    | Applied (KlarApi.Reply Rules.Applied)
    | UndoBatch Int
    | BatchUndone (KlarApi.Reply Int)
    | AskDelete BankRule
    | CancelDelete
    | ConfirmDelete
    | Deleted (KlarApi.Reply Int)
    | ConfirmMsg ConfirmDialog.Msg
    | ToastMsg Toast.Msg
    | Dismiss


init : String -> Model
init seed =
    { rules = Remote.refresh Remote.NotAsked
    , accounts = Remote.refresh Remote.NotAsked
    , meta = Remote.refresh Remote.NotAsked
    , sortable = Sortable.init "bank-rules"
    , drawer = Drawer.init "bank-rule-drawer"
    , editing = Nothing
    , form = Form.init form
    , theirs = Nothing
    , asked = ""
    , count = Remote.NotAsked
    , confirm = ConfirmDialog.init "bank-rule-delete-dialog"
    , doomed = Nothing
    , toasts = Toast.init "bank-rule-toasts"
    , applying = False
    , failure = Nothing
    , keys = KlarApi.keys (seed ++ "-bank-rules")
    , openings = KlarApi.keys (seed ++ "-bank-rules")
    }


{-| The page is opened. With `line=12` in the query a rule is drafted from that bank line.
-}
enter : String -> String -> ( Model, Cmd Msg )
enter seed query =
    let
        draft =
            case String.split "line=" query of
                [ _, rest ] ->
                    String.split "&" rest |> List.head |> Maybe.andThen String.toInt

                _ ->
                    Nothing
    in
    ( init seed
    , Cmd.batch
        [ loadRules
        , Ui.get "/api/bank/accounts" Api.Bank.accountsDecoder GotAccounts
        , loadMeta
        , draft
            |> Maybe.map (\id -> Ui.get ("/api/bank/rules/draft?line=" ++ String.fromInt id) Rules.decoder GotDraft)
            |> Maybe.withDefault Cmd.none
        ]
    )


loadRules : Cmd Msg
loadRules =
    Ui.get "/api/bank/rules" Rules.listDecoder GotRules


loadMeta : Cmd Msg
loadMeta =
    Ui.get "/api/meta" Lines.metaDecoder GotMeta


isDirty : Model -> Bool
isDirty model =
    Drawer.isOpen model.drawer && Form.isDirty model.form



-- UPDATE


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        GotRules result ->
            let
                ( rules, effect ) =
                    Ui.settle model.rules result
            in
            ( { model | rules = rules }, Cmd.none, effect )

        GotAccounts result ->
            let
                ( accounts, effect ) =
                    Ui.settle model.accounts result
            in
            ( { model | accounts = accounts }, Cmd.none, effect )

        GotMeta result ->
            let
                ( meta, effect ) =
                    Ui.settle model.meta result
            in
            ( { model | meta = meta }, Cmd.none, effect )

        GotDraft (Ok draft) ->
            open "bank-rule-new" Nothing (RuleForm.formOf draft) model

        GotDraft (Err failure) ->
            ( { model | failure = Just failure }, Cmd.none, Ui.unauthorized failure )

        Reload ->
            ( { model | rules = Remote.refresh model.rules, failure = Nothing }, loadRules, NoEffect )

        ReloadMeta ->
            ( { model | meta = Remote.refresh model.meta }, loadMeta, NoEffect )

        SortableMsg inner ->
            let
                ( sortable, cmd ) =
                    Sortable.update inner model.sortable

                before =
                    Remote.withDefault [] model.rules

                after =
                    Sortable.reorder Ids.int .id model.sortable sortable before
            in
            if List.map .id after == List.map .id before then
                ( { model | sortable = sortable }, Cmd.map SortableMsg cmd, NoEffect )

            else
                let
                    ( next, send ) =
                        writeAnew locale "PUT" "/api/bank/rules/order" (Encode.object [ ( "ids", Encode.list (.id >> Encode.int) after ) ]) Rules.listDecoder Ordered model
                in
                ( { next | sortable = sortable, rules = Remote.settle model.rules (Ok after) }, Cmd.batch [ Cmd.map SortableMsg cmd, send ], NoEffect )

        Ordered reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok _ ) ->
                    -- the list is in the new order already; an answer that is behind must not move it back
                    ( { model | keys = keys }, Cmd.none, NoEffect )

                ( keys, Err failure ) ->
                    ( { model | failure = Just failure, keys = keys }, loadRules, Ui.unauthorized failure )

        New ->
            open "bank-rule-new" Nothing (Form.init form) model

        Edit rule ->
            open (editId rule) (Just rule) (formOf rule) model

        Close ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer, form = Form.markClean model.form }, Cmd.map DrawerMsg cmd, NoEffect )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                ( next, count ) =
                    recount { model | form = state }
            in
            ( next, Cmd.batch [ Cmd.map FormMsg cmd, count ], NoEffect )

        CountDue question ->
            if question /= model.asked then
                -- typed on since: a later question is on its way
                ( model, Cmd.none, NoEffect )

            else
                ( model
                , case RuleForm.question model.form of
                    Just asked ->
                        Transport.send locale (KlarApi.query "/api/bank/rules/test" asked Rules.countDecoder) (Counted question)

                    Nothing ->
                        Cmd.none
                , NoEffect
                )

        Counted question result ->
            if question /= model.asked then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( count, effect ) =
                        Ui.settle model.count result
                in
                ( { model | count = count }, Cmd.none, effect )

        Save ->
            save locale model

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            saved locale ticket result { model | keys = keys }

        LoadTheirs rule ->
            ( { model | editing = Just rule, form = formOf rule, theirs = Nothing }, Cmd.none, NoEffect )

        Apply ->
            if model.applying then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( next, send ) =
                        writeAnew locale "POST" "/api/bank/rules/apply" (Encode.object []) Rules.appliedDecoder Applied model
                in
                ( { next | applying = True, failure = Nothing }, send, NoEffect )

        Applied reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            applied settings result { model | applying = False, keys = keys }

        UndoBatch batch ->
            let
                ( next, send ) =
                    write locale "POST" ("/api/bank/batches/" ++ String.fromInt batch ++ "/undo") (Encode.object []) Rules.countDecoder BatchUndone model
            in
            ( next, send, NoEffect )

        BatchUndone reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok count ) ->
                    let
                        ( toasts, cmd ) =
                            Toast.push [ Toast.tone Theme.Info, Toast.message (Reconcile.toastBatchUndone locale count), Toast.settings settings ] model.toasts
                    in
                    ( { model | toasts = toasts, keys = keys }, Cmd.batch [ Cmd.map ToastMsg cmd, loadRules ], NoEffect )

                ( keys, Err failure ) ->
                    ( { model | failure = Just failure, keys = keys }, Cmd.none, Ui.unauthorized failure )

        AskDelete rule ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open ("bank-rule-delete-" ++ String.fromInt rule.id) (ConfirmDialog.clearFailure model.confirm)
            in
            ( { model | confirm = dialog, doomed = Just rule }, Cmd.map ConfirmMsg cmd, NoEffect )

        CancelDelete ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                closeConfirm model

        ConfirmDelete ->
            case ( ConfirmDialog.isBusy model.confirm, model.doomed ) of
                ( False, Just rule ) ->
                    let
                        ( next, send ) =
                            write locale "DELETE" ("/api/bank/rules/" ++ String.fromInt rule.id) (Encode.object []) (Decode.field "id" Decode.int) Deleted model
                    in
                    ( { next | confirm = ConfirmDialog.setBusy model.confirm }, send, NoEffect )

                _ ->
                    ( model, Cmd.none, NoEffect )

        Deleted reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok id ) ->
                    closeConfirm
                        { model
                            | keys = keys
                            , rules = Remote.settle model.rules (Ok (Remote.withDefault [] model.rules |> List.filter (\r -> r.id /= id)))
                        }

                ( keys, Err failure ) ->
                    ( { model | confirm = ConfirmDialog.setFailed failure model.confirm, keys = keys }, Cmd.none, Ui.unauthorized failure )

        ConfirmMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd, NoEffect )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )


{-| One write with its idempotency key. A batch that is undone and a rule that is deleted stay so, so a second
press is the first one again.
-}
write : Locale -> String -> String -> Encode.Value -> Decoder a -> (KlarApi.Reply a -> Msg) -> Model -> ( Model, Cmd Msg )
write locale method url body decoder toMsg model =
    Ui.write locale { method = method, url = url, body = Just body } decoder toMsg model.keys
        |> Tuple.mapFirst (\keys -> { model | keys = keys })


{-| The order of the rules, and the rules used on every open line: done again they take what has come since.
-}
writeAnew : Locale -> String -> String -> Encode.Value -> Decoder a -> (KlarApi.Reply a -> Msg) -> Model -> ( Model, Cmd Msg )
writeAnew locale method url body decoder toMsg model =
    Ui.writeAnew locale { method = method, url = url, body = Just body } decoder toMsg model.keys
        |> Tuple.mapFirst (\keys -> { model | keys = keys })


closeConfirm : Model -> ( Model, Cmd Msg, Effect )
closeConfirm model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.confirm
    in
    ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect )


open : String -> Maybe BankRule -> Form.State () -> Model -> ( Model, Cmd Msg, Effect )
open opener editing state model =
    let
        ( openings, keys ) =
            KlarApi.newKeys model.openings

        ( drawer, cmd ) =
            Drawer.open opener model.drawer

        ( next, count ) =
            recount { model | drawer = drawer, keys = keys, openings = openings, editing = editing, form = state, theirs = Nothing, asked = "", count = Remote.NotAsked }
    in
    ( next, Cmd.batch [ Cmd.map DrawerMsg cmd, count ], NoEffect )


{-| Ask for the count again when the question changed, a moment after the last key.
-}
recount : Model -> ( Model, Cmd Msg )
recount model =
    let
        asked =
            RuleForm.question model.form |> Maybe.map (Encode.encode 0) |> Maybe.withDefault ""
    in
    if asked == model.asked then
        ( model, Cmd.none )

    else if asked == "" then
        ( { model | asked = "", count = Remote.NotAsked }, Cmd.none )

    else
        ( { model | asked = asked, count = Remote.refresh model.count }
        , Process.sleep 300 |> Task.perform (\_ -> CountDue asked)
        )


save : Locale -> Model -> ( Model, Cmd Msg, Effect )
save locale model =
    if saving model then
        ( model, Cmd.none, NoEffect )

    else
        let
            attempt =
                Form.submit locale form model.form

            next =
                { model | form = attempt.state, theirs = Nothing }

            ( sent, send ) =
                case ( attempt.request, model.editing ) of
                    ( Just r, Just rule ) ->
                        write locale "PUT" ("/api/bank/rules/" ++ String.fromInt rule.id) (RuleForm.encode rule.revision r.values) Rules.decoder (Saved r.ticket) next

                    ( Just r, Nothing ) ->
                        write locale "POST" "/api/bank/rules" (RuleForm.encode 0 r.values) Rules.decoder (Saved r.ticket) next

                    ( Nothing, _ ) ->
                        ( next, Cmd.none )
        in
        ( sent, Cmd.batch [ Cmd.map FormMsg attempt.cmd, send ], NoEffect )


saved : Locale -> Submission.Ticket -> Result Remote.Problem BankRule -> Model -> ( Model, Cmd Msg, Effect )
saved locale ticket result model =
    let
        ( state, formCmd ) =
            Form.finish ticket (result |> Result.map (\_ -> S.saved locale) |> Result.mapError KlarApi.submissionError) form model.form

        next =
            { model | form = state }
    in
    case result of
        Ok _ ->
            let
                ( drawer, drawerCmd ) =
                    Drawer.close model.drawer
            in
            ( { next | drawer = drawer, form = Form.markClean state, rules = Remote.refresh model.rules }
            , Cmd.batch [ Cmd.map FormMsg formCmd, Cmd.map DrawerMsg drawerCmd, loadRules ]
            , NoEffect
            )

        Err failure ->
            ( { next
                | theirs =
                    if Remote.kind failure == Remote.conflict then
                        Remote.extension "current" Rules.decoder failure

                    else
                        Nothing
              }
            , Cmd.map FormMsg formCmd
            , Ui.unauthorized failure
            )


applied : Settings -> Result Remote.Problem Rules.Applied -> Model -> ( Model, Cmd Msg, Effect )
applied settings result model =
    let
        locale =
            Settings.locale settings

        toast done =
            if done.count == 0 then
                [ Toast.tone Theme.Info, Toast.title (T.noneApplied locale), Toast.message (T.refused locale done.refused) ]

            else
                [ Toast.tone Theme.Success
                , Toast.title (T.applied locale done.count (Ui.money settings done.sum))
                , Toast.message (T.refused locale done.refused)
                , Toast.duration 10000
                , Toast.action (Reconcile.undoBatch locale) (UndoBatch done.batchId)
                ]
    in
    case result of
        Ok done ->
            let
                ( toasts, cmd ) =
                    Toast.push (Toast.settings settings :: toast done) model.toasts
            in
            ( { model | toasts = toasts }, Cmd.batch [ Cmd.map ToastMsg cmd, loadRules ], NoEffect )

        Err failure ->
            ( { model | failure = Just failure }, Cmd.none, Ui.unauthorized failure )


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


editId : BankRule -> String
editId rule =
    "bank-rule-edit-" ++ String.fromInt rule.id



-- VIEW


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        may =
            Context.can context "bankrule.manage"

        actions =
            if may then
                [ Button.view [ Button.secondary, Button.id "bank-rules-apply", Button.loading model.applying, Button.onClick Apply, Button.settings settings ] (T.apply locale)
                , Button.view [ Button.primary, Button.icon Icon.plus, Button.id "bank-rule-new", Button.onClick New, Button.settings settings ] (T.newRule locale)
                ]

            else
                []
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = T.title locale, subtitle = T.intro locale, back = Just ( Route.href Route.Bank, Route.title locale Route.Bank ), actions = actions, badges = [] }
        , case model.failure of
            Just failure ->
                Alert.view
                    [ Alert.tone Theme.Danger, Alert.id "bank-rules-failure", Alert.title (T.orderFailed locale), Alert.onDismiss Dismiss, Alert.settings settings ]
                    (Api.explain locale failure)

            Nothing ->
                Html.text ""
        , Card.view [ Card.title (T.title locale), Card.subtitle (T.orderHelp locale), Card.headingLevel 2, Card.id "bank-rules-card" ]
            (RemoteView.view
                [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.rules
                (\rules ->
                    [ Sortable.view SortableMsg
                        [ Sortable.ariaLabel (T.title locale), Sortable.moveButtons, Sortable.disabled (not may), Sortable.emptyText (T.none locale), Sortable.settings settings ]
                        model.sortable
                        (List.map (\r -> Sortable.item Ids.int r.id r.name (viewRule settings may (RuleForm.accountChoices locale (Remote.withDefault [] model.accounts)) r)) rules)
                    ]
                )
            )
        ]


viewRule : Settings -> Bool -> List Rule.Choice -> BankRule -> Html Msg
viewRule settings may accounts rule =
    let
        locale =
            Settings.locale settings

        badge shown tone label =
            if shown then
                [ Badge.view [ Badge.tone tone, Badge.settings settings ] label ]

            else
                []

        way =
            case rule.direction of
                "in" ->
                    T.directionIn locale

                "out" ->
                    T.directionOut locale

                _ ->
                    T.directionAny locale

        used =
            if rule.hits == 0 then
                T.neverHit locale

            else
                T.hits locale rule.hits ++ ", " ++ T.lastHit locale (Ui.date settings (String.left 10 rule.lastHitAt))
    in
    Layout.row [ Layout.gap 3, Layout.alignCenter ]
        [ Layout.stack [ Layout.gap 1, Layout.fill ]
            [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
                ((if may then
                    Button.view [ Button.link, Button.id (editId rule), Button.onClick (Edit rule), Button.settings settings ] rule.name

                  else
                    Text.strong rule.name
                 )
                    :: badge rule.autoApply Theme.Info (T.autoBadge locale)
                    ++ badge (not rule.active) Theme.Neutral (T.inactiveBadge locale)
                )
            , Text.paragraph (way ++ ": " ++ Rule.describe locale (RuleForm.ruleFields locale accounts) rule.rule)
            , Text.caption (T.account locale ++ " " ++ T.target locale rule.accountCode rule.vatCode ++ " - " ++ used)
            ]
        , if may then
            Button.iconOnly [ Button.ghost, Button.small, Button.id ("bank-rule-delete-" ++ String.fromInt rule.id), Button.onClick (AskDelete rule), Button.settings settings ] Icon.trash (T.delete locale ++ ": " ++ rule.name)

          else
            Html.text ""
        ]


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings
    in
    [ Drawer.view DrawerMsg
        ([ Drawer.large
         , Drawer.onRequestClose Close
         , Drawer.busy (saving model)
         , Drawer.settings settings
         , Drawer.footer
            [ Button.view [ Button.secondary, Button.onClick Close, Button.settings settings ] (Copy.cancel locale)
            , Button.view [ Button.primary, Button.id "bank-rule-save", Button.loading (saving model), Button.onClick Save, Button.settings settings ] (Words.saveLabel locale)
            ]
         ]
            ++ (if isDirty model then
                    [ Drawer.static ]

                else
                    []
               )
        )
        model.drawer
        (if model.editing == Nothing then
            T.newRule locale

         else
            T.editRule locale
        )
        [ viewForm settings model ]
    , Toast.view ToastMsg [ Toast.settings settings ] model.toasts
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (T.deleteMessage locale)
        , ConfirmDialog.confirmLabel (T.delete locale)
        , ConfirmDialog.cancelLabel (Copy.cancel locale)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm ConfirmDelete
        , ConfirmDialog.onCancel CancelDelete
        , ConfirmDialog.settings settings
        ]
        model.confirm
        (T.deleteTitle locale (model.doomed |> Maybe.map .name |> Maybe.withDefault ""))
    ]


viewForm : Settings -> Model -> Html Msg
viewForm settings model =
    let
        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg form model.form
    in
    Layout.stack [ Layout.gap 3 ]
        [ case model.theirs of
            Just theirs ->
                Alert.view
                    [ Alert.tone Theme.Warning
                    , Alert.id "bank-rule-conflict"
                    , Alert.title (T.conflict locale)
                    , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.onClick (LoadTheirs theirs), Button.settings settings ] (S.loadTheirs locale) ]
                    , Alert.settings settings
                    ]
                    (S.changedMark locale)

            Nothing ->
                Html.text ""
        , FormLayout.view [ FormLayout.id "bank-rule-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings settings ]
            ([ FormLayout.requiredNote [ FormLayout.settings settings ], Form.summary bound ]
                ++ RuleForm.viewFields settings
                    { accounts = RuleForm.accountChoices locale (Remote.withDefault [] model.accounts), meta = model.meta, count = model.count, retry = ReloadMeta }
                    bound
                ++ [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form) ]
            )
        ]
