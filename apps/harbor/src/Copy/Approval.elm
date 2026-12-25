module Copy.Approval exposing
    ( approvedBy
    , compareWith
    , fieldLine
    , fieldLines
    , fieldNote
    , fieldPaymentTerms
    , fieldStatus
    , fieldTitle
    , fieldTotal
    , fieldValidUntil
    , firstRevision
    , lineText
    , noRevisions
    , notStarted
    , onlySeats
    , preparerCannot
    , preview
    , returnedBy
    , revisionLabel
    , revisionsLabel
    , revisionsTab
    , stepToCome
    , title
    )

{-| Texts of the approval panel and the Revisions tab of the quotation workspace (H14).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


title : Locale -> String
title locale =
    pick locale "Approval" "Godkjenning"


notStarted : Locale -> String
notStarted locale =
    pick locale "Not started" "Ikke startet"


{-| A step of a flow nobody has asked for yet: "1. Every quotation: Noor or Taylor".
-}
stepToCome : Locale -> Int -> String -> Bool -> List String -> String
stepToCome locale n name everyone people =
    let
        word =
            if everyone then
                pick locale " and " " og "

            else
                pick locale " or " " eller "
    in
    String.fromInt n ++ ". " ++ name ++ " – " ++ String.join word people


approvedBy : Locale -> String -> String
approvedBy locale name =
    pick locale "Approved by " "Godkjent av " ++ name ++ "."


returnedBy : Locale -> String -> String -> String
returnedBy locale name when =
    let
        who =
            if name == "" then
                pick locale "Sent back" "Sendt tilbake"

            else
                pick locale "Sent back by " "Sendt tilbake av " ++ name
    in
    if when == "" then
        who

    else
        who ++ ", " ++ when


preview : Locale -> String
preview locale =
    pick locale "These are the steps it goes through when you ask for approval." "Dette er trinnene den går gjennom når du ber om godkjenning."


preparerCannot : Locale -> String
preparerCannot locale =
    pick locale "The preparer cannot approve their own quotation." "Den som utarbeidet tilbudet kan ikke godkjenne det selv."


onlySeats : Locale -> List String -> String
onlySeats locale names =
    pick locale "Only " "Bare " ++ String.join ", " names ++ pick locale " can decide the current step." " kan avgjøre det gjeldende trinnet."


revisionsTab : Locale -> String
revisionsTab locale =
    pick locale "Revisions" "Revisjoner"


revisionsLabel : Locale -> String
revisionsLabel locale =
    pick locale "Stored revisions" "Lagrede revisjoner"


revisionLabel : Locale -> Int -> String -> String -> String
revisionLabel locale n actor action =
    pick locale "Revision " "Revisjon " ++ String.fromInt n ++ " · " ++ actor ++ " · " ++ action


noRevisions : Locale -> String
noRevisions locale =
    pick locale "No stored revisions yet." "Ingen lagrede revisjoner ennå."


firstRevision : Locale -> String
firstRevision locale =
    pick locale "This is the first stored revision." "Dette er den første lagrede revisjonen."


compareWith : Locale -> Int -> Int -> String
compareWith locale before after =
    pick locale "Changes from revision " "Endringer fra revisjon " ++ String.fromInt before ++ pick locale " to " " til " ++ String.fromInt after


fieldStatus : Locale -> String
fieldStatus locale =
    pick locale "Status" "Status"


fieldTitle : Locale -> String
fieldTitle locale =
    pick locale "Title" "Tittel"


fieldTotal : Locale -> String
fieldTotal locale =
    pick locale "Total" "Sum"


fieldValidUntil : Locale -> String
fieldValidUntil locale =
    pick locale "Valid until" "Gyldig til"


fieldPaymentTerms : Locale -> String
fieldPaymentTerms locale =
    pick locale "Payment terms (days)" "Betalingsbetingelser (dager)"


fieldNote : Locale -> String
fieldNote locale =
    pick locale "Note" "Merknad"


fieldLines : Locale -> String
fieldLines locale =
    pick locale "Number of lines" "Antall linjer"


{-| "Dock Pro × 28 à NOK 3,880.00, 5 % off".
-}
lineText : Locale -> String -> Int -> String -> String -> String
lineText locale product units price discount =
    product
        ++ " × "
        ++ String.fromInt units
        ++ pick locale " at " " à "
        ++ price
        ++ (if discount == "" then
                ""

            else
                ", " ++ discount ++ pick locale " % off" " % rabatt"
           )


fieldLine : Locale -> Int -> String
fieldLine locale n =
    pick locale "Line " "Linje " ++ String.fromInt n
