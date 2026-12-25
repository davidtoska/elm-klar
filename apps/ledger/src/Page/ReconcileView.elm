module Page.ReconcileView exposing (overlays, view)

{-| The reconciliation workbench as it is drawn.
-}

import Api
import Api.Bank
import Api.Reconcile as R exposing (Line, Suggestion)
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
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Kbd as Kbd
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay as Overlay exposing (Overlay)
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
import Page.ReconcileTypes exposing (Model, Msg(..), detailId, lineOf, rowId)
import Route
import Ui exposing (Effect(..))


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        ( count, sum ) =
            case Remote.toMaybe model.exact of
                Just e ->
                    ( e.count, Ui.money settings e.sum )

                Nothing ->
                    ( 0, "" )
    in
    [ Toast.view ToastMsg [ Toast.settings settings ] model.toasts
    , Overlay.map DialogMsg (Dialog.overlay settings model.dialog)
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (T.acceptExactMessage locale count sum)
        , ConfirmDialog.confirmLabel (T.confirmLabel locale)
        , ConfirmDialog.cancelLabel (Copy.cancel locale)
        , ConfirmDialog.onConfirm ConfirmExact
        , ConfirmDialog.onCancel CancelExact
        , ConfirmDialog.settings settings
        ]
        model.confirm
        (T.acceptExactTitle locale)
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        account =
            Remote.toMaybe model.accounts
                |> Maybe.andThen (\list -> List.filter (\a -> a.id == model.account) list |> List.head)

        name =
            account |> Maybe.map (\a -> Locale.pick locale { nb = a.nameNb, en = a.name }) |> Maybe.withDefault ""

        exactButton =
            case Remote.toMaybe model.exact of
                Just e ->
                    if e.count > 0 && Context.can context "bank.reconcile" then
                        [ Button.view
                            [ Button.primary
                            , Button.id "reconcile-accept-exact"
                            , Button.onClick AskExact
                            , Button.settings settings
                            ]
                            (T.acceptExactButton locale e.count (Ui.money settings e.sum))
                        ]

                    else
                        []

                Nothing ->
                    []
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = T.reconcile locale
            , subtitle = T.introText locale name
            , back = Just ( Route.href Route.Bank, Bank.bank locale )
            , actions = exactButton
            , badges = []
            }
        , progress settings account
        , case model.failure of
            Just failure ->
                Alert.view
                    [ Alert.tone Theme.Danger
                    , Alert.title (T.cannotDo locale)
                    , Alert.id "reconcile-failure"
                    , Alert.onDismiss Dismiss
                    , Alert.settings settings
                    ]
                    (Api.explain locale failure)

            Nothing ->
                Html.text ""
        , SegmentedControl.view
            [ SegmentedControl.settings settings
            , SegmentedControl.label (T.statusLabel locale)
            , SegmentedControl.id "reconcile-status"
            , SegmentedControl.options
                [ SegmentedControl.option "open" (T.open locale)
                , SegmentedControl.option "matched" (T.matched locale)
                , SegmentedControl.option "ignored" (T.ignored locale)
                ]
            , SegmentedControl.selected model.status
            , SegmentedControl.onChange StatusChosen
            ]
        , Splitter.view SplitMsg
            [ Splitter.height 640, Splitter.stackBelow 900, Splitter.stackedAsContent, Splitter.settings settings ]
            model.split
            [ Splitter.pane (T.linesLabel locale) (viewList context model) |> Splitter.minPixels 320
            , Splitter.pane (T.detailHeading locale)
                (Html.div [ Attr.id detailId, Attr.tabindex -1 ]
                    [ if model.below then
                        Layout.stack [ Layout.gap 3 ]
                            [ Layout.row []
                                [ Button.view [ Button.ghost, Button.small, Button.id "reconcile-back", Button.icon Icon.arrowUp, Button.onClick BackToList, Button.settings settings ] (T.backToList locale) ]
                            , viewDetail context model
                            ]

                      else
                        viewDetail context model
                    ]
                )
                |> Splitter.minPixels 320
            ]
        , Text.caption (T.keysHelp locale (Context.can context "bank.reconcile"))
        ]


progress : Settings -> Maybe Api.Bank.BankAccount -> Html Msg
progress settings account =
    case account of
        Just a ->
            let
                locale =
                    Settings.locale settings

                total =
                    a.matchedCount + a.openCount
            in
            if total > 0 then
                Progress.view
                    [ Progress.outOf a.matchedCount total
                    , Progress.label (T.progressLabel locale)
                    , Progress.valueText (T.progressText locale a.matchedCount total)
                    , Progress.tone Theme.Success
                    , Progress.settings settings
                    ]

            else
                Html.text ""

        Nothing ->
            Html.text ""


viewList : Context -> Model -> Html Msg
viewList context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 2 ]
        (RemoteView.view
            [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
            model.lines
            (\lines ->
                if List.isEmpty lines then
                    [ Text.paragraph (T.noLines locale model.status) ]

                else
                    [ ListItem.keyedList
                        [ ListItem.ariaLabel (T.linesLabel locale), ListItem.listId "reconcile-lines", ListItem.settings settings ]
                        (List.map (\l -> ( String.fromInt l.id, row settings model l )) lines)
                    , if List.length lines < model.total then
                        Button.view [ Button.secondary, Button.id "reconcile-more", Button.onClick LoadMore, Button.settings settings ] (T.loadMore locale)

                      else
                        Html.text ""
                    ]
            )
        )


row : Settings -> Model -> Line -> Html Msg
row settings model line =
    let
        locale =
            Settings.locale settings

        heading =
            if String.isEmpty line.counterparty then
                line.description

            else
                line.counterparty

        secondary =
            Ui.date settings line.date
                ++ (if String.isEmpty line.kid then
                        ""

                    else
                        " - KID " ++ line.kid
                   )

        none =
            model.status == "open" && line.bestScore == 0

        trailing =
            [ Html.span
                [ Attr.style "display" "inline-block"
                , Attr.style "min-width" "7em"
                , Attr.style "text-align" "right"
                , Attr.style "font-variant-numeric" "tabular-nums"
                ]
                [ Html.text (Ui.money settings line.amount) ]
            ]
                ++ (if model.status == "open" then
                        [ Badge.status
                            (if none then
                                Theme.Warning

                             else
                                Theme.Info
                            )
                            (T.badge locale line.bestBadge line.bestCount)
                        ]

                    else
                        []
                   )
    in
    ListItem.view
        ([ ListItem.id (rowId line.id)
         , ListItem.secondary secondary
         , ListItem.trailing trailing
         , ListItem.selected (model.selected == Just line.id)
         , ListItem.onClick (Choose line.id)
         ]
            ++ (if none then
                    [ ListItem.accent Theme.Warning ]

                else
                    []
               )
        )
        heading


viewDetail : Context -> Model -> Html Msg
viewDetail context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case lineOf model of
        Nothing ->
            Text.paragraph (T.noSelection locale)

        Just line ->
            Layout.stack [ Layout.gap 3 ]
                [ lineCard settings line
                , if model.status == "open" then
                    suggestionsView context model line

                  else
                    doneView context model line
                ]


lineCard : Settings -> Line -> Html Msg
lineCard settings line =
    Card.view
        [ Card.title
            (if String.isEmpty line.counterparty then
                line.description

             else
                line.counterparty
            )
        , Card.headingLevel 2
        , Card.id "reconcile-line-card"
        , Card.subtitle line.description
        ]
        [ Stat.row
            [ Stat.view [ Stat.label (T.dateLabel (Settings.locale settings)), Stat.value (Ui.date settings line.date), Stat.settings settings ]
            , Stat.view [ Stat.label (T.amountColumn (Settings.locale settings)), Stat.money line.amount, Stat.settings settings ]
            , Stat.view
                [ Stat.label "KID"
                , Stat.value
                    (if String.isEmpty line.kid then
                        "-"

                     else
                        line.kid
                    )
                , Stat.settings settings
                ]
            ]
        ]


suggestionsView : Context -> Model -> Line -> Html Msg
suggestionsView context model line =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        canWrite =
            Context.can context "bank.reconcile"
    in
    Layout.stack [ Layout.gap 3 ]
        (Text.headingAt 3 (T.suggestionsHeading locale)
            :: RemoteView.view
                [ RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.suggestions
                (\suggestions ->
                    if List.isEmpty suggestions then
                        [ Alert.view [ Alert.tone Theme.Info, Alert.title (T.noSuggestion locale), Alert.id "reconcile-none", Alert.settings settings ] (T.noSuggestionText locale canWrite) ]

                    else
                        List.indexedMap (suggestionCard settings canWrite model.busy line) suggestions
                )
            ++ (if canWrite then
                    [ Layout.row [ Layout.gap 3, Layout.wrap ]
                        [ Button.view
                            [ Button.secondary, Button.id "reconcile-create", Button.ariaDisabled model.busy, Button.onClick (OpenDialog Dialog.Creating), Button.settings settings ]
                            (P.create locale ++ " (c)")
                        , Button.view
                            [ Button.secondary, Button.id "reconcile-split", Button.ariaDisabled model.busy, Button.onClick (OpenDialog Dialog.Splitting), Button.settings settings ]
                            (P.split locale ++ " (s)")
                        , Button.view
                            [ Button.secondary, Button.id "reconcile-find", Button.ariaDisabled model.busy, Button.onClick (OpenDialog Dialog.Finding), Button.settings settings ]
                            (P.find locale ++ " (f)")
                        , Button.view
                            [ Button.secondary, Button.id "reconcile-ignore", Button.ariaDisabled model.busy, Button.onClick IgnoreSelected, Button.settings settings ]
                            (T.ignore locale ++ " (i)")
                        ]
                    ]

                else
                    []
               )
        )


suggestionCard : Settings -> Bool -> Bool -> Line -> Int -> Suggestion -> Html Msg
suggestionCard settings canWrite busy line index s =
    let
        locale =
            Settings.locale settings

        entryMemo =
            Ui.memo locale { memo = s.entryMemo, memoNb = s.entryMemoNb }

        what =
            if s.kind == "existing" then
                [ Text.paragraph (s.entryNumber ++ " - " ++ Ui.date settings s.entryDate ++ " - " ++ entryMemo)
                , Text.caption (T.postsLink locale)
                ]

            else if s.kind == "bill" then
                [ Layout.row [ Layout.gap 3, Layout.wrap ]
                    [ Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.BillDetail s.billId))) s.billNumber
                    , Text.paragraph s.supplierName
                    , Text.caption (T.billCaption locale s.supplierRef (Ui.date settings s.billDue))
                    ]
                , Text.caption (T.postsBill locale)
                ]

            else if s.kind == "vat" then
                [ Text.paragraph (entryMemo ++ " - " ++ s.otherAccount) ]

            else if s.kind == "rule" then
                [ Text.paragraph (Rules.account locale ++ " " ++ Rules.target locale s.accountCode s.vatCode ++ " - " ++ s.entryMemo)
                , Text.caption (Rules.postsRule locale s.ruleName)
                ]

            else if s.kind == "transfer" then
                [ Text.paragraph (P.transferNote locale s.otherAccount (Ui.date settings s.otherDate) s.otherText)
                , Text.caption (P.postsTransfer locale)
                ]

            else
                List.map
                    (\inv ->
                        Layout.row [ Layout.gap 3, Layout.wrap ]
                            [ Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.InvoiceDetail inv.id))) inv.number
                            , Text.paragraph inv.customerName
                            , Text.caption (Ui.money settings inv.apply ++ " / " ++ Ui.money settings inv.outstanding)
                            ]
                    )
                    s.invoices
                    ++ [ Text.caption (T.postsPayment locale "1920") ]
                    ++ differenceNote settings s
                    ++ (if s.impliedRatePpm > 0 then
                            [ Text.caption (P.foreignNote locale (Format.decimal locale 3 (toFloat s.impliedRatePpm / 1000000))) ]

                        else
                            []
                       )
    in
    Card.view
        [ Card.title
            (if s.kind == "transfer" then
                P.badgeTransfer locale

             else
                T.badge locale s.badge (List.length s.invoices)
            )
        , Card.headingLevel 3
        , Card.id ("reconcile-suggestion-" ++ String.fromInt (index + 1))
        , Card.subtitle (T.scoreText locale s.score)
        ]
        [ Layout.stack [ Layout.gap 2 ]
            (what
                ++ (if s.acceptable && canWrite then
                        [ Layout.row [ Layout.gap 2, Layout.alignCenter ]
                            [ Button.view
                                [ Button.primary
                                , Button.id ("reconcile-accept-" ++ String.fromInt (index + 1))
                                , Button.loading busy
                                , Button.onClick (AcceptNth (index + 1))
                                , Button.settings settings
                                ]
                                (T.accept locale (index + 1))
                            , Kbd.view [ Kbd.settings settings, Kbd.small ]
                                (Shortcut.char
                                    (if index == 0 then
                                        'm'

                                     else
                                        Char.fromCode (48 + index + 1)
                                    )
                                )
                            ]
                        ]

                    else if Money.toMinor s.difference > 0 && canWrite then
                        [ Button.view
                            [ Button.secondary
                            , Button.id ("reconcile-accept-advance-" ++ String.fromInt (index + 1))
                            , Button.loading busy
                            , Button.onClick (AcceptAdvance (index + 1))
                            , Button.settings settings
                            ]
                            (P.settleAdvance locale)
                        ]

                    else
                        []
                   )
            )
        ]


differenceNote : Settings -> Suggestion -> List (Html Msg)
differenceNote settings s =
    let
        locale =
            Settings.locale settings

        minor =
            Money.toMinor s.difference
    in
    if minor < 0 then
        [ Text.caption (T.partPayment locale (Ui.money settings (Money.negate s.difference))) ]

    else if minor > 0 then
        [ Alert.view [ Alert.tone Theme.Warning, Alert.id "reconcile-overpayment", Alert.settings settings ] (T.overpayment locale (Ui.money settings s.difference)) ]

    else
        []


doneView : Context -> Model -> Line -> Html Msg
doneView context model line =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        canWrite =
            Context.can context "bank.reconcile"
    in
    Layout.stack [ Layout.gap 3 ]
        (if model.status == "matched" then
            [ Text.headingAt 3 (T.matchesHeading locale)
            , RemoteView.view
                [ RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.detail
                (\detail ->
                    List.map
                        (\m ->
                            Text.paragraph
                                ((if m.kind == "bill_payment" then
                                    m.billNumber ++ " " ++ m.supplierName

                                  else if m.kind == "existing" && String.isEmpty m.invoiceNumber then
                                    m.entryNumber

                                  else
                                    m.invoiceNumber ++ " " ++ m.customerName
                                 )
                                    ++ " - "
                                    ++ Ui.money settings m.amount
                                    ++ " - "
                                    ++ T.matchedBy locale m.createdBy
                                )
                        )
                        detail.matches
                )
                |> Layout.stack [ Layout.gap 1 ]
            , if canWrite then
                Button.view [ Button.secondary, Button.id "reconcile-unmatch", Button.ariaDisabled model.busy, Button.onClick UnmatchSelected, Button.settings settings ] (T.unmatch locale)

              else
                Html.text ""
            ]

         else
            [ Text.paragraph (T.unmatchedNothing locale)
            , if canWrite then
                Button.view [ Button.secondary, Button.id "reconcile-restore", Button.ariaDisabled model.busy, Button.onClick RestoreSelected, Button.settings settings ] (T.restore locale)

              else
                Html.text ""
            ]
        )
