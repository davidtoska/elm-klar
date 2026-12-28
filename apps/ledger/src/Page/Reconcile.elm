module Page.Reconcile exposing (Model, Msg, enter, overlays, shortcuts, update, view)

{-| The reconciliation workbench (screen 17): the open lines of one bank account on the left,
oldest first, and on the right the selected line with its scored suggestions. Keys: `j` `k` move,
`m` accepts the top suggestion, `1`-`5` another, `i` ignores, `u` undoes the last of these. After an
action the next line is selected and focus stays in the list. On a narrow screen the selected line
lies below the list, and choosing a line goes there.
-}

import Api.Bank
import Api.Reconcile as R exposing (Line, Suggestion)
import Browser.Dom
import Context exposing (Context)
import Copy
import Copy.Bank as Bank
import Copy.BankRules as Rules
import Copy.Reconcile as T
import Copy.ReconcileParts as P
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Kbd as Kbd
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay exposing (Overlay)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Splitter as Splitter
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Ledger.Suggest as Suggest
import Page.ReconcileDialog as Dialog
import Page.ReconcileLoad exposing (address, loadAccounts, loadExact, loadLines, statusOf)
import Page.ReconcileTypes as Types exposing (Done(..), Kind(..), Msg(..), detailId, ids, lineOf, rowId)
import Page.ReconcileView as View
import Route
import Task
import Ui exposing (Effect(..))


type alias Model =
    Types.Model


type alias Msg =
    Types.Msg


view : Context -> Model -> Html Msg
view =
    View.view


overlays : Settings -> Model -> List (Overlay Msg)
overlays =
    View.overlays


{-| The page is opened, or its address names another view of the same account: then only the lines
change, and what the last action can take back stays.
-}
enter : String -> String -> Int -> Maybe Model -> ( Model, Cmd Msg )
enter seed query account before =
    let
        status =
            statusOf query
    in
    case before of
        Just model ->
            if model.account == account && model.status /= status then
                let
                    moved =
                        { model | status = status, lines = Remote.NotAsked |> Remote.refresh, selected = Nothing, suggestions = Remote.NotAsked, detail = Remote.NotAsked, failure = Nothing }
                in
                ( moved, loadLines moved 1 )

            else
                init seed status account

        Nothing ->
            init seed status account


init : String -> String -> Int -> ( Model, Cmd Msg )
init seed status account =
    let
        model =
            { account = account
            , accounts = Remote.NotAsked |> Remote.refresh
            , exact = Remote.NotAsked |> Remote.refresh
            , lines = Remote.NotAsked |> Remote.refresh
            , total = 0
            , page = 1
            , status = status
            , selected = Nothing
            , suggestions = Remote.NotAsked
            , detail = Remote.NotAsked
            , split = Splitter.init "reconcile-panes" [ Splitter.percent 46, Splitter.percent 54 ]
            , toasts = Toast.init "reconcile-toasts"
            , confirm = ConfirmDialog.init "reconcile-exact-dialog"
            , keys = KlarApi.keys seed
            , exactKeys = KlarApi.keys (seed ++ "-exact")
            , openings = KlarApi.keys (seed ++ "-exact")
            , busy = False
            , failure = Nothing
            , last = Nothing
            , below = False
            , dialog = Dialog.init seed
            }
    in
    ( model, Cmd.batch [ loadAccounts, loadExact account, loadLines model 1 ] )


{-| Select a line (or none) and ask for what the right pane shows.
-}
select : Maybe Int -> Model -> ( Model, Cmd Msg )
select target model =
    let
        cleared =
            { model | selected = target, suggestions = Remote.NotAsked, detail = Remote.NotAsked, failure = Nothing }
    in
    case target of
        Nothing ->
            ( cleared, Cmd.none )

        Just id ->
            if model.status == "open" then
                ( { cleared | suggestions = Remote.NotAsked |> Remote.refresh }
                , Ui.get ("/api/bank/transactions/" ++ String.fromInt id ++ "/suggestions") R.suggestionsDecoder (GotSuggestions id)
                )

            else
                ( { cleared | detail = Remote.NotAsked |> Remote.refresh }
                , Ui.get ("/api/bank/transactions/" ++ String.fromInt id) R.detailDecoder (GotDetail id)
                )


refreshFigures : Cmd Msg
refreshFigures =
    loadAccounts


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        GotAccounts result ->
            let
                ( accounts, effect ) =
                    Ui.settle model.accounts result
            in
            ( { model | accounts = accounts }, Cmd.none, effect )

        GotExact result ->
            let
                ( exact, effect ) =
                    Ui.settle model.exact result
            in
            ( { model | exact = exact }, Cmd.none, effect )

        GotLines status page result ->
            case ( status == model.status, result ) of
                ( False, _ ) ->
                    -- the lines of a view that is left behind
                    ( model, Cmd.none, NoEffect )

                ( True, Ok ( items, total ) ) ->
                    let
                        loaded =
                            if page == 1 then
                                items

                            else
                                Remote.withDefault [] model.lines ++ items

                        next =
                            { model | lines = Remote.settle model.lines (Ok loaded), total = total, page = page }

                        target =
                            Suggest.retarget (List.map .id loaded) model.selected
                    in
                    if page == 1 || model.selected == Nothing then
                        let
                            ( chosen, cmd ) =
                                if target == model.selected && model.suggestions /= Remote.NotAsked then
                                    ( next, Cmd.none )

                                else
                                    select target next
                        in
                        ( chosen, cmd, NoEffect )

                    else
                        ( next, Cmd.none, NoEffect )

                ( True, Err failure ) ->
                    ( { model | lines = Remote.settle model.lines (Err failure) }, Cmd.none, Ui.unauthorized failure )

        GotSuggestions id result ->
            if model.selected == Just id then
                let
                    ( suggestions, effect ) =
                        Ui.settle model.suggestions result
                in
                ( { model | suggestions = suggestions }, Cmd.none, effect )

            else
                ( model, Cmd.none, NoEffect )

        GotDetail id result ->
            if model.selected == Just id then
                let
                    ( detail, effect ) =
                        Ui.settle model.detail result
                in
                ( { model | detail = detail }, Cmd.none, effect )

            else
                ( model, Cmd.none, NoEffect )

        StatusChosen status ->
            ( model, Cmd.none, GoTo (address model.account status) )

        Choose id ->
            let
                ( next, cmd ) =
                    select (Just id) model
            in
            ( next, Cmd.batch [ cmd, showDetail id ], NoEffect )

        Placed below ->
            ( { model | below = below }
            , if below then
                Klar.focus detailId NoOp

              else
                Cmd.none
            , NoEffect
            )

        BackToList ->
            ( model, focusRow model.selected, NoEffect )

        LoadMore ->
            ( model, loadLines model (model.page + 1), NoEffect )

        Reload ->
            ( { model | lines = Remote.refresh model.lines }, Cmd.batch [ loadLines model 1, loadAccounts, loadExact model.account ], NoEffect )

        Move step ->
            let
                ( next, cmd ) =
                    select (Suggest.move step (ids model) model.selected) model
            in
            ( next, Cmd.batch [ cmd, focusRow next.selected ], NoEffect )

        AcceptNth n ->
            case ( model.status, lineOf model, Remote.toMaybe model.suggestions |> Maybe.andThen (Suggest.nth n) ) of
                ( "open", Just line, Just suggestion ) ->
                    act locale Matching line.id "match" (R.encodeMatch line.version (Suggest.parts (Money.toMinor line.amount) suggestion)) model

                _ ->
                    ( model, Cmd.none, NoEffect )

        AcceptAdvance n ->
            case ( model.status, lineOf model, Remote.toMaybe model.suggestions |> Maybe.andThen (\list -> List.drop (n - 1) list |> List.head) ) of
                ( "open", Just line, Just suggestion ) ->
                    act locale Matching line.id "match" (R.encodeMatch line.version (Suggest.partsWithAdvance (Money.toMinor line.amount) suggestion)) model

                _ ->
                    ( model, Cmd.none, NoEffect )

        OpenDialog mode ->
            case ( model.status, lineOf model ) of
                ( "open", Just line ) ->
                    let
                        ( dialog, cmd ) =
                            Dialog.open locale (openerOf mode) mode line model.dialog
                    in
                    ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

                _ ->
                    ( model, Cmd.none, NoEffect )

        DialogMsg inner ->
            let
                ( dialog, cmd, outcome ) =
                    Dialog.update settings inner model.dialog

                next =
                    { model | dialog = dialog }
            in
            case outcome of
                Dialog.Stay ->
                    ( next, Cmd.map DialogMsg cmd, NoEffect )

                Dialog.SignedOut ->
                    ( next, Cmd.map DialogMsg cmd, Unauthorized )

                Dialog.Matched id detail ->
                    let
                        ( done, doneCmd, effect ) =
                            acted locale
                                (if model.dialog.mode == Dialog.Creating then
                                    Coding

                                 else
                                    Matching
                                )
                                id
                                (Ok detail)
                                next
                    in
                    ( done, Cmd.batch [ Cmd.map DialogMsg cmd, doneCmd ], effect )

        IgnoreSelected ->
            case lineOf model of
                Just line ->
                    if model.status == "open" then
                        act locale Ignoring line.id "ignore" (R.encodeVersion line.version) model

                    else
                        ( model, Cmd.none, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        RestoreSelected ->
            case lineOf model of
                Just line ->
                    act locale Restoring line.id "restore" (R.encodeVersion line.version) model

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        UnmatchSelected ->
            case lineOf model of
                Just line ->
                    act locale Unmatching line.id "unmatch" (R.encodeVersion line.version) model

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        UndoLast ->
            case model.last of
                Just done ->
                    undo locale done model

                Nothing ->
                    let
                        ( toasts, cmd ) =
                            Toast.push [ Toast.tone Theme.Info, Toast.message (T.nothingToUndo locale) ] model.toasts
                    in
                    ( { model | toasts = toasts }, Cmd.map ToastMsg cmd, NoEffect )

        Undo done ->
            undo locale done model

        CreateRule id ->
            ( model, Cmd.none, GoTo (Route.href Route.BankRules ++ "?line=" ++ String.fromInt id) )

        Acted kind id reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            acted locale kind id result { model | keys = keys }

        AskExact ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "reconcile-accept-exact" (ConfirmDialog.clearFailure model.confirm)

                ( openings, keys ) =
                    KlarApi.newKeys model.openings
            in
            ( { model | confirm = dialog, exactKeys = keys, openings = openings }, Cmd.map ConfirmMsg cmd, NoEffect )

        CancelExact ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.confirm
                in
                ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect )

        ConfirmExact ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                -- "Try again" after a lost answer is the same write, so that the batch of the first press comes back
                -- with its Undo. A second run would find nothing left and know nothing of that batch.
                let
                    ( keys, send ) =
                        Ui.write locale
                            { method = "POST", url = "/api/bank/transactions/accept-exact", body = Just (R.encodeAccept model.account) }
                            R.acceptedDecoder
                            Exacted
                            model.exactKeys
                in
                ( { model | confirm = ConfirmDialog.setBusy model.confirm, exactKeys = keys }, send, NoEffect )

        Exacted reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.exactKeys
            in
            case result of
                Ok done ->
                    let
                        ( dialog, closeCmd ) =
                            ConfirmDialog.close model.confirm

                        -- none are left when they were accepted by a press before, or by a colleague: no batch to undo
                        ( said, last ) =
                            if done.count == 0 then
                                ( [ Toast.tone Theme.Info
                                  , Toast.title (T.noneAccepted locale)
                                  , Toast.message (T.noneAcceptedText locale)
                                  ]
                                , model.last
                                )

                            else
                                ( [ Toast.tone Theme.Success
                                  , Toast.title (T.acceptedBatch locale)
                                  , Toast.message (T.accepted locale done.count (Ui.money settings done.sum))
                                  , Toast.duration 10000
                                  , Toast.action (T.undoBatch locale) (Undo (DidBatch done.batchId))
                                  ]
                                , Just (DidBatch done.batchId)
                                )

                        ( toasts, toastCmd ) =
                            Toast.push (Toast.settings settings :: said) model.toasts

                        reloaded =
                            { model | confirm = dialog, exactKeys = keys, toasts = toasts, lines = Remote.refresh model.lines, selected = Nothing, last = last }
                    in
                    ( reloaded
                    , Cmd.batch [ Cmd.map ConfirmMsg closeCmd, Cmd.map ToastMsg toastCmd, loadLines reloaded 1, loadAccounts, loadExact model.account ]
                    , NoEffect
                    )

                Err failure ->
                    ( { model | confirm = ConfirmDialog.setFailed failure model.confirm, exactKeys = keys }, Cmd.none, Ui.unauthorized failure )

        BatchUndone reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok done ->
                    let
                        ( toasts, toastCmd ) =
                            Toast.push
                                [ Toast.tone Theme.Info
                                , Toast.message (T.toastBatchUndone locale done.count)
                                , Toast.settings settings
                                ]
                                model.toasts

                        reloaded =
                            { model | busy = False, keys = keys, toasts = toasts, lines = Remote.refresh model.lines, selected = Nothing, last = Nothing }
                    in
                    ( reloaded, Cmd.batch [ Cmd.map ToastMsg toastCmd, loadLines reloaded 1, loadAccounts, loadExact model.account ], NoEffect )

                Err failure ->
                    ( { model | busy = False, keys = keys, failure = Just failure }, Cmd.none, Ui.unauthorized failure )

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    Splitter.update inner model.split
            in
            ( { model | split = split }, Cmd.map SplitMsg cmd, NoEffect )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd, NoEffect )

        ConfirmMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )

        NoOp ->
            ( model, Cmd.none, NoEffect )


openerOf : Dialog.Mode -> String
openerOf mode =
    case mode of
        Dialog.Creating ->
            "reconcile-create"

        Dialog.Splitting ->
            "reconcile-split"

        Dialog.Finding ->
            "reconcile-find"


focusRow : Maybe Int -> Cmd Msg
focusRow selected =
    case selected of
        Just id ->
            Klar.focus (rowId id) NoOp

        Nothing ->
            Cmd.none


{-| Side by side the selected line is in view beside the list. On a narrow screen it lies below it,
so a tapped line would seem to do nothing: then the focus, and with it the view, goes there.
-}
showDetail : Int -> Cmd Msg
showDetail id =
    Task.map2 (\row detail -> detail.element.y >= row.element.y + row.element.height && detail.element.x < row.element.x + row.element.width)
        (Browser.Dom.getElement (rowId id))
        (Browser.Dom.getElement detailId)
        |> Task.attempt (Result.withDefault False >> Placed)


{-| One write on a line: match, ignore, restore or unmatch.
-}
act : Locale -> Kind -> Int -> String -> Encode.Value -> Model -> ( Model, Cmd Msg, Effect )
act locale kind id action body model =
    if model.busy then
        ( model, Cmd.none, NoEffect )

    else
        let
            ( keys, send ) =
                Ui.write locale
                    { method = "POST", url = "/api/bank/transactions/" ++ String.fromInt id ++ "/" ++ action, body = Just body }
                    R.detailDecoder
                    (Acted kind id)
                    model.keys
        in
        ( { model | busy = True, keys = keys, failure = Nothing }, send, NoEffect )


{-| A toast's Undo and the key `u`: open a line again that is no longer in the list, as it was left when it
was matched or ignored. The version keeps two of them apart: the same line can be matched and undone twice.
-}
undo : Locale -> Done -> Model -> ( Model, Cmd Msg, Effect )
undo locale done model =
    case done of
        DidMatch line ->
            act locale Undoing line.id "unmatch" (R.encodeVersion line.version) model

        DidIgnore line ->
            act locale Reopening line.id "restore" (R.encodeVersion line.version) model

        DidBatch batch ->
            if model.busy then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( keys, send ) =
                        Ui.write locale
                            { method = "POST", url = "/api/bank/batches/" ++ String.fromInt batch ++ "/undo", body = Just (Encode.object []) }
                            R.acceptedDecoder
                            BatchUndone
                            model.keys
                in
                ( { model | busy = True, keys = keys, failure = Nothing }, send, NoEffect )


{-| The line that can be opened again; none for a batch.
-}
lineIn : Done -> Maybe Int
lineIn done =
    case done of
        DidMatch line ->
            Just line.id

        DidIgnore line ->
            Just line.id

        DidBatch _ ->
            Nothing


acted : Locale -> Kind -> Int -> Result Remote.Problem R.Detail -> Model -> ( Model, Cmd Msg, Effect )
acted locale kind id result model0 =
    let
        model =
            { model0 | busy = False }

        remaining =
            ids model |> List.filter (\i -> i /= id)

        following =
            if model.selected == Just id then
                Suggest.afterRemoval id (ids model)

            else
                model.selected
    in
    case result of
        Ok detail ->
            let
                lines =
                    Remote.withDefault [] model.lines |> List.filter (\l -> l.id /= id)

                moved =
                    { model
                        | lines = Remote.settle model.lines (Ok lines)
                        , total =
                            if List.member id (ids model) then
                                max 0 (model.total - 1)

                            else
                                model.total
                    }

                ( chosen, selectCmd ) =
                    select (Suggest.retarget remaining following) moved

                left =
                    { id = id, version = detail.line.version }

                -- one toast per line: what is said last replaces an Undo that no longer applies
                aboutLine =
                    Toast.key ("line-" ++ String.fromInt id)

                note text =
                    Toast.push [ aboutLine, Toast.tone Theme.Info, Toast.message text ] chosen.toasts

                pushed =
                    Toast.push
                        [ aboutLine
                        , Toast.tone Theme.Success
                        , Toast.title (T.toastMatched locale)
                        , Toast.message detail.line.description
                        , Toast.duration 10000
                        , Toast.action (T.undo locale) (Undo (DidMatch left))
                        ]
                        chosen.toasts

                ( toasts, toastCmd ) =
                    case kind of
                        Matching ->
                            pushed

                        Coding ->
                            -- KLAR GAP: a toast has one action, so the offer of a rule is a toast of its own
                            let
                                ( both, second ) =
                                    Toast.push
                                        [ Toast.tone Theme.Info
                                        , Toast.message (Rules.sameAgain locale)
                                        , Toast.duration 10000
                                        , Toast.action (Rules.createFromLine locale) (CreateRule id)
                                        ]
                                        (Tuple.first pushed)
                            in
                            ( both, Cmd.batch [ Tuple.second pushed, second ] )

                        Ignoring ->
                            Toast.push
                                [ aboutLine
                                , Toast.tone Theme.Info
                                , Toast.title (T.toastIgnored locale)
                                , Toast.message detail.line.description
                                , Toast.duration 10000
                                , Toast.action (T.undo locale) (Undo (DidIgnore left))
                                ]
                                chosen.toasts

                        Undoing ->
                            note (T.toastUndone locale)

                        Unmatching ->
                            note (T.toastUndone locale)

                        Restoring ->
                            note (T.toastRestored locale)

                        Reopening ->
                            note (T.toastRestored locale)
            in
            ( { chosen
                | toasts = toasts
                , last =
                    case kind of
                        Matching ->
                            Just (DidMatch left)

                        Coding ->
                            Just (DidMatch left)

                        Ignoring ->
                            Just (DidIgnore left)

                        _ ->
                            if Maybe.andThen lineIn chosen.last == Just id then
                                Nothing

                            else
                                chosen.last
              }
            , Cmd.batch
                [ selectCmd
                , Cmd.map ToastMsg toastCmd
                , focusRow (Suggest.retarget remaining following)
                , loadAccounts
                , loadExact model.account
                , if (kind == Undoing || kind == Reopening) && model.status == "open" then
                    loadLines moved 1

                  else
                    Cmd.none
                ]
            , NoEffect
            )

        Err failure ->
            if List.member (KlarApi.code failure) [ "alreadyMatched", "alreadyIgnored" ] then
                -- Somebody else got there first: say so and move on.
                let
                    lines =
                        Remote.withDefault [] model.lines |> List.filter (\l -> l.id /= id)

                    moved =
                        { model | lines = Remote.settle model.lines (Ok lines), total = max 0 (model.total - 1), failure = Just failure }

                    ( chosen, selectCmd ) =
                        select (Suggest.retarget remaining following) moved
                in
                ( { chosen | failure = Just failure }, Cmd.batch [ selectCmd, focusRow chosen.selected, loadAccounts, loadExact model.account ], NoEffect )

            else
                ( { model | failure = Just failure }, Cmd.none, Ui.unauthorized failure )



-- KEYS


{-| Without `bank.reconcile` only the two keys that move: the others would be refused.
-}
shortcuts : (Msg -> msg) -> Settings -> List String -> List (Shortcut.Shortcut msg)
shortcuts wrap settings permissions =
    let
        locale =
            Settings.locale settings

        group =
            T.groupName locale

        key c label msg =
            Shortcut.shortcut (Shortcut.char c) group label (wrap msg)
    in
    [ key 'j' (T.shortcutNext locale) (Move 1)
    , key 'k' (T.shortcutPrevious locale) (Move -1)
    ]
        ++ (if Ui.roleOf permissions "bank.reconcile" then
                [ key 'm' (T.shortcutAccept locale) (AcceptNth 1)
                , key '1' (T.shortcutOther locale) (AcceptNth 1)
                , key '2' (T.shortcutOther locale) (AcceptNth 2)
                , key '3' (T.shortcutOther locale) (AcceptNth 3)
                , key '4' (T.shortcutOther locale) (AcceptNth 4)
                , key '5' (T.shortcutOther locale) (AcceptNth 5)
                , key 'c' (P.shortcutCreate locale) (OpenDialog Dialog.Creating)
                , key 's' (P.shortcutSplit locale) (OpenDialog Dialog.Splitting)
                , key 'f' (P.shortcutFind locale) (OpenDialog Dialog.Finding)
                , key 'i' (T.shortcutIgnore locale) IgnoreSelected
                , key 'u' (T.shortcutUndo locale) UndoLast
                ]

            else
                []
           )
