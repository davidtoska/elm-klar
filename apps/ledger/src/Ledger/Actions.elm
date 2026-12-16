module Ledger.Actions exposing
    ( Action(..)
    , Availability(..)
    , Event(..)
    , availability
    , button
    , lifecycle
    , reasonOf
    )

{-| What a person may do with an invoice, in one place: the page draws its buttons from
`availability`, and the status diagram is the same rules as a state machine. An action the
person has no permission for is `Hidden`; one the invoice's state forbids is `Unavailable` with the
reason, drawn as a button that stays focusable and says why in a tooltip.
-}

import Api.Invoices exposing (InvoiceRow)
import Copy.Invoice as C
import Copy.Invoices as T
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Settings as Settings exposing (Settings)
import Klar.StateMachine as Machine
import Klar.Tooltip as Tooltip


type Action
    = Issue
    | Pay
    | Credit
    | Print


type Availability
    = Hidden
    | Unavailable String
    | Available


{-| The events of the status diagram.
-}
type Event
    = IssueEvent
    | PayEvent
    | CreditEvent


availability : Locale -> List String -> InvoiceRow -> Action -> Availability
availability locale permissions row action =
    let
        may permission =
            List.member permission permissions

        isInvoice =
            row.kind == "invoice"
    in
    case action of
        Issue ->
            if not (may "invoice.issue") then
                Hidden

            else if row.status == "draft" then
                Available

            else
                Unavailable (T.reasonAlreadyIssued locale)

        Pay ->
            if not (may "payment.register") || not isInvoice then
                Hidden

            else if row.status == "issued" && Money.toMinor row.outstanding > 0 then
                Available

            else
                Unavailable (T.reasonNotPayable locale)

        Credit ->
            if not (may "invoice.credit") || not isInvoice then
                Hidden

            else if row.status == "issued" && Money.toMinor row.paid == 0 then
                Available

            else if row.status == "issued" then
                Unavailable (T.reasonCreditPaid locale)

            else
                Unavailable (T.reasonAlreadyCredited locale)

        Print ->
            if row.status == "draft" then
                Unavailable (T.reasonIssueFirst locale)

            else
                Available


reasonOf : Availability -> Maybe String
reasonOf a =
    case a of
        Unavailable reason ->
            Just reason

        _ ->
            Nothing


{-| One action as a button. An unavailable one is `aria-disabled` (the keyboard still reaches it)
and a tooltip tells why; it sends nothing.
-}
button :
    Settings
    ->
        { id : String
        , label : String
        , icon : Icon.Icon
        , primary : Bool
        , loading : Bool
        , onClick : Maybe msg
        , href : Maybe String
        }
    -> Availability
    -> Html msg
button settings config available =
    let
        base =
            [ Button.icon config.icon, Button.id config.id, Button.settings settings ]
                ++ (if config.primary then
                        [ Button.primary ]

                    else
                        [ Button.secondary ]
                   )
    in
    case available of
        Hidden ->
            Html.text ""

        Unavailable reason ->
            Tooltip.wrap [ Tooltip.id (config.id ++ "-tip"), Tooltip.below, Tooltip.settings settings ]
                reason
                (\tip -> Button.view (base ++ [ Button.ariaDisabled True, Button.htmlAttrs tip ]) config.label)

        Available ->
            Button.view
                (base
                    ++ [ Button.loading config.loading ]
                    ++ (case config.onClick of
                            Just msg ->
                                [ Button.onClick msg ]

                            Nothing ->
                                []
                       )
                    ++ (case config.href of
                            Just target ->
                                [ Button.href (Link.internal target), Button.newTab ]

                            Nothing ->
                                []
                       )
                )
                config.label


{-| The life cycle of an invoice as a diagram: the current state is the invoice's status. It has no
`onTransition`, so it draws no enabled button: the buttons of the page do the work.
-}
lifecycle : Settings -> String -> Html msg
lifecycle settings status =
    let
        locale =
            Settings.locale settings

        state id terminal =
            { id = id, label = C.statusName locale id, terminal = terminal }
    in
    Machine.view [ Machine.id "invoice-status", Machine.settings settings ]
        { states = [ state "draft" False, state "issued" False, state "paid" True, state "credited" True ]
        , transitions =
            [ { from = "draft", to = "issued", event = IssueEvent, label = T.eventIssue locale }
            , { from = "issued", to = "paid", event = PayEvent, label = T.eventPay locale }
            , { from = "issued", to = "credited", event = CreditEvent, label = T.eventCredit locale }
            ]
        , current = status
        }
