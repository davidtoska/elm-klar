module Ui.Checklist exposing (Question, exitLabel, kindLabel, ownerLabel, question, stageOf, taskTitle)

{-| Texts the two checklist screens and the record share.
-}

import Api.Checklist exposing (Detail, RunRow, Task)
import Context exposing (Context)
import Klar.Theme as Theme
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


{-| An outcome of a decision. The server knows it by its English name.
-}
exitLabel : Context -> String -> String
exitLabel ctx label =
    case label of
        "Confirmed" ->
            Ui.pick ctx "Bekreftet" "Confirmed"

        "Extended" ->
            Ui.pick ctx "Forlenget" "Extended"

        "Ended" ->
            Ui.pick ctx "Avsluttet" "Ended"

        other ->
            other


{-| What is asked before the outcome of a decision is saved.
-}
type alias Question =
    { title : String, confirm : String, tone : Theme.Tone, consequences : List String }


{-| The question names the outcome and the person. What follows is read from the way out of the
decision: to the end of the checklist, or back to a stage.
-}
question : Context -> Detail -> String -> Question
question ctx detail label =
    let
        t =
            Ui.pick ctx

        name =
            detail.employeeName

        target =
            detail.definition.edges
                |> List.filter (\e -> e.from == detail.activeNode && e.label == label)
                |> List.head
                |> Maybe.andThen (\e -> detail.definition.nodes |> List.filter (\n -> n.id == e.to) |> List.head)

        follows =
            case target of
                Just node ->
                    if node.kind == "output" then
                        [ t "Sjekklisten blir fullført." "The checklist is completed." ]

                    else
                        [ t ("Oppgavene i «" ++ node.titleNb ++ "» kommer på nytt, med nye frister regnet fra i dag.") ("The tasks of \"" ++ node.titleEn ++ "\" come again, with new due dates counted from today.") ]

                Nothing ->
                    []

        final =
            t "Utfallet kan ikke endres etterpå." "The outcome cannot be changed afterwards."
    in
    case label of
        "Confirmed" ->
            { title = t ("Bekrefte prøvetiden til " ++ name ++ "?") ("Confirm the probation of " ++ name ++ "?")
            , confirm = t "Bekreft prøvetiden" "Confirm the probation"
            , tone = Theme.Warning
            , consequences = follows ++ [ final ]
            }

        "Extended" ->
            { title = t ("Forlenge prøvetiden til " ++ name ++ "?") ("Extend the probation of " ++ name ++ "?")
            , confirm = t "Forleng prøvetiden" "Extend the probation"
            , tone = Theme.Warning
            , consequences = follows ++ [ final ]
            }

        "Ended" ->
            { title = t ("Avslutte prøvetiden til " ++ name ++ "?") ("End the probation of " ++ name ++ "?")
            , confirm = t "Avslutt prøvetiden" "End the probation"
            , tone = Theme.Danger
            , consequences = follows ++ [ t "Selve ansettelsen avsluttes ikke av dette. Det gjør HR på den ansattes side." "This does not end the employment itself. HR does that on the page of the employee.", final ]
            }

        _ ->
            { title = exitLabel ctx label ++ ": " ++ name ++ "?"
            , confirm = exitLabel ctx label
            , tone = Theme.Warning
            , consequences = follows ++ [ final ]
            }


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
