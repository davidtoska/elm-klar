module Copy.Sla exposing (..)

{-| The texts of the SLA card and the "set pending" choice on the ticket page.
-}

import Copy exposing (p)
import Klar.Locale exposing (Locale)


pendingCustomer : Locale -> String
pendingCustomer l =
    p l "Venter på kunden" "Pending: customer"


pendingVendor : Locale -> String
pendingVendor l =
    p l "Venter på leverandør" "Pending: vendor"


backToOpen : Locale -> String
backToOpen l =
    p l "Sett til åpen" "Set to open"


cardTitle : Locale -> String
cardTitle l =
    p l "SLA" "SLA"


plan : Locale -> String
plan l =
    p l "Avtale" "Plan"


calendar : Locale -> String
calendar l =
    p l "Kalender" "Calendar"


clockName : Locale -> String -> String
clockName l clock =
    case clock of
        "firstResponse" ->
            p l "Første svar" "First response"

        "nextResponse" ->
            p l "Neste svar" "Next response"

        _ ->
            p l "Løsning" "Resolution"


running : Locale -> String
running l =
    p l "Klokken går" "Clock running"


stopped : Locale -> String
stopped l =
    p l "Ingen klokke går" "No clock running"


dueAt : Locale -> String
dueAt l =
    p l "Frist" "Due"


resumesAt : Locale -> String
resumesAt l =
    p l "Utenfor åpningstid, fortsetter" "Outside business hours, resumes"


remaining : Locale -> String
remaining l =
    p l "Igjen (arbeidstid)" "Left (business time)"


answeredAt : Locale -> String
answeredAt l =
    p l "Besvart" "Answered"


notAnswered : Locale -> String
notAnswered l =
    p l "Ikke besvart" "Not answered"
