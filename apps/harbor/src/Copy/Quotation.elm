module Copy.Quotation exposing
    ( addProduct
    , allQuotations
    , changedTo
    , conflictText
    , conflictTitle
    , declinedBy
    , discardChanges
    , discardMine
    , discount
    , keptTheirs
    , lineOf
    , lostReason
    , margin
    , marginPercent
    , newQuotation
    , noQuotations
    , percent
    , preparer
    , priceSource
    , priceSourceOf
    , printQuotation
    , problemLine
    , quantity
    , quickName
    , quotationCustomer
    , quotationList
    , quotationsIntro
    , readOnly
    , reapply
    , replaced
    , returnsToDraft
    , returnsToDraftTitle
    , save
    , saveAgain
    , saveAndRequestReview
    , saveAndReturn
    , searchProducts
    , searchQuotations
    , source
    , theyChangedIt
    , theyRemoved
    , unitPrice
    , unsaved
    , unsavedReason
    , validUntil
    , validUntilColumn
    , vatAt
    , wanted
    )

{-| Texts of the quotation workspace and its line part (H13).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


quotationsIntro : Locale -> String
quotationsIntro locale =
    pick locale "The offer pipeline: drafts, reviews, sent offers and what was lost." "Tilbudsløpet: utkast, kontroller, sendte tilbud og det som gikk tapt."


quotationList : Locale -> String
quotationList locale =
    pick locale "Quotation list" "Tilbudsliste"


quotationCustomer : Locale -> String
quotationCustomer locale =
    pick locale "Quotation" "Tilbud"


searchQuotations : Locale -> String
searchQuotations locale =
    pick locale "Search quotations" "Søk i tilbud"


noQuotations : Locale -> String
noQuotations locale =
    pick locale "No quotations match" "Ingen tilbud passer"


allQuotations : Locale -> String
allQuotations locale =
    pick locale "All" "Alle"


validUntilColumn : Locale -> String
validUntilColumn locale =
    pick locale "Valid until" "Gyldig til"


preparer : Locale -> String
preparer locale =
    pick locale "Preparer" "Utarbeidet av"


quickName : Locale -> String -> String
quickName locale quick =
    case quick of
        "mine-draft" ->
            pick locale "Mine, in draft" "Mine utkast"

        "review" ->
            pick locale "Waiting for approval" "Venter på godkjenning"

        "expiring" ->
            pick locale "Expiring this week" "Utløper denne uken"

        _ ->
            pick locale "Lost" "Tapt"


save : Locale -> String
save locale =
    pick locale "Save" "Lagre"


saveAndReturn : Locale -> String
saveAndReturn locale =
    pick locale "Save and return to draft" "Lagre og sett tilbake til utkast"


returnsToDraftTitle : Locale -> String
returnsToDraftTitle locale =
    pick locale "Saving returns this quotation to draft" "Lagring setter tilbudet tilbake til utkast"


{-| What a saved change costs a quotation that waits for its review, and one that is approved.
-}
returnsToDraft : Locale -> String -> String
returnsToDraft locale status =
    if status == "in review" then
        pick locale "It waits for its review. A change to the lines or the header takes it out of the queue, and you must request the review again." "Det venter på kontroll. En endring i linjene eller hodet tar det ut av køen, og du må be om kontroll på nytt."

    else
        pick locale "It has been reviewed. A change to the lines or the header drops the approval, and it must be reviewed again before it is sent." "Det er kontrollert. En endring i linjene eller hodet fjerner godkjenningen, og det må kontrolleres på nytt før det sendes."


readOnly : Locale -> String -> String
readOnly locale state =
    pick locale ("This revision is " ++ state ++ " and cannot change. Use \"New revision\" to change the offer.") ("Denne revisjonen er " ++ state ++ " og kan ikke endres. Bruk «Ny revisjon» for å endre tilbudet.")


{-| Over the customer's reason for a refused offer; the name is empty for an old one.
-}
declinedBy : Locale -> String -> String -> String
declinedBy locale name reason =
    pick locale "Declined" "Avslått"
        ++ (if name == "" then
                ""

            else
                pick locale " by " " av " ++ name
           )
        ++ ": "
        ++ String.toLower reason


validUntil : Locale -> String -> String
validUntil locale date =
    pick locale ("Valid until " ++ date) ("Gyldig til " ++ date)


quantity : Locale -> String
quantity locale =
    pick locale "Quantity" "Antall"


unitPrice : Locale -> String
unitPrice locale =
    pick locale "Unit price" "Enhetspris"


discount : Locale -> String
discount locale =
    pick locale "Discount %" "Rabatt %"


wanted : Locale -> String
wanted locale =
    pick locale "Wanted date" "Ønsket dato"


priceSource : Locale -> String
priceSource locale =
    pick locale "Price from" "Pris fra"


{-| Where a line's price came from: "Public sector list, valid from 2026-10-01".
-}
source : Locale -> String -> String -> String
source locale list from =
    if list == "" then
        pick locale "Typed" "Skrevet inn"

    else if from == "" then
        list

    else
        pick locale (list ++ " list, valid from " ++ from) (list ++ ", gyldig fra " ++ from)


vatAt : Locale -> Int -> String
vatAt locale rate =
    pick locale "VAT " "MVA " ++ String.fromFloat (toFloat rate / 100) ++ " %"


margin : Locale -> String
margin locale =
    pick locale "Margin" "Margin"


{-| One entry of the error summary: "Line 2, Unit price: Below cost".
-}
problemLine : Locale -> Int -> String -> String -> String
problemLine locale line column message =
    pick locale "Line " "Linje " ++ String.fromInt line ++ ", " ++ column ++ ": " ++ message


addProduct : Locale -> String
addProduct locale =
    pick locale "Add product" "Legg til produkt"


searchProducts : Locale -> String
searchProducts locale =
    pick locale "Search by name or SKU" "Søk på navn eller varenummer"


newQuotation : Locale -> String
newQuotation locale =
    pick locale "New quotation" "Nytt tilbud"


saveAndRequestReview : Locale -> String
saveAndRequestReview locale =
    pick locale "Save and request review" "Lagre og be om kontroll"


marginPercent : Locale -> String
marginPercent locale =
    pick locale "Margin %" "Margin %"


{-| The text of a line's info button under the grid: "Line 2"; its tooltip says where the price came from.
-}
priceSourceOf : Locale -> Int -> String
priceSourceOf locale line =
    pick locale "Line " "Linje " ++ String.fromInt line


lostReason : Locale -> String
lostReason locale =
    pick locale "Lost reason" "Tapsårsak"


printQuotation : Locale -> String
printQuotation locale =
    pick locale "Print quotation" "Skriv ut tilbud"


lineOf : Locale -> Int -> String
lineOf locale n =
    pick locale "Line " "Linje " ++ String.fromInt n


conflictTitle : Locale -> String
conflictTitle locale =
    pick locale "Somebody else saved these lines first" "Noen andre lagret disse linjene først"


conflictText : Locale -> String
conflictText locale =
    pick locale "What you typed is still here. Their changes are listed below." "Det du skrev, er her fortsatt. Endringene deres står under."


{-| The save was refused because the document had moved on, but nobody touched the lines.
-}
saveAgain : Locale -> String
saveAgain locale =
    pick locale "The document changed while you were typing, but not its lines. What you typed is still here. Save again." "Dokumentet ble endret mens du skrev, men ikke linjene. Det du skrev, er her fortsatt. Lagre på nytt."


unsaved : Locale -> String
unsaved locale =
    pick locale "Save or discard your changes before you go on." "Lagre eller forkast endringene dine før du går videre."


unsavedReason : Locale -> String
unsavedReason locale =
    pick locale "The lines have unsaved changes" "Linjene har endringer som ikke er lagret"


discardChanges : Locale -> String
discardChanges locale =
    pick locale "Discard changes" "Forkast endringer"


{-| The lines of a draft were changed by somebody else, and what was typed does not fit them any more.
-}
replaced : Locale -> String
replaced locale =
    pick locale "Somebody else changed these lines. Theirs are shown, and what you had typed was not saved." "Noen andre endret disse linjene. Deres vises, og det du hadde skrevet, ble ikke lagret."


reapply : Locale -> String
reapply locale =
    pick locale "Reapply my changes" "Legg inn mine endringer på nytt"


discardMine : Locale -> String
discardMine locale =
    pick locale "Discard mine" "Forkast mine"


changedTo : Locale -> Maybe String -> Maybe String -> String
changedTo locale before after =
    case ( before, after ) of
        ( Nothing, Just new ) ->
            pick locale "Added: " "Lagt til: " ++ new

        ( Just old, Nothing ) ->
            pick locale "Removed: " "Fjernet: " ++ old

        _ ->
            blank before ++ " → " ++ blank after


blank : Maybe String -> String
blank value =
    if Maybe.withDefault "" value == "" then
        "-"

    else
        Maybe.withDefault "" value


theyChangedIt : Locale -> String
theyChangedIt locale =
    pick locale "they changed this line, so it was not removed." "de endret denne linjen, så den ble ikke fjernet."


keptTheirs : Locale -> String -> String
keptTheirs locale mine =
    pick locale ("their value is kept; you had " ++ mine ++ ".") ("verdien deres er beholdt; du hadde " ++ mine ++ ".")


theyRemoved : Locale -> String -> String
theyRemoved locale product =
    pick locale ("They removed the line with " ++ product ++ ", which you had changed.") ("De fjernet linjen med " ++ product ++ ", som du hadde endret.")


percent : Locale -> Float -> String
percent locale value =
    pick locale (String.fromFloat value) (String.replace "." "," (String.fromFloat value)) ++ " %"
