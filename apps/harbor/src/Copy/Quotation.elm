module Copy.Quotation exposing
    ( addProduct
    , allQuotations
    , discount
    , lostReason
    , margin
    , marginPercent
    , newQuotation
    , noQuotations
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
    , returnsToDraft
    , returnsToDraftTitle
    , save
    , saveAndRequestReview
    , saveAndReturn
    , searchProducts
    , searchQuotations
    , source
    , unitPrice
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


returnsToDraft : Locale -> String
returnsToDraft locale =
    pick locale "It has been reviewed. A change to the lines or the header drops the approval, and it must be reviewed again before it is sent." "Det er kontrollert. En endring i linjene eller hodet fjerner godkjenningen, og det må kontrolleres på nytt før det sendes."


readOnly : Locale -> String -> String
readOnly locale state =
    pick locale ("This revision is " ++ state ++ " and cannot change. Use \"New revision\" to change the offer.") ("Denne revisjonen er " ++ state ++ " og kan ikke endres. Bruk «Ny revisjon» for å endre tilbudet.")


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
