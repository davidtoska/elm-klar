module Ui.Leave exposing (card, statusBadge)

{-| What the leave screens share: the card of one leave type's balance (My time off and
the Time off tab of a record) and the badge of a request's status.
-}

import Api.Leave exposing (Card, LeaveType)
import Context exposing (Context)
import Copy.Leave as C
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Progress as Progress
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


statusBadge : Context -> String -> Html msg
statusBadge ctx status =
    Badge.view [ Badge.tone (Ui.statusTone status), Badge.settings ctx.settings ] (C.statusLabel (Ui.lang ctx) status)


{-| One balance. A type with a balance shows what is available, with the ledger figures
under it; a type without one (sick leave) shows spells and days in the last 12 months.
The booked balance is the sum of the ledger rows of the year: it is the footer of the
ledger table.
-}
card : Context -> List LeaveType -> Card -> Html msg
card ctx types c =
    let
        lang =
            Ui.lang ctx

        title =
            C.typeLabel lang types c.code

        days centidays =
            C.amount lang centidays
    in
    Card.view [ Card.title title, Card.id ("leave-card-" ++ c.code) ]
        (if c.hasBalance then
            [ Layout.stack [ Layout.gap 3 ]
                [ Stat.view
                    [ Stat.label (Ui.pick ctx "Tilgjengelig" "Available")
                    , Stat.value (days c.availableC)
                    , Stat.settings ctx.settings
                    ]
                , Progress.view
                    [ Progress.value (progressOf c)
                    , Progress.ariaLabel (Ui.pick ctx "Brukt av tildelt" "Used of granted" ++ ": " ++ title)
                    , Progress.settings ctx.settings
                    ]
                , if c.projected then
                    Badge.view [ Badge.tone Theme.Info, Badge.settings ctx.settings ] (Ui.pick ctx "Anslått" "Projected")

                  else
                    Html.text ""
                , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                    ([ DescriptionList.text (Ui.pick ctx "Tildelt" "Granted") (days c.grantedC)
                     , DescriptionList.text (C.carriedOver lang) (days c.carriedC ++ expiry ctx c)
                     , DescriptionList.text (Ui.pick ctx "Tatt ut" "Taken") (days c.takenC)
                     , DescriptionList.text (Ui.pick ctx "Planlagt" "Planned") (days (c.plannedC + c.pendingC))
                     ]
                        ++ (if c.expiredC /= 0 then
                                [ DescriptionList.text (Ui.pick ctx "Utløpt" "Expired") (days c.expiredC) ]

                            else
                                []
                           )
                        ++ [ DescriptionList.text (Ui.pick ctx "I hovedboken" "In the ledger") (days c.balanceC) ]
                    )
                ]
            ]

         else
            [ Layout.stack [ Layout.gap 2 ]
                [ Stat.view [ Stat.label (Ui.pick ctx "Siste 12 måneder" "Last 12 months"), Stat.value (days c.daysC), Stat.settings ctx.settings ]
                , Text.muted (String.fromInt c.spells ++ " " ++ Ui.pick ctx "perioder" "spells")
                ]
            ]
        )


{-| Part of what is granted and carried that is used, taken or planned (0 to 1).
-}
progressOf : Card -> Float
progressOf c =
    let
        total =
            c.grantedC + c.carriedC

        used =
            c.takenC + c.plannedC + c.pendingC
    in
    if total <= 0 then
        0

    else
        clamp 0 1 (toFloat used / toFloat total)


expiry : Context -> Card -> String
expiry ctx c =
    if c.carriedC > 0 && c.carryExpiry /= "" then
        " (" ++ Ui.pick ctx "utløper " "expires " ++ c.carryExpiry ++ ")"

    else
        ""
