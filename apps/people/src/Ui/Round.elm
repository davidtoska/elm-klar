module Ui.Round exposing (amount, budgetText, facts, status, totals)

{-| How a pay round is shown in the list, on its own page and in the Inbox.
-}

import Api.Round exposing (Round, Total)
import Context exposing (Context)
import Copy.Leave as L
import Html exposing (Html)
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Money as Money
import Klar.Stat as Stat
import Klar.Theme as Theme
import Ui
import Ui.Leave


status : Context -> String -> ( Theme.Tone, String )
status ctx code =
    let
        t =
            Ui.pick ctx
    in
    case code of
        "submitted" ->
            ( Theme.Info, t "Til godkjenning" "Waiting for approval" )

        "approved" ->
            ( Theme.Success, t "Godkjent" "Approved" )

        "rejected" ->
            ( Theme.Danger, t "Avslått" "Rejected" )

        "applied" ->
            ( Theme.Success, t "Gjennomført" "Applied" )

        _ ->
            ( Theme.Neutral, t "Utkast" "Draft" )


amount : Context -> String -> Int -> String
amount ctx currency minor =
    Money.currency currency
        |> Maybe.andThen (\c -> Money.fromMinor c minor)
        |> Maybe.map (Money.toString (Ui.lang ctx))
        |> Maybe.withDefault (String.fromInt (minor // 100) ++ " " ++ currency)


budgetText : Context -> Int -> String
budgetText ctx bp =
    Format.decimal (Ui.lang ctx) 2 (toFloat bp / 100) ++ " %"


{-| A tile per currency. `extra` is what is typed and not saved yet, in minor units.
-}
totals : Context -> (String -> Int) -> List Total -> Html msg
totals ctx extra list =
    let
        t =
            Ui.pick ctx

        tile total =
            let
                used =
                    total.used + extra total.currency

                left =
                    total.budget - used
            in
            Stat.view
                [ Stat.label (total.currency ++ ": " ++ t "økninger" "raises")
                , Stat.value (amount ctx total.currency used)
                , Stat.caption
                    (t "Ramme " "Budget "
                        ++ amount ctx total.currency total.budget
                        ++ (if left < 0 then
                                t ", over med " ", over by " ++ amount ctx total.currency (negate left)

                            else
                                t ", igjen " ", left " ++ amount ctx total.currency left
                           )
                    )
                , Stat.settings ctx.settings
                ]
    in
    Stat.row (List.map tile list)


facts : Context -> Round -> List (Html msg)
facts ctx r =
    let
        t =
            Ui.pick ctx
    in
    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
        [ DescriptionList.text (t "Lønnsoppgjør" "Pay round") r.name
        , DescriptionList.text (t "Gjelder fra" "Effective from") (L.date (Ui.lang ctx) r.effectiveDate)
        , DescriptionList.text (t "Ramme" "Budget") (budgetText ctx r.budgetBp)
        , DescriptionList.text (t "Ny lønn" "New salary") (String.fromInt r.changed ++ t " av " " of " ++ String.fromInt r.people)
        ]
    , totals ctx (\_ -> 0) r.totals
    , Ui.Leave.approval ctx r
    ]
