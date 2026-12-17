module Copy.Approval exposing
    ( compareWith
    , fieldLine
    , fieldLines
    , fieldNote
    , fieldPaymentTerms
    , fieldStatus
    , fieldTitle
    , fieldTotal
    , fieldValidUntil
    , firstRevision
    , noRevisions
    , onlySeats
    , preparerCannot
    , preview
    , revisionLabel
    , revisionsLabel
    , revisionsTab
    , title
    )

{-| Texts of the approval panel and the Revisions tab of the quotation workspace (H14).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


title : Locale -> String
title locale =
    pick locale "Approval" "Godkjenning"


preview : Locale -> String
preview locale =
    pick locale "These are the steps this quotation needs when you request review." "Dette er trinnene tilbudet trenger når du ber om kontroll."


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
    pick locale "Total (minor units)" "Sum (minste enhet)"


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


fieldLine : Locale -> Int -> String
fieldLine locale n =
    pick locale "Line " "Linje " ++ String.fromInt n
