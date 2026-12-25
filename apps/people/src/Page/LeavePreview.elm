module Page.LeavePreview exposing (facts)

{-| What a leave request would cost and who it affects, as the server's preview says:
the cost in working days, the holidays inside, the balance of each year, the
self-certification count of sick leave, the cover and who is away at the same time.
-}

import Api.Leave as Leave exposing (Preview)
import Context exposing (Context)
import Copy.Leave as C
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Avatar as Avatar
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


facts : Context -> Preview -> Html msg
facts ctx p =
    let
        lang =
            Ui.lang ctx

        problems =
            Dict.toList p.fields |> List.filter (\( k, _ ) -> k /= "reason") |> List.map Tuple.second

        daysText =
            if p.amountC == 0 then
                ""

            else
                Ui.pick ctx (daysWord lang p.amountC "arbeidsdag" "arbeidsdager") (daysWord lang p.amountC "working day" "working days")
                    ++ (if p.workDays /= "" && p.workDays /= "12345" then
                            " (" ++ Ui.pick ctx "du jobber " "you work " ++ C.weekdays lang p.workDays ++ ")"

                        else
                            ""
                       )

        row label value =
            if value == "" then
                []

            else
                [ DescriptionList.text label value ]
    in
    Layout.stack [ Layout.gap 3 ]
        (List.map (\m -> Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] m) problems
            ++ [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                    (row (Ui.pick ctx "Kostnad" "Cost") daysText
                        ++ row (Ui.pick ctx "Helligdager i perioden" "Public holidays in the period")
                            (String.join "; " (List.map (\h -> C.date (Ui.lang ctx) h.day ++ " " ++ Ui.pick ctx h.nameNb h.nameEn) p.holidays))
                        ++ List.concatMap (yearRow ctx) p.years
                        ++ (case p.selfCert of
                                Just s ->
                                    row (Ui.pick ctx "Egenmelding" "Self-certification")
                                        (Ui.pick ctx
                                            (String.fromInt s.spells ++ " av " ++ String.fromInt s.maxSpells ++ " egenmeldinger brukt siste 12 måneder; opptil " ++ String.fromInt s.maxDays ++ " dager hver.")
                                            (String.fromInt s.spells ++ " of " ++ String.fromInt s.maxSpells ++ " self-certified spells used in the last 12 months; up to " ++ String.fromInt s.maxDays ++ " days each.")
                                        )

                                Nothing ->
                                    []
                           )
                        ++ row (Ui.pick ctx "Godkjennes av" "Approved by")
                            (if p.status == "approved" then
                                Ui.pick ctx "Registreres med en gang, ingen godkjenning trengs." "Registered at once, no approval needed."

                             else
                                String.join ", " p.approvers
                            )
                    )
               ]
            ++ (if p.needsCertificate then
                    [ Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (Ui.pick ctx "Dette trenger sykmelding." "This needs a medical certificate.") ]

                else
                    []
               )
            ++ (if List.isEmpty p.coverageDays then
                    []

                else
                    [ Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ]
                        (Ui.pick ctx "Avdelingen kommer under minstebemanningen disse dagene: " "The department falls under its minimum cover on: " ++ String.join ", " (List.map (Ui.day ctx) p.coverageDays))
                    ]
               )
            ++ [ awayView ctx p ]
        )


daysWord : Locale -> Int -> String -> String -> String
daysWord lang centidays one many =
    let
        text =
            C.amount lang centidays
                |> String.split " "
                |> List.head
                |> Maybe.withDefault ""
    in
    text
        ++ " "
        ++ (if centidays == 100 then
                one

            else
                many
           )


yearRow : Context -> Leave.YearUse -> List (DescriptionList.Item msg)
yearRow ctx u =
    let
        lang =
            Ui.lang ctx

        head =
            String.fromInt u.year
    in
    [ DescriptionList.text (Ui.pick ctx ("Saldo " ++ head) ("Balance " ++ head))
        (Ui.pick ctx "Teller mot din rett i " "Counts against your "
            ++ head
            ++ (if u.projected then
                    Ui.pick ctx " (anslått). " " entitlement (projected). "

                else
                    Ui.pick ctx ". " " entitlement. "
               )
            ++ Ui.pick ctx "Igjen etterpå: " "Left afterwards: "
            ++ C.amount lang u.afterC
        )
    ]


awayView : Context -> Preview -> Html msg
awayView ctx p =
    if List.isEmpty p.teammates then
        Text.muted (Ui.pick ctx "Ingen i teamet er borte i perioden." "Nobody on your team is away in the period.")

    else
        Layout.row [ Layout.gap 3, Layout.alignCenter ]
            [ Avatar.group [ Avatar.settings ctx.settings ] (List.map (\a -> Avatar.entry a.name) p.teammates)
            , Text.muted
                (Ui.pick ctx "Borte samtidig: " "Away at the same time: "
                    ++ String.join ", " (List.map (\a -> a.name ++ " (" ++ C.period (Ui.lang ctx) a ++ ")") p.teammates)
                )
            ]
