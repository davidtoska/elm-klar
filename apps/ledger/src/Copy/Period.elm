module Copy.Period exposing
    ( approve
    , approveText
    , changed
    , checklistTitle
    , closedBanner
    , controllerStep
    , dueOn
    , failingCount
    , flowTitle
    , itemLabel
    , loadFailed
    , notRequested
    , note
    , noteLabel
    , ownRequest
    , passes
    , preparedStep
    , reasonLabel
    , reject
    , rejectText
    , reopen
    , reopenText
    , reopenedNotRequested
    , request
    , requestBlocked
    , requestText
    , retry
    , snapshotTitle
    , totalsAccounts
    , totalsCredit
    , totalsDebit
    , totalsEntries
    , unchanged
    , warningWord
    , workspaceIntro
    )

{-| The text of the close workspace (screen 24), English and Norwegian.
-}

import Api.Period exposing (Item)
import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb locale =
    Locale.pick locale { nb = nb, en = en }


loadFailed : Locale -> String
loadFailed =
    t "The period could not be loaded." "Perioden kunne ikke lastes."


retry : Locale -> String
retry =
    t "Try again" "Prøv igjen"


workspaceIntro : Locale -> String
workspaceIntro =
    t "The checklist, the approval and the totals of one month." "Sjekklisten, godkjenningen og totalene for én måned."


checklistTitle : Locale -> String
checklistTitle =
    t "Close checklist" "Sjekkliste for lukking"


flowTitle : Locale -> String
flowTitle =
    t "Approval" "Godkjenning"


itemLabel : Locale -> Item -> String
itemLabel locale item =
    Locale.pick locale { nb = item.labelNb, en = item.label }


passes : Locale -> String
passes =
    t "OK" "OK"


warningWord : Locale -> String
warningWord =
    t "Warning" "Advarsel"


failingCount : Locale -> Int -> String
failingCount locale n =
    t (String.fromInt n ++ " to fix") (String.fromInt n ++ " å rette") locale


preparedStep : Locale -> String
preparedStep =
    t "Prepared by" "Utarbeidet av"


controllerStep : Locale -> String
controllerStep =
    t "Controller" "Kontrollør"


notRequested : Locale -> String
notRequested =
    t "Close has not been requested. Fix the failing items, then request the close." "Lukking er ikke bedt om. Rett punktene som feiler, og be så om lukking."


closedBanner : Locale -> String -> String -> String
closedBanner locale by at =
    t ("This period is closed and locked. Approved by " ++ by ++ " on " ++ at ++ ".") ("Perioden er lukket og låst. Godkjent av " ++ by ++ " " ++ at ++ ".") locale


dueOn : Locale -> String -> String
dueOn locale day =
    t ("Close due " ++ day) ("Lukking innen " ++ day) locale


snapshotTitle : Locale -> String
snapshotTitle =
    t "Totals at close" "Totaler ved lukking"


totalsDebit : Locale -> String
totalsDebit =
    t "Debit" "Debet"


totalsCredit : Locale -> String
totalsCredit =
    t "Credit" "Kredit"


totalsAccounts : Locale -> String
totalsAccounts =
    t "Accounts with postings" "Kontoer med posteringer"


totalsEntries : Locale -> String
totalsEntries =
    t "Entries" "Bilag"


unchanged : Locale -> String
unchanged =
    t "Totals unchanged since close" "Totalene er uendret siden lukking"


changed : Locale -> String
changed =
    t "The totals differ from those stored at close. Contact an administrator." "Totalene avviker fra dem som ble lagret ved lukking. Kontakt en administrator."


request : Locale -> String
request =
    t "Request close" "Be om lukking"


approve : Locale -> String
approve =
    t "Approve close" "Godkjenn lukking"


reject : Locale -> String
reject =
    t "Reject" "Avvis"


reopen : Locale -> String
reopen =
    t "Reopen period" "Gjenåpne periode"


requestText : Locale -> String
requestText =
    t "A controller or administrator other than you will be asked to approve the close." "En kontrollør eller administrator som ikke er deg, blir bedt om å godkjenne lukkingen."


approveText : Locale -> String
approveText =
    t "Approving locks the period: nothing more can be posted in it." "Godkjenning låser perioden: ingenting mer kan posteres i den."


rejectText : Locale -> String
rejectText =
    t "The period goes back to open and the reason is shown to the requester." "Perioden går tilbake til åpen, og begrunnelsen vises til den som ba om lukking."


reopenText : Locale -> String
reopenText =
    t "Reopening unlocks the period. The reason is written to the audit log." "Gjenåpning låser opp perioden. Begrunnelsen skrives til revisjonsloggen."


reasonLabel : Locale -> String
reasonLabel =
    t "Reason" "Begrunnelse"


{-| The note on a period. The server keeps one text; after a rejection or a reopening it starts
with that word in English, which the reader sees in the own language.
-}
note : Locale -> String -> String
note locale text =
    let
        after prefix =
            String.dropLeft (String.length prefix) text
    in
    if String.startsWith "Rejected: " text then
        t "Rejected: " "Avvist: " locale ++ after "Rejected: "

    else if String.startsWith "Reopened: " text then
        t "Reopened: " "Gjenåpnet: " locale ++ after "Reopened: "

    else
        text


noteLabel : Locale -> String
noteLabel =
    t "Note (optional)" "Merknad (valgfri)"


ownRequest : Locale -> String
ownRequest =
    t "You requested this close, so someone else must approve it." "Du ba om denne lukkingen, så en annen må godkjenne den."


reopenedNotRequested : Locale -> String
reopenedNotRequested =
    t "The period is reopened, so its earlier approval no longer counts. Nobody has asked to close it again yet." "Perioden er gjenåpnet, så den tidligere godkjenningen gjelder ikke lenger. Ingen har bedt om å lukke den på nytt ennå."


requestBlocked : Locale -> String
requestBlocked =
    t "The checklist has something that must be put right first." "Sjekklisten har noe som må rettes først."
