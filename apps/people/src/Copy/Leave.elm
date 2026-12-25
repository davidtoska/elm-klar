module Copy.Leave exposing
    ( amount
    , approverRole
    , carriedOver
    , date
    , dateRange
    , daysUnit
    , flowLabel
    , followUpName
    , halfEndWord
    , halfStartWord
    , kindName
    , leaveTypeName
    , ledgerKind
    , noteWord
    , period
    , periodWord
    , savedWord
    , statusLabel
    , stepLabel
    , trailAction
    , typeLabel
    , typeWord
    , weekdays
    )

{-| The words of the leave screens that more than one of them uses. The server sends the
names of the leave types in both languages; the step labels "Manager" and "HR" arrive in
English and are translated here.
-}

import Api.Leave exposing (LeaveType)
import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


p : String -> String -> Locale -> String
p nb en locale =
    Locale.pick locale { nb = nb, en = en }


daysUnit : Locale -> Int -> String
daysUnit locale centidays =
    if centidays == 100 then
        p "dag" "day" locale

    else
        p "dager" "days" locale


{-| Centidays as "12.5 days" or "12,5 dager".
-}
amount : Locale -> Int -> String
amount locale centidays =
    Format.decimalUpTo locale 2 (toFloat centidays / 100) ++ " " ++ daysUnit locale centidays


{-| A leave type by its code, in the language of the screen.
-}
typeLabel : Locale -> List LeaveType -> String -> String
typeLabel locale types code =
    types
        |> List.filter (\t -> t.code == code)
        |> List.head
        |> Maybe.map (leaveTypeName locale)
        |> Maybe.withDefault code


leaveTypeName : Locale -> LeaveType -> String
leaveTypeName locale t =
    p t.nameNb t.nameEn locale


{-| Without the list of types (the request page): the names the server seeds.
-}
kindName : Locale -> String -> String
kindName locale code =
    case code of
        "vacation" ->
            p "Ferie" "Vacation" locale

        "sick" ->
            p "Sykefravær" "Sick leave" locale

        "care" ->
            p "Omsorgspermisjon" "Care leave" locale

        "parental" ->
            p "Foreldrepermisjon" "Parental leave" locale

        "unpaid" ->
            p "Ulønnet permisjon" "Unpaid leave" locale

        other ->
            other


statusLabel : Locale -> String -> String
statusLabel locale status =
    case status of
        "pending" ->
            p "Venter" "Pending" locale

        "approved" ->
            p "Godkjent" "Approved" locale

        "rejected" ->
            p "Avslått" "Rejected" locale

        "cancelled" ->
            p "Avlyst" "Cancelled" locale

        other ->
            other


{-| The step names arrive in English from the server.
-}
stepLabel : Locale -> String -> String
stepLabel locale label =
    case label of
        "Manager" ->
            p "Leder" "Manager" locale

        "HR" ->
            p "HR" "HR" locale

        "People" ->
            p "Personal" "People" locale

        "Finance" ->
            p "Økonomi" "Finance" locale

        "Payroll" ->
            p "Lønn" "Payroll" locale

        other ->
            other


approverRole : Locale -> { a | override : Bool, escalated : Bool, actingForName : String } -> String
approverRole locale a =
    if a.override then
        p "Avgjort av HR for en godkjenner" "Decided by HR for an approver" locale

    else if a.escalated then
        p "Lagt til fordi trinnet var forsinket" "Added because the step was overdue" locale

    else if a.actingForName /= "" then
        p ("for " ++ a.actingForName) ("for " ++ a.actingForName) locale

    else
        ""


flowLabel : Locale -> String -> String
flowLabel locale flow =
    case flow of
        "approved" ->
            p "Godkjent" "Approved" locale

        "rejected" ->
            p "Avslått" "Rejected" locale

        "cancelled" ->
            p "Trukket tilbake" "Cancelled" locale

        _ ->
            p "Venter på godkjenning" "Waiting for approval" locale


{-| What a row of the ledger is.
-}
ledgerKind : Locale -> String -> String
ledgerKind locale kind =
    case kind of
        "opening" ->
            p "Inngående saldo" "Opening balance" locale

        "grant" ->
            p "Tildelt" "Granted" locale

        "accrual" ->
            p "Opptjent" "Accrued" locale

        "carry_over" ->
            p "Overført" "Carried over" locale

        "taken" ->
            p "Tatt ut" "Taken" locale

        "reversal" ->
            p "Tilbakeført" "Returned" locale

        "expired" ->
            p "Utløpt" "Expired" locale

        "carry_expired" ->
            p "Overførte dager utløpt" "Carried days expired" locale

        "adjustment" ->
            p "Justering" "Adjustment" locale

        other ->
            other


trailAction : Locale -> String -> String
trailAction locale action =
    case action of
        "create" ->
            p "Opprettet" "Created" locale

        "update" ->
            p "Endret" "Changed" locale

        "cancel" ->
            p "Avlyst" "Cancelled" locale

        "return" ->
            p "Tilbake på jobb" "Back at work" locale

        "followup.reopen" ->
            p "Oppfølging åpnet igjen" "Follow-up reopened" locale

        "followup" ->
            p "Oppfølging gjort" "Follow-up done" locale

        "shorten" ->
            p "Forkortet" "Shortened" locale

        "approve" ->
            p "Godkjent" "Approved" locale

        "reject" ->
            p "Avslått" "Rejected" locale

        "revoke" ->
            p "Angret avgjørelse" "Took back a decision" locale

        "comment" ->
            p "Kommentar" "Comment" locale

        other ->
            other


carriedOver : Locale -> String
carriedOver =
    p "Overført" "Carried over"


typeWord : Locale -> String
typeWord =
    p "Type fravær" "Kind of leave"


periodWord : Locale -> String
periodWord =
    p "Periode" "Period"


halfStartWord : Locale -> String
halfStartWord =
    p "Halv dag første dag" "Half day on the first day"


halfEndWord : Locale -> String
halfEndWord =
    p "Halv dag siste dag" "Half day on the last day"


noteWord : Locale -> String
noteWord =
    p "Merknad" "Note"


savedWord : Locale -> String
savedWord =
    p "Søknaden er sendt." "The request is sent."


{-| A date the server sends (`2027-02-08`): in Norwegian "8. februar 2027"; in English the ISO text stays,
which is what a person reads next to the date pickers.
-}
date : Locale -> String -> String
date locale iso =
    case ( locale == Locale.nb, Date.fromIso iso ) of
        ( True, Just d ) ->
            Format.dateLong locale d

        _ ->
            iso


{-| "8. februar 2027 til 12. februar 2027" style text for a period.
-}
dateRange : Locale -> String -> String -> String
dateRange locale from to =
    if from == to then
        date locale from

    else
        date locale from ++ p " til " " to " locale ++ date locale to


{-| The period of a request; an open sick leave has no last day yet.
-}
period : Locale -> { a | startDate : String, endDate : String, open : Bool } -> String
period locale r =
    if r.open then
        p "Fra " "From " locale ++ date locale r.startDate ++ p ", ingen siste dag ennå" ", no last day yet" locale

    else
        dateRange locale r.startDate r.endDate


{-| What a follow-up of a long sick leave is called.
-}
followUpName : Locale -> String -> String
followUpName locale kind =
    if kind == "meeting" then
        p "Dialogmøte" "Dialogue meeting" locale

    else
        p "Oppfølgingsplan" "Follow-up plan" locale


{-| ISO weekdays "12345" as "Monday to Friday"; other patterns as a list.
-}
weekdays : Locale -> String -> String
weekdays locale pattern =
    let
        names =
            [ ( '1', p "mandag" "Monday" locale )
            , ( '2', p "tirsdag" "Tuesday" locale )
            , ( '3', p "onsdag" "Wednesday" locale )
            , ( '4', p "torsdag" "Thursday" locale )
            , ( '5', p "fredag" "Friday" locale )
            , ( '6', p "lørdag" "Saturday" locale )
            , ( '7', p "søndag" "Sunday" locale )
            ]

        days =
            String.toList pattern |> List.filterMap (\c -> List.filter (\( d, _ ) -> d == c) names |> List.head |> Maybe.map Tuple.second)
    in
    case ( List.head days, List.reverse days |> List.head ) of
        ( Just first, Just last ) ->
            if List.length days > 2 && String.length pattern == List.length days && isRun pattern then
                first ++ p " til " " to " locale ++ last

            else
                String.join ", " days

        _ ->
            ""


isRun : String -> Bool
isRun pattern =
    let
        digits =
            String.toList pattern |> List.filterMap (\c -> String.fromChar c |> String.toInt)
    in
    case digits of
        first :: _ ->
            digits == List.range first (first + List.length digits - 1)

        [] ->
            False
