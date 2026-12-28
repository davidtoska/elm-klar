module Copy.Reconcile exposing
    ( accept
    , acceptExactButton
    , acceptExactMessage
    , acceptExactTitle
    , accepted
    , acceptedBatch
    , alreadyMatched
    , amountColumn
    , backToList
    , badge
    , billCaption
    , cannotDo
    , confirmLabel
    , dateLabel
    , detailHeading
    , groupName
    , ignore
    , ignored
    , introText
    , keysHelp
    , linesLabel
    , loadMore
    , matched
    , matchedBy
    , matchesHeading
    , noLines
    , noSelection
    , noSuggestion
    , noSuggestionText
    , noneAccepted
    , noneAcceptedText
    , nothingToUndo
    , open
    , overpayment
    , partPayment
    , postsBill
    , postsEntry
    , postsLink
    , postsPayment
    , progressLabel
    , progressText
    , reconcile
    , reconcileLink
    , restore
    , scoreText
    , shortcutAccept
    , shortcutIgnore
    , shortcutNext
    , shortcutOther
    , shortcutPrevious
    , shortcutUndo
    , statusLabel
    , suggestionsHeading
    , toastBatchUndone
    , toastIgnored
    , toastMatched
    , toastRestored
    , toastUndone
    , undo
    , undoBatch
    , unmatch
    , unmatchedNothing
    )

{-| The texts of the reconciliation workbench (screen 17).
-}

import Klar.Locale as Locale exposing (Locale)


dateLabel : Locale -> String
dateLabel locale =
    Locale.pick locale { nb = "Dato", en = "Date" }


reconcile : Locale -> String
reconcile locale =
    Locale.pick locale { nb = "Avstemming", en = "Reconciliation" }


reconcileLink : Locale -> String
reconcileLink locale =
    Locale.pick locale { nb = "Avstem", en = "Reconcile" }


introText : Locale -> String -> String
introText locale name =
    -- the name is empty until the account is loaded
    Locale.pick locale
        (if name == "" then
            { nb = "Linjene på kontoutskriften, med forslag til hva de gjør opp."
            , en = "The statement lines, with suggestions for what they settle."
            }

         else
            { nb = "Linjene på kontoutskriften for " ++ name ++ ", med forslag til hva de gjør opp."
            , en = "The statement lines of " ++ name ++ ", with suggestions for what they settle."
            }
        )


groupName : Locale -> String
groupName locale =
    Locale.pick locale { nb = "Avstemming", en = "Reconciliation" }


linesLabel : Locale -> String
linesLabel locale =
    Locale.pick locale { nb = "Bankhendelser", en = "Bank lines" }


amountColumn : Locale -> String
amountColumn locale =
    Locale.pick locale { nb = "Beløp", en = "Amount" }


open : Locale -> String
open locale =
    Locale.pick locale { nb = "Åpne", en = "Open" }


matched : Locale -> String
matched locale =
    Locale.pick locale { nb = "Avstemt", en = "Matched" }


ignored : Locale -> String
ignored locale =
    Locale.pick locale { nb = "Ignorert", en = "Ignored" }


statusLabel : Locale -> String
statusLabel locale =
    Locale.pick locale { nb = "Vis linjer", en = "Show lines" }


badge : Locale -> String -> Int -> String
badge locale kind count =
    case kind of
        "kid" ->
            "KID"

        "number" ->
            Locale.pick locale { nb = "Fakturanr.", en = "Invoice no." }

        "invoices" ->
            Locale.pick locale { nb = String.fromInt count ++ " fakturaer", en = String.fromInt count ++ " invoices" }

        "name" ->
            Locale.pick locale { nb = "Navn", en = "Name" }

        "ledger" ->
            Locale.pick locale { nb = "I regnskapet", en = "In ledger" }

        "bill" ->
            Locale.pick locale { nb = "Regning", en = "Bill" }

        "vat" ->
            Locale.pick locale { nb = "Mva-oppgjør", en = "VAT payment" }

        "rule" ->
            Locale.pick locale { nb = "Regel", en = "Rule" }

        _ ->
            Locale.pick locale { nb = "Ingen treff", en = "No match" }


billCaption : Locale -> String -> String -> String
billCaption locale ref due =
    Locale.pick locale { nb = "Faktura " ++ ref ++ ", forfaller " ++ due, en = "Invoice " ++ ref ++ ", due " ++ due }


postsBill : Locale -> String
postsBill locale =
    Locale.pick locale { nb = "Betaler regningen: debet leverandørgjeld, kredit bankkontoen", en = "Pays the bill: debit accounts payable, credit the bank account" }


progressLabel : Locale -> String
progressLabel locale =
    Locale.pick locale { nb = "Avstemt", en = "Reconciled" }


progressText : Locale -> Int -> Int -> String
progressText locale done total =
    Locale.pick locale
        { nb = String.fromInt done ++ " av " ++ String.fromInt total ++ " linjer avstemt"
        , en = String.fromInt done ++ " of " ++ String.fromInt total ++ " lines reconciled"
        }


acceptExactButton : Locale -> Int -> String -> String
acceptExactButton locale count sum =
    Locale.pick locale
        { nb = "Godta " ++ String.fromInt count ++ " eksakte treff (" ++ sum ++ ")"
        , en =
            if count == 1 then
                "Accept 1 exact match (" ++ sum ++ ")"

            else
                "Accept " ++ String.fromInt count ++ " exact matches (" ++ sum ++ ")"
        }


acceptExactTitle : Locale -> String
acceptExactTitle locale =
    Locale.pick locale { nb = "Godta eksakte treff", en = "Accept exact matches" }


acceptExactMessage : Locale -> Int -> String -> String
acceptExactMessage locale count sum =
    Locale.pick locale
        (if count == 1 then
            { nb = "1 linje med KID og nøyaktig utestående beløp blir en betaling på fakturaen: " ++ sum ++ ". Du kan angre."
            , en = "1 line whose KID and amount equal what an invoice still owes becomes a payment on that invoice: " ++ sum ++ ". You can undo it."
            }

         else
            { nb = String.fromInt count ++ " linjer med KID og nøyaktig utestående beløp blir betalinger på fakturaene, til sammen " ++ sum ++ ". Du kan angre hele gruppen."
            , en = String.fromInt count ++ " lines whose KID and amount equal what an invoice still owes become payments on those invoices, " ++ sum ++ " in all. You can undo the whole group."
            }
        )


confirmLabel : Locale -> String
confirmLabel locale =
    Locale.pick locale { nb = "Godta", en = "Accept" }


accepted : Locale -> Int -> String -> String
accepted locale count sum =
    Locale.pick locale
        (if count == 1 then
            { nb = "1 linje avstemt (" ++ sum ++ ").", en = "1 line matched (" ++ sum ++ ")." }

         else
            { nb = String.fromInt count ++ " linjer avstemt (" ++ sum ++ ")."
            , en = String.fromInt count ++ " lines matched (" ++ sum ++ ")."
            }
        )


acceptedBatch : Locale -> String
acceptedBatch locale =
    Locale.pick locale { nb = "Eksakte treff godtatt", en = "Exact matches accepted" }


noneAccepted : Locale -> String
noneAccepted locale =
    Locale.pick locale { nb = "Ingen eksakte treff igjen", en = "No exact match is left" }


noneAcceptedText : Locale -> String
noneAcceptedText locale =
    Locale.pick locale { nb = "De kan være godtatt allerede. Linjene er hentet på nytt.", en = "They may have been accepted already. The lines have been read again." }


undo : Locale -> String
undo locale =
    Locale.pick locale { nb = "Angre", en = "Undo" }


undoBatch : Locale -> String
undoBatch locale =
    Locale.pick locale { nb = "Angre alle", en = "Undo all" }


toastMatched : Locale -> String
toastMatched locale =
    Locale.pick locale { nb = "Linjen er avstemt", en = "Line matched" }


toastIgnored : Locale -> String
toastIgnored locale =
    Locale.pick locale { nb = "Linjen er ignorert", en = "Line ignored" }


toastRestored : Locale -> String
toastRestored locale =
    Locale.pick locale { nb = "Linjen er åpen igjen.", en = "The line is open again." }


nothingToUndo : Locale -> String
nothingToUndo locale =
    Locale.pick locale { nb = "Det er ingenting å angre her.", en = "There is nothing to undo here." }


backToList : Locale -> String
backToList locale =
    Locale.pick locale { nb = "Til linjene", en = "Back to the lines" }


toastUndone : Locale -> String
toastUndone locale =
    Locale.pick locale { nb = "Avstemmingen er angret. Linjen er åpen igjen.", en = "The match is undone. The line is open again." }


toastBatchUndone : Locale -> Int -> String
toastBatchUndone locale count =
    Locale.pick locale
        (if count == 1 then
            { nb = "1 linje er åpen igjen.", en = "1 line is open again." }

         else
            { nb = String.fromInt count ++ " linjer er åpne igjen."
            , en = String.fromInt count ++ " lines are open again."
            }
        )


alreadyMatched : Locale -> String -> String
alreadyMatched locale message =
    Locale.pick locale { nb = message, en = message }


noLines : Locale -> String -> String
noLines locale status =
    case status of
        "matched" ->
            Locale.pick locale { nb = "Ingen avstemte linjer ennå.", en = "No matched lines yet." }

        "ignored" ->
            Locale.pick locale { nb = "Ingen ignorerte linjer.", en = "No ignored lines." }

        _ ->
            Locale.pick locale { nb = "Alt er avstemt. Ingen åpne linjer.", en = "Everything is reconciled. No open lines." }


loadMore : Locale -> String
loadMore locale =
    Locale.pick locale { nb = "Vis flere", en = "Load more" }


noSelection : Locale -> String
noSelection locale =
    Locale.pick locale { nb = "Velg en linje i listen for å se forslagene.", en = "Choose a line in the list to see its suggestions." }


detailHeading : Locale -> String
detailHeading locale =
    Locale.pick locale { nb = "Linje", en = "Line" }


suggestionsHeading : Locale -> String
suggestionsHeading locale =
    Locale.pick locale { nb = "Forslag", en = "Suggestions" }


noSuggestion : Locale -> String
noSuggestion locale =
    Locale.pick locale { nb = "Ingen forslag", en = "No suggestions" }


{-| What to do with a line without a suggestion, for those who may do something with it.
-}
noSuggestionText : Locale -> Bool -> String
noSuggestionText locale canWrite =
    Locale.pick locale
        (if canWrite then
            { nb = "Ingen faktura eller bokføring passer til linjen. Du kan føre den på en konto, eller ignorere den."
            , en = "No invoice or ledger entry fits this line. You can create an entry for it, or ignore it."
            }

         else
            { nb = "Ingen faktura eller bokføring passer til linjen."
            , en = "No invoice or ledger entry fits this line."
            }
        )


scoreText : Locale -> Int -> String
scoreText locale score =
    Locale.pick locale { nb = "Treff " ++ String.fromInt score, en = "Score " ++ String.fromInt score }


postsPayment : Locale -> String -> String
postsPayment locale bank =
    Locale.pick locale
        { nb = "Bokfører innbetaling: debet " ++ bank ++ ", kredit kundefordringer."
        , en = "Posts a payment: debit " ++ bank ++ ", credit receivables."
        }


postsLink : Locale -> String
postsLink locale =
    Locale.pick locale
        { nb = "Bokfører ingenting: linjen kobles til bokføringen som allerede finnes."
        , en = "Posts nothing: the line is linked to the entry that is already in the ledger."
        }


postsEntry : Locale -> String -> String
postsEntry locale number =
    Locale.pick locale { nb = "Bilag " ++ number, en = "Entry " ++ number }


partPayment : Locale -> String -> String
partPayment locale diff =
    Locale.pick locale
        { nb = "Delbetaling: " ++ diff ++ " gjenstår på fakturaen."
        , en = "Part payment: " ++ diff ++ " is still owed on the invoice."
        }


overpayment : Locale -> String -> String
overpayment locale diff =
    Locale.pick locale
        { nb = "Innbetalingen er " ++ diff ++ " høyere enn utestående. Den kan ikke godtas som den er."
        , en = "The payment is " ++ diff ++ " more than what is owed. It cannot be accepted as it stands."
        }


accept : Locale -> Int -> String
accept locale n =
    Locale.pick locale { nb = "Godta forslag " ++ String.fromInt n, en = "Accept suggestion " ++ String.fromInt n }


ignore : Locale -> String
ignore locale =
    Locale.pick locale { nb = "Ignorer", en = "Ignore" }


restore : Locale -> String
restore locale =
    Locale.pick locale { nb = "Gjenopprett", en = "Restore" }


unmatch : Locale -> String
unmatch locale =
    Locale.pick locale { nb = "Angre avstemming", en = "Unmatch" }


matchesHeading : Locale -> String
matchesHeading locale =
    Locale.pick locale { nb = "Avstemt mot", en = "Matched to" }


matchedBy : Locale -> String -> String
matchedBy locale name =
    Locale.pick locale { nb = "Av " ++ name, en = "By " ++ name }


unmatchedNothing : Locale -> String
unmatchedNothing locale =
    Locale.pick locale { nb = "Denne linjen er ignorert og kan gjenopprettes.", en = "This line is ignored and can be restored." }


cannotDo : Locale -> String
cannotDo locale =
    Locale.pick locale { nb = "Dette gikk ikke", en = "That did not work" }


{-| The keys that do something for this person: a role that only reads can move.
-}
keysHelp : Locale -> Bool -> String
keysHelp locale mayWrite =
    if mayWrite then
        Locale.pick locale
            { nb = "Taster: j og k flytter, m godtar det første forslaget, 1-5 et annet, i ignorerer, u angrer det siste du gjorde."
            , en = "Keys: j and k move, m accepts the first suggestion, 1-5 another, i ignores, u undoes the last thing you did."
            }

    else
        Locale.pick locale { nb = "Taster: j og k flytter.", en = "Keys: j and k move." }


shortcutNext : Locale -> String
shortcutNext locale =
    Locale.pick locale { nb = "Neste linje", en = "Next line" }


shortcutPrevious : Locale -> String
shortcutPrevious locale =
    Locale.pick locale { nb = "Forrige linje", en = "Previous line" }


shortcutAccept : Locale -> String
shortcutAccept locale =
    Locale.pick locale { nb = "Godta øverste forslag", en = "Accept the top suggestion" }


shortcutOther : Locale -> String
shortcutOther locale =
    Locale.pick locale { nb = "Godta forslag 1-5", en = "Accept suggestion 1-5" }


shortcutIgnore : Locale -> String
shortcutIgnore locale =
    Locale.pick locale { nb = "Ignorer linjen", en = "Ignore the line" }


shortcutUndo : Locale -> String
shortcutUndo locale =
    Locale.pick locale { nb = "Angre det siste du gjorde", en = "Undo the last thing you did" }
