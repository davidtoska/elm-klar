module Ui.Leave exposing (approval, card, dayOfYear, facts, questionNote, statusBadge)

{-| What the leave screens share: the card of one leave type's balance (My time off and
the Time off tab of a record) and the badge of a request's status, and the request itself as the Inbox and the request page
show it: its facts and its approval flow.
-}

import Api.Leave exposing (Approver, Card, LeaveType, Request, Step)
import Context exposing (Context)
import Copy.Leave as C
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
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
                        ++ [ DescriptionList.text (Ui.pick ctx "Ført" "In the ledger") (days c.balanceC) ]
                    )
                ]
            ]

         else
            [ Layout.stack [ Layout.gap 2 ]
                [ Stat.view [ Stat.label (Ui.pick ctx "Siste 12 måneder" "Last 12 months"), Stat.value (days c.daysC), Stat.settings ctx.settings ]
                , Text.muted (Ui.count ctx c.spells ( "periode", "perioder" ) ( "spell", "spells" ))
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


{-| A day of every year as the policies write it ("03-31"): 31. mars.
-}
dayOfYear : Context -> String -> String
dayOfYear ctx monthDay =
    Date.fromIso ("2024-" ++ monthDay)
        |> Maybe.map (Format.dateLong (Ui.lang ctx) >> String.split " " >> List.take 2 >> String.join " ")
        |> Maybe.withDefault monthDay


expiry : Context -> Card -> String
expiry ctx c =
    if c.carriedC > 0 && c.carryExpiry /= "" then
        " (" ++ Ui.pick ctx "utløper " "expires " ++ dayOfYear ctx c.carryExpiry ++ ")"

    else
        ""


{-| The facts of a request: person, department, type, period (with half days), days, reason
and, once it is decided, the status, who decided and why. A missing certificate is an
alert under them. The Inbox and the request page both draw this.
-}
facts : Context -> Request -> Html msg
facts ctx r =
    let
        lang =
            Ui.lang ctx

        item label value =
            if value == "" then
                []

            else
                [ DescriptionList.text label value ]
    in
    Layout.stack [ Layout.gap 3 ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
            (item (Ui.pick ctx "Person" "Person") r.employeeName
                ++ item (Ui.pick ctx "Avdeling" "Department") r.departmentName
                ++ item (Ui.pick ctx "Type" "Type") (C.kindName lang r.code)
                ++ item (Ui.pick ctx "Periode" "Period") (C.period lang r ++ halves ctx r)
                ++ item (Ui.pick ctx "Dager" "Days") (C.amount lang r.amountC)
                ++ item (Ui.pick ctx "Sykmeldingsgrad" "Sick leave grade")
                    (if r.gradePercent == 100 then
                        ""

                     else
                        String.fromInt r.gradePercent ++ " %"
                    )
                ++ item (Ui.pick ctx "Registrert av" "Registered by") r.registeredByName
                ++ item (Ui.pick ctx "Begrunnelse" "Reason") r.reason
                ++ item (Ui.pick ctx "Status" "Status") (C.statusLabel lang r.status)
                ++ item (Ui.pick ctx "Avgjort av" "Decided by") r.decidedByName
                ++ item (Ui.pick ctx "Kommentar til avgjørelsen" "Comment on the decision") r.decisionComment
            )
        , if r.needsCertificate then
            Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (Ui.pick ctx "Mangler sykmelding." "A medical certificate is missing.")

          else
            Html.text ""
        ]


{-| The line that says a question was asked and the request still waits.
-}
questionNote : Context -> Html msg
questionNote ctx =
    Text.muted (Ui.pick ctx "Et spørsmål er stilt. Søknaden venter fortsatt." "A question has been asked. The request is still pending.")


halves : Context -> Request -> String
halves ctx r =
    case ( r.halfStart, r.halfEnd ) of
        ( True, True ) ->
            " (" ++ Ui.pick ctx "halv dag først og sist" "half days at both ends" ++ ")"

        ( True, False ) ->
            " (" ++ Ui.pick ctx "halv første dag" "half first day" ++ ")"

        ( False, True ) ->
            " (" ++ Ui.pick ctx "halv siste dag" "half last day" ++ ")"

        _ ->
            ""


{-| The approval flow of a request: its steps with their approvers (a deputy, an escalated
or an overriding approver says so), where the flow stands, and a line for each approver
who acts for someone or was added. An override settles its step as `ApprovalFlow.overriddenBy`.
-}
approval : Context -> { a | steps : List Step, flow : String } -> Html msg
approval ctx d =
    if d.flow == "cancelled" then
        Text.paragraph (Ui.pick ctx "Søknaden er trukket tilbake. Ingen skal ta stilling til den." "The request is cancelled. Nobody has to decide on it.")

    else
        Layout.stack [ Layout.gap 3 ]
            [ ApprovalFlow.view (personOf d.steps)
                [ ApprovalFlow.id "leave-flow"
                , ApprovalFlow.viewer (Just ctx.user.employeeId)
                , ApprovalFlow.ariaLabel (Ui.pick ctx "Godkjenningstrinn" "Approval steps")
                , ApprovalFlow.settings ctx.settings
                ]
                (ApprovalFlow.flow (List.filterMap (stepOf ctx) d.steps))
            , Text.muted (C.flowLabel (Ui.lang ctx) d.flow)
            , case List.concatMap (approverNotes ctx) d.steps of
                [] ->
                    Html.text ""

                notes ->
                    DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ] notes
            ]


personOf : List Step -> Int -> Avatar.Entry
personOf steps id =
    Avatar.entry (Dict.get id (names steps) |> Maybe.withDefault "?")


names : List Step -> Dict Int String
names steps =
    steps |> List.concatMap .approvers |> List.map (\a -> ( a.employeeId, a.name )) |> Dict.fromList


{-| One server step as a flow step. The rows of an override are not approvers of the step:
the last one settles it with `overriddenBy`. A step that only has override rows shows them
as its approvers, because a step needs one.
-}
stepOf : Context -> Step -> Maybe (ApprovalFlow.Step Int)
stepOf ctx s =
    let
        ( overrides, regular ) =
            List.partition .override s.approvers

        named =
            if List.isEmpty regular then
                overrides

            else
                regular

        settle step =
            case ( regular, List.reverse overrides ) of
                ( _ :: _, last :: _ ) ->
                    ApprovalFlow.overriddenBy last.employeeId (decision last) step

                _ ->
                    step
    in
    case List.map (\a -> ApprovalFlow.approver a.employeeId (decision a)) named of
        first :: rest ->
            ApprovalFlow.step (C.stepLabel (Ui.lang ctx) s.label)
                (if s.quorum == "all" then
                    ApprovalFlow.all

                 else
                    ApprovalFlow.any
                )
                first
                rest
                |> settle
                |> dueOn s.due
                |> Just

        [] ->
            Nothing


{-| The day a step is due, as the server writes it; "" is a step with no deadline.
-}
dueOn : String -> ApprovalFlow.Step Int -> ApprovalFlow.Step Int
dueOn due step =
    case Date.fromIso due of
        Just day ->
            ApprovalFlow.withDueDate day step

        Nothing ->
            step


decision : Approver -> ApprovalFlow.Decision
decision a =
    case a.decision of
        "approved" ->
            ApprovalFlow.approved { at = a.decidedAt, comment = nonEmpty a.comment }

        "rejected" ->
            ApprovalFlow.rejected { at = a.decidedAt, comment = nonEmpty a.comment }

        _ ->
            ApprovalFlow.pending


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.trim text == "" then
        Nothing

    else
        Just text


{-| Lines under the flow: who acts for whom, who was added, who decided as HR, and a
step nobody is named for.
-}
approverNotes : Context -> Step -> List (DescriptionList.Item msg)
approverNotes ctx s =
    let
        lang =
            Ui.lang ctx

        label =
            C.stepLabel lang s.label

        note a =
            case C.approverRole lang a of
                "" ->
                    []

                text ->
                    [ DescriptionList.text label (a.name ++ ", " ++ text) ]
    in
    List.concatMap note s.approvers
        ++ (if List.isEmpty s.approvers then
                [ DescriptionList.text label (Ui.pick ctx "ingen navngitt godkjenner, HR kan avgjøre." "no named approver, HR may decide.") ]

            else
                []
           )
