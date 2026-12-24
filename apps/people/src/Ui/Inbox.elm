module Ui.Inbox exposing (facts, isDecision, meta, route, summary, title)

{-| How each kind of Inbox line is shown: its title and summary in the queue, its facts in
the detail pane, and where "Open" goes.
-}

import Api.Inbox exposing (Item, Kind(..))
import Api.Leave as Leave
import Context exposing (Context)
import Copy.Leave as C
import Html exposing (Html)
import Klar.DescriptionList as DescriptionList
import Klar.Text as Text
import Route exposing (Route)
import Ui
import Ui.Change
import Ui.Leave
import Ui.Round


{-| Whether the line is approved or rejected; a follow-up is only marked as done.
-}
isDecision : Item -> Bool
isDecision item =
    case item.kind of
        FollowUp _ ->
            False

        _ ->
            True


title : Context -> Item -> String
title ctx item =
    let
        lang =
            Ui.lang ctx
    in
    case item.kind of
        LeaveRequest i ->
            i.request.employeeName ++ ": " ++ C.kindName lang i.request.code

        FollowUp f ->
            f.employeeName ++ ": " ++ C.followUpName lang f.kind

        Change r ->
            r.employeeName ++ ": " ++ Ui.Change.title ctx r

        Merit r ->
            r.name


meta : Context -> Item -> String
meta ctx item =
    case item.kind of
        LeaveRequest i ->
            C.amount (Ui.lang ctx) i.request.amountC

        FollowUp f ->
            Ui.pick ctx "Dag " "Day " ++ String.fromInt f.day

        Change r ->
            Ui.pick ctx "Fra " "From " ++ r.requestedByName

        Merit r ->
            String.fromInt r.changed ++ Ui.pick ctx " med ny lønn" " with a new salary"


summary : Context -> Item -> String
summary ctx item =
    case item.kind of
        LeaveRequest i ->
            (if i.questionAsked then
                Ui.pick ctx "Spørsmål stilt. " "Question asked. "

             else
                ""
            )
                ++ C.period (Ui.lang ctx) i.request

        FollowUp f ->
            Ui.pick ctx "Frist " "Due " ++ C.date (Ui.lang ctx) f.dueDay

        Change r ->
            Ui.Change.summary ctx r

        Merit r ->
            Ui.pick ctx "Lønnsoppgjør, gjelder fra " "Pay round, effective from " ++ C.date (Ui.lang ctx) r.effectiveDate


route : Item -> Route
route item =
    case item.kind of
        LeaveRequest _ ->
            Route.LeaveRequest item.id

        FollowUp f ->
            Route.LeaveRequest f.requestId

        Change r ->
            Route.Employee r.employeeId

        Merit r ->
            Route.PayRound (Just r.id)


facts : Context -> Item -> List (Html msg)
facts ctx item =
    case item.kind of
        LeaveRequest i ->
            [ Ui.Leave.facts ctx i.request
            , if i.questionAsked then
                Ui.Leave.questionNote ctx

              else
                Html.text ""
            , Ui.Leave.approval ctx i
            ]

        FollowUp f ->
            followUpFacts ctx f

        Change r ->
            Ui.Change.facts ctx r

        Merit r ->
            Ui.Round.facts ctx r


followUpFacts : Context -> Leave.FollowUp -> List (Html msg)
followUpFacts ctx f =
    let
        lang =
            Ui.lang ctx

        t =
            Ui.pick ctx
    in
    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
        [ DescriptionList.text (t "Person" "Person") f.employeeName
        , DescriptionList.text (t "Borte siden" "Away since") (C.date lang f.startDate ++ " (" ++ t "dag " "day " ++ String.fromInt f.day ++ ")")
        , DescriptionList.text (t "Oppgave" "Task") (C.followUpName lang f.kind)
        , DescriptionList.text (t "Frist" "Due") (C.date lang f.dueDay)
        ]
    , Text.paragraph
        (if f.kind == "meeting" then
            t "Hold et dialogmøte med den sykmeldte innen sju uker, og bli enige om veien videre." "Hold a meeting with the person within seven weeks and agree on the way back."

         else
            t "Lag en oppfølgingsplan sammen med den sykmeldte innen fire uker: hva kan gjøres på jobb, og hva trengs av tilrettelegging?" "Make a follow-up plan with the person within four weeks: which work is possible, and what needs to be adapted?"
        )
    ]
