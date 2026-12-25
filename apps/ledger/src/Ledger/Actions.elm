module Ledger.Actions exposing
    ( Action(..)
    , Availability(..)
    , Event(..)
    , availability
    , button
    , isOthers
    , lifecycle
    , reasonOf
    )

{-| What a person may do with an invoice, in one place: the page draws its buttons from
`availability`, and the status diagram is the same rules as a state machine. An action the
person has no permission for is `Hidden`; one the invoice's state forbids is `Unavailable` with the
reason, drawn as a button that stays focusable and says why in a tooltip.
-}

import Api.Invoices exposing (Invoice)
import Api.Session exposing (User)
import Copy.Credits as Credits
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


{-| `Edit` and `Issue` of a draft are for the sales user who made it: `isOthers` says so.
-}
type Action
    = Edit
    | Issue
    | Pay
    | Credit
    | WriteOff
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
    | WriteOffEvent


{-| A sales user may read every draft and write only their own (plan, section 2).
-}
isOthers : User -> Invoice -> Bool
isOthers user invoice =
    user.role == "sales" && invoice.row.status == "draft" && invoice.createdById /= user.id


availability : Locale -> List String -> User -> Invoice -> Action -> Availability
availability locale permissions user invoice action =
    let
        row =
            invoice.row

        may permission =
            List.member permission permissions

        isInvoice =
            row.kind == "invoice"
    in
    case action of
        Edit ->
            if not (may "invoice.draft") || row.status /= "draft" then
                Hidden

            else if isOthers user invoice then
                Unavailable (T.reasonNotYours locale)

            else
                Available

        Issue ->
            if not (may "invoice.issue") then
                Hidden

            else if isOthers user invoice then
                Unavailable (T.reasonNotYours locale)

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

            else if List.member row.status [ "issued", "paid" ] && Money.toMinor row.gross > Money.toMinor row.credited then
                Available

            else
                Unavailable (Credits.notCreditable locale)

        WriteOff ->
            if not (may "invoice.credit") || not isInvoice || row.status == "draft" then
                Hidden

            else if row.status == "issued" && Money.toMinor row.outstanding > 0 then
                Available

            else
                Unavailable (Credits.notOpen locale)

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


{-| One action as a button; `href` is an address and whether it opens in a new tab. An unavailable one is `aria-disabled` (the keyboard still reaches it)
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
        , href : Maybe ( String, Bool )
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
                            Just ( target, newTab ) ->
                                Button.href (Link.internal target)
                                    :: (if newTab then
                                            [ Button.newTab ]

                                        else
                                            []
                                       )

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
        { states = [ state "draft" False, state "issued" False, state "paid" False, state "credited" True, state "written_off" True ]
        , transitions =
            [ { from = "draft", to = "issued", event = IssueEvent, label = T.eventIssue locale }
            , { from = "issued", to = "paid", event = PayEvent, label = T.eventPay locale }
            , { from = "issued", to = "credited", event = CreditEvent, label = T.eventCredit locale }
            , { from = "paid", to = "credited", event = CreditEvent, label = T.eventCredit locale }
            , { from = "issued", to = "written_off", event = WriteOffEvent, label = Credits.loss locale }
            ]
        , current = status
        }
