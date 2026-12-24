module Page.EmployeePay exposing (view)

{-| The pay cards of the record's Job and pay tab (S21): where the current salary sits in its
salary band (a `Progress` and the compa-ratio) and the salary over time as a line with the
band's minimum, midpoint and maximum as three dashed lines. Both come from the pay group of
`/records`; a viewer without it gets no cards at all (the chart is absent, not empty).
-}

import Api.Employee exposing (PayBand, PayRecord, Records)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Money as Money
import Klar.Progress as Progress
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


view : Context -> Records -> List (Html msg)
view ctx records =
    case records.pay of
        Nothing ->
            []

        Just pays ->
            let
                live =
                    List.filter (\r -> r.state /= "cancelled") pays
            in
            case List.filter (\r -> r.state == "current") live |> List.head of
                Nothing ->
                    []

                Just current ->
                    [ positionCard ctx records.band current, chartCard ctx records.band current live ]


{-| Where the salary is between the minimum and the maximum, and against the midpoint.
-}
positionCard : Context -> Maybe PayBand -> PayRecord -> Html msg
positionCard ctx band current =
    let
        t =
            Ui.pick ctx
    in
    Card.view [ Card.title (t "Plass i lønnsbåndet" "Position in the salary band"), Card.id "pay-band-card" ]
        (case band of
            Just b ->
                let
                    span =
                        toFloat (b.maxMinor - b.minMinor)

                    position =
                        if span <= 0 then
                            0

                        else
                            toFloat (current.salaryMinor - b.minMinor) / span * 100

                    permille =
                        current.salaryMinor * 1000 // max 1 b.midMinor

                    outside =
                        current.salaryMinor < b.minMinor || current.salaryMinor > b.maxMinor
                in
                [ Progress.view
                    [ Progress.settings ctx.settings
                    , Progress.value position
                    , Progress.tone
                        (if outside then
                            Theme.Warning

                         else
                            Theme.Success
                        )
                    , Progress.ariaLabel (t "Lønn mellom bånd minimum og maksimum" "Salary between the band minimum and maximum")
                    , Progress.valueText (String.fromInt (round position) ++ " %")
                    ]
                , DescriptionList.view [ DescriptionList.settings ctx.settings ]
                    [ DescriptionList.text (t "Bånd" "Band") (amount ctx b.currency b.minMinor ++ " - " ++ amount ctx b.currency b.maxMinor)
                    , DescriptionList.text (t "Midtpunkt" "Midpoint") (amount ctx b.currency b.midMinor)
                    , DescriptionList.text (t "Compa-ratio" "Compa-ratio") (Format.decimal (Ui.lang ctx) 1 (toFloat permille / 10) ++ " %")
                    , DescriptionList.text (t "Plass i båndet" "Position in the band")
                        (if outside then
                            t "Utenfor båndet" "Outside the band"

                         else
                            String.fromInt (round position) ++ " %"
                        )
                    ]
                ]

            Nothing ->
                [ Text.muted (t "Det finnes ikke noe lønnsbånd for denne stillingsfamilien og dette nivået." "There is no salary band for this job family and level.") ]
        )


chartCard : Context -> Maybe PayBand -> PayRecord -> List PayRecord -> Html msg
chartCard ctx band current live =
    let
        t =
            Ui.pick ctx

        currency =
            current.currency

        points =
            live
                |> List.filter (\r -> r.currency == currency)
                |> List.filterMap (\r -> Date.fromIso r.effectiveFrom |> Maybe.map (\d -> ( d, r.salaryMinor )))

        major minor =
            toFloat minor / 100

        flat minor =
            List.map (\_ -> major minor) points

        bandSeries =
            case band of
                Just b ->
                    if b.currency == currency then
                        [ Chart.series (t "Bånd minimum" "Band minimum") (flat b.minMinor) |> Chart.dashed
                        , Chart.series (t "Bånd midtpunkt" "Band midpoint") (flat b.midMinor) |> Chart.dashed
                        , Chart.series (t "Bånd maksimum" "Band maximum") (flat b.maxMinor) |> Chart.dashed
                        ]

                    else
                        []

                Nothing ->
                    []
    in
    Card.view [ Card.title (t "Lønn over tid" "Salary over time"), Card.id "pay-chart-card" ]
        [ Chart.line
            [ Chart.id "pay-over-time"
            , Chart.dates (List.map Tuple.first points)
            , Chart.ariaLabel (t "Årslønn per ikrafttredelsesdato, med bånd, i " "Annual salary by effective date, with the band, in " ++ currency)
            , Chart.unit currency
            , Chart.showTable
            , Chart.settings ctx.settings
            ]
            (Chart.series (t "Lønn" "Salary") (List.map (Tuple.second >> major) points) :: bandSeries)
        ]


amount : Context -> String -> Int -> String
amount ctx code minor =
    Money.currency code
        |> Maybe.andThen (\cur -> Money.fromMinor cur minor)
        |> Maybe.map (Money.toString (Ui.lang ctx))
        |> Maybe.withDefault "-"
