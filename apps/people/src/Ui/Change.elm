module Ui.Change exposing (bandText, facts, summary, title, value)

{-| How a change that waits for approval is shown: in the Inbox and on the record.
-}

import Api.Change exposing (DiffRow, Request)
import Context exposing (Context)
import Copy
import Copy.Employee as E
import Copy.Labels as Labels
import Copy.Leave as L
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Format as Format
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Theme as Theme
import Ui
import Ui.Leave


title : Context -> Request -> String
title ctx r =
    if r.kind == "bank" then
        Ui.pick ctx "Ny bankkonto" "New bank account"

    else
        Labels.reasonLabel (Ui.lang ctx) r.reason


summary : Context -> Request -> String
summary ctx r =
    if r.kind == "bank" then
        Ui.pick ctx "Venter på Lønn" "Waiting for Payroll"

    else
        Ui.pick ctx "Gjelder fra " "Effective from " ++ L.date (Ui.lang ctx) r.effectiveFrom


bandText : Context -> String -> Maybe String
bandText ctx band =
    case band of
        "inside" ->
            Just (Ui.pick ctx "Innenfor lønnsbåndet" "Inside the band")

        "outside" ->
            Just (Ui.pick ctx "Utenfor lønnsbåndet" "Outside the band")

        _ ->
            Nothing


facts : Context -> Request -> List (Html msg)
facts ctx r =
    let
        t =
            Ui.pick ctx

        row label content =
            if content == "" then
                []

            else
                [ DescriptionList.text label content ]
    in
    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
        (row (t "Person" "Person") r.employeeName
            ++ (if r.kind == "bank" then
                    []

                else
                    row (t "Foreslått av" "Proposed by") r.requestedByName
                        ++ row (t "Type endring" "Kind of change") (title ctx r)
                        ++ row (t "Gjelder fra" "Effective from") (L.date (Ui.lang ctx) r.effectiveFrom)
                        ++ row (t "Lønnen er" "The salary is") (bandText ctx r.band |> Maybe.withDefault "")
                        ++ row (t "Merknad" "Note") r.note
               )
        )
    , Diff.viewStatic [ Diff.ariaLabel (t "Dette endres" "What will change"), Diff.settings ctx.settings ]
        (Diff.fields (List.map (diffRow ctx r.currency) r.diff))
    , if r.problem == "" then
        Html.text ""

      else
        Alert.view [ Alert.tone Theme.Warning, Alert.title (t "Kan ikke gjennomføres nå" "Cannot be applied now"), Alert.settings ctx.settings ] r.problem
    , Ui.Leave.approval ctx r
    ]


diffRow : Context -> String -> DiffRow -> { label : String, before : Maybe String, after : Maybe String }
diffRow ctx currency d =
    { label = fieldLabel (Ui.lang ctx) d.field
    , before =
        if d.old == "" && d.kind == "pay" then
            Just (Ui.pick ctx "Skjult for deg" "Hidden from you")

        else
            Just (value ctx currency d.field d.old)
    , after = Just (value ctx currency d.field d.new)
    }


fieldLabel : Locale -> String -> String
fieldLabel lang field =
    case field of
        "title" ->
            Copy.jobTitle lang

        "level" ->
            E.level lang

        "department" ->
            Copy.departmentName lang

        "manager" ->
            Copy.manager lang

        "salaryMinor" ->
            Copy.salary lang

        "bonusPercent" ->
            Copy.bonus lang

        other ->
            Labels.field lang other


{-| A value of a change or of the history as the reader says it. `text` is never shown raw when
it is a code or an amount.
-}
value : Context -> String -> String -> String -> String
value ctx currency field text =
    case field of
        "salary" ->
            value ctx currency "salaryMinor" text

        "status" ->
            Labels.statusLabel (Ui.lang ctx) text

        "jobFamily" ->
            Labels.jobFamily (Ui.lang ctx) text

        "ftePercent" ->
            text ++ " %"

        "salaryMinor" ->
            Maybe.map2 Money.fromMinor (Money.currency currency) (String.toInt text)
                |> Maybe.andThen identity
                |> Maybe.map (Money.toString (Ui.lang ctx))
                |> Maybe.withDefault (String.toInt text |> Maybe.map (\minor -> Format.int (Ui.lang ctx) (minor // 100)) |> Maybe.withDefault text)

        "bonusPercent" ->
            text ++ " %"

        "employmentType" ->
            Labels.employmentLabel (Ui.lang ctx) text

        "workDays" ->
            L.weekdays (Ui.lang ctx) text

        _ ->
            Ui.day ctx text
