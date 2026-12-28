module Klar.ApprovalFlow.Text exposing (..)

{-| The built-in text of `Klar.ApprovalFlow`, English and Norwegian Bokmål. Not exposed.
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


type alias Texts =
    { label : String
    , waitingFor : Int -> String
    , inProgress : String
    , approved : String
    , rejected : String
    , notReached : String
    , pending : String
    , everyone : String
    , anyOne : Int -> String
    , countApproved : Int -> Int -> String
    , due : String
    , overdue : String
    , approve : String
    , reject : String
    , yourDecision : String -> String
    , you : String
    , stepNumber : Int -> String
    , empty : String
    , loading : String
    , summaryApproved : String
    , summaryRejected : Int -> String -> String
    , summaryInProgress : Int -> Int -> String -> String
    , notNeeded : String
    , notAskedYet : String
    , countRejected : Int -> Int -> String
    , atLeast : Int -> Int -> String
    , returned : String
    , returnForChanges : String
    , summaryReturned : Int -> String -> String
    , waitingForChanges : String
    , actingFor : String -> String -> String
    , forSeat : String -> String
    , override : String
    , decidedByOverride : String
    , byOverride : String
    }


texts : Locale -> Texts
texts loc =
    let
        pick nb en =
            Locale.pick loc { nb = nb, en = en }

        number n =
            Format.int loc n
    in
    { label = pick "Godkjenningssteg" "Approval steps"
    , waitingFor = \n -> pick ("Venter på steg " ++ number n) ("Waiting for step " ++ number n)
    , inProgress = pick "Pågår" "In progress"
    , approved = pick "Godkjent" "Approved"
    , rejected = pick "Avvist" "Rejected"
    , notReached = pick "Ikke aktuelt" "Not reached"
    , pending = pick "Venter på svar" "Pending"
    , everyone = pick "Alle må godkjenne" "All must approve"
    , anyOne = \n -> pick ("Én av " ++ number n ++ " må godkjenne") ("Any one of " ++ number n ++ " must approve")
    , countApproved = \yes total -> pick (number yes ++ " av " ++ number total ++ " godkjent") (number yes ++ " of " ++ number total ++ " approved")
    , due = pick "Frist" "Due"
    , overdue = pick "Over fristen" "Overdue"
    , approve = pick "Godkjenn" "Approve"
    , reject = pick "Avvis" "Reject"
    , yourDecision = \title -> pick ("Din beslutning om " ++ title) ("Your decision on " ++ title)
    , you = pick "du" "you"
    , stepNumber = \n -> pick ("Steg " ++ number n) ("Step " ++ number n)
    , empty = pick "Ingen godkjenning kreves" "No approval is required"
    , loading = pick "Laster godkjenningen" "Loading the approval"
    , summaryApproved = pick "Godkjent" "Approved"
    , summaryRejected = \n title -> pick ("Avvist i steg " ++ number n ++ " (" ++ title ++ ")") ("Rejected at step " ++ number n ++ " (" ++ title ++ ")")
    , summaryInProgress = \n total title -> pick ("Pågår: steg " ++ number n ++ " av " ++ number total ++ " (" ++ title ++ ")") ("In progress: step " ++ number n ++ " of " ++ number total ++ " (" ++ title ++ ")")
    , notNeeded = pick "Ikke nødvendig" "Not needed"
    , notAskedYet = pick "Ikke spurt ennå" "Not asked yet"
    , countRejected = \no total -> pick (number no ++ " av " ++ number total ++ " avvist") (number no ++ " of " ++ number total ++ " rejected")
    , atLeast = \n total -> pick (number n ++ " av " ++ number total ++ " må godkjenne") (number n ++ " of " ++ number total ++ " must approve")
    , returned = pick "Sendt tilbake for endringer" "Returned for changes"
    , returnForChanges = pick "Send tilbake for endringer" "Return for changes"
    , summaryReturned = \n title -> pick ("Sendt tilbake for endringer i steg " ++ number n ++ " (" ++ title ++ ")") ("Returned for changes at step " ++ number n ++ " (" ++ title ++ ")")
    , waitingForChanges = pick "Venter på endringer" "Waiting for changes"
    , actingFor = \deputy seat -> deputy ++ pick (" på vegne av " ++ seat) (" for " ++ seat)
    , forSeat = \seat -> pick (" på vegne av " ++ seat) (" for " ++ seat)
    , override = pick "Overstyring" "Override"
    , decidedByOverride = pick "Avgjort ved overstyring" "Decided by override"
    , byOverride = pick ", ved overstyring" ", by override"
    }
