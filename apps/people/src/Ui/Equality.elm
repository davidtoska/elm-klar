module Ui.Equality exposing (Line, chart, definitions, groupLabel, lines, table)

{-| The equality statement as the report page and the printed page both draw it: one table
with the women, the men and the comparison under each level group, the bar chart and the
definitions. A withheld group is one line without a figure and is not in the chart.
-}

import Api.Equality exposing (Group, Report, Side)
import Context exposing (Context)
import Copy.Leave as L
import Html exposing (Html)
import Klar.Chart as Chart
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote
import Klar.Table as Table
import Klar.Text as Text
import Ui


{-| One line of the table; every figure is ready text.
-}
type alias Line =
    { id : String, group : String, who : String, people : String, average : String, median : String, partTime : String, temporary : String, parental : String }


groupLabel : Context -> String -> String
groupLabel ctx key =
    if key == "all" then
        Ui.pick ctx "Alle nivåer" "All levels"

    else
        Ui.pick ctx "Nivå " "Level " ++ key


lines : Context -> Report -> List Line
lines ctx report =
    List.concatMap (groupLines ctx) report.groups


groupLines : Context -> Group -> List Line
groupLines ctx g =
    let
        t =
            Ui.pick ctx

        few =
            t "Færre enn 5" "Fewer than 5"

        label =
            groupLabel ctx g.group

        percent v =
            Format.decimal (Ui.lang ctx) 1 v ++ " %"

        money minor =
            Ui.formatAmount (Ui.lang ctx) (minor // 100)

        line : String -> String -> Side -> Line
        line key who s =
            { id = g.group ++ "-" ++ key
            , group = label
            , who = who
            , people = String.fromInt s.count
            , average = money s.averageMinor
            , median = money s.medianMinor
            , partTime = percent s.partTime
            , temporary = percent s.temporary
            , parental = s.parentalWeeks |> Maybe.map (Format.decimal (Ui.lang ctx) 1) |> Maybe.withDefault few
            }
    in
    case ( g.women, g.men ) of
        ( Just women, Just men ) ->
            [ line "women" (t "Kvinner" "Women") women
            , line "men" (t "Menn" "Men") men
            , { id = g.group ++ "-ratio"
              , group = label
              , who = t "Kvinner i % av menn" "Women in % of men"
              , people = ""
              , average = g.averagePercent |> Maybe.map percent |> Maybe.withDefault "-"
              , median = g.medianPercent |> Maybe.map percent |> Maybe.withDefault "-"
              , partTime = ""
              , temporary = ""
              , parental = ""
              }
            ]

        _ ->
            let
                text =
                    if g.group == "all" then
                        t "Holdt tilbake" "Withheld"

                    else
                        few
            in
            [ { id = g.group ++ "-withheld", group = label, who = t "Kvinner og menn" "Women and men", people = text, average = text, median = text, partTime = text, temporary = text, parental = text } ]


table : Context -> (Table.Msg -> msg) -> Table.State String -> Report -> Html msg
table ctx toMsg state report =
    let
        t =
            Ui.pick ctx

        figure id title value width =
            Table.text (Table.columnId id) title value [ Table.alignRight, Table.unsortable, Table.width width ]
    in
    Table.view toMsg
        [ Table.rowId Ids.string .id
        , Table.rowLabel (\l -> l.group ++ ", " ++ l.who)
        , Table.remote (Remote.Loaded (lines ctx report))
        , Table.columns
            [ Table.text (Table.columnId "group") (t "Nivågruppe" "Level group") .group [ Table.hiddenByDefault, Table.unsortable ]
            , Table.text (Table.columnId "who") (t "Kjønn" "Gender") .who [ Table.minWidth 160, Table.unsortable ]
            , figure "people" (t "Personer" "People") .people 110
            , figure "average" (t "Snittlønn, kr" "Average pay, NOK") .average 140
            , figure "median" (t "Medianlønn, kr" "Median pay, NOK") .median 140
            , figure "partTime" (t "Deltid" "Part-time") .partTime 110
            , figure "temporary" (t "Midlertidig" "Temporary") .temporary 110
            , figure "parental" (t "Uker foreldreperm." "Parental leave, weeks") .parental 160
            ]
        , Table.groupBy (Table.columnId "group")
        , Table.unpaged
        , Table.ariaLabel (t "Lønn og vilkår etter nivå og kjønn" "Pay and conditions by level and gender")
        , Table.settings ctx.settings
        ]
        state


chart : Context -> Report -> Html msg
chart ctx report =
    let
        t =
            Ui.pick ctx

        shown =
            List.filterMap (\g -> Maybe.map2 (\average median -> ( groupLabel ctx g.group, average, median )) g.averagePercent g.medianPercent) report.groups
    in
    Chart.bar
        [ Chart.id "chart-equality"
        , Chart.categories (List.map (\( label, _, _ ) -> label) shown)
        , Chart.unit "%"
        , Chart.referenceLine 100 (t "Lik lønn" "Equal pay")
        , Chart.ariaLabel (t "Kvinners lønn i prosent av menns etter nivågruppe" "Women's pay in percent of men's by level group")
        , Chart.emptyText (t "Ingen gruppe er stor nok til å vises." "No group is large enough to show.")
        , Chart.settings ctx.settings
        ]
        [ Chart.series (t "Snittlønn" "Average pay") (List.map (\( _, average, _ ) -> average) shown)
        , Chart.series (t "Medianlønn" "Median pay") (List.map (\( _, _, median ) -> median) shown)
        ]


definitions : Context -> Report -> Html msg
definitions ctx report =
    let
        t =
            Ui.pick ctx

        day =
            L.date (Ui.lang ctx) report.asOf
    in
    (Layout.stack [ Layout.gap 2 ] << List.map Text.muted)
        [ t "Hvem: ansatte i Norge per " "Who: people employed in Norway on " ++ day ++ t ", uten innleide." ", without contractors."
        , t "Lønn: årslønn i full stilling den dagen, uten bonus; annen valuta er regnet om til kroner." "Pay: the annual salary for a full position on that day, without bonus; other currencies are converted to NOK."
        , t "Deltid: stillingsprosent under 100. Midlertidig: tidsbegrenset avtale eller praktikant." "Part-time: a position below 100 %. Temporary: a fixed-term contract or an internship."
        , t "Uker foreldrepermisjon: snitt for dem som tok ut permisjon i året." "Parental leave: average weeks of those who took any in the year."
        , t "Grupper med færre enn " "Groups with fewer than " ++ String.fromInt report.minimum ++ t " kvinner eller menn vises uten tall. Tallene for alle nivåer holdes tilbake når differansen ville røpe så få." " women or men are shown without figures. The figures of all levels are withheld when the difference would give so few away."
        , t "Personer uten registrert kjønn, eller med et annet, er ikke med i tallene." "People without a registered gender, or with another one, are not in the figures."
        ]
