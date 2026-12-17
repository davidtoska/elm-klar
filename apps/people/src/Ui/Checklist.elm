module Ui.Checklist exposing (kindLabel, ownerLabel, stageOf, taskTitle)

{-| Texts the two checklist screens and the record share.
-}

import Api.Checklist exposing (RunRow, Task)
import Context exposing (Context)
import Ui


ownerLabel : Context -> String -> String
ownerLabel ctx owner =
    case owner of
        "hr" ->
            Ui.pick ctx "HR" "HR"

        "it" ->
            Ui.pick ctx "IT" "IT"

        "manager" ->
            Ui.pick ctx "Leder" "Manager"

        "employee" ->
            Ui.pick ctx "Den ansatte" "The employee"

        "payroll" ->
            Ui.pick ctx "Lønn" "Payroll"

        other ->
            other


kindLabel : Context -> String -> String
kindLabel ctx kind =
    if kind == "offboarding" then
        Ui.pick ctx "Avslutning" "Offboarding"

    else
        Ui.pick ctx "Opplæring" "Onboarding"


stageOf : Context -> RunRow -> String
stageOf ctx row =
    if row.status == "done" then
        Ui.pick ctx "Ferdig" "Done"

    else if row.status == "cancelled" then
        Ui.pick ctx "Avbrutt" "Cancelled"

    else
        Ui.pick ctx row.stageNb row.stageEn


taskTitle : Context -> Task -> String
taskTitle ctx task =
    Ui.pick ctx task.titleNb task.titleEn
