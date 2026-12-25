module Copy.Properties exposing (..)

{-| The texts of the ticket's properties column, History and Related tabs (S15).
-}

import Copy exposing (p)
import Klar.Locale exposing (Locale)


properties : Locale -> String
properties l =
    p l "Egenskaper" "Properties"


followers : Locale -> String
followers l =
    p l "Følgere" "Followers"


saved : Locale -> String
saved l =
    p l "Endringen er lagret." "Change saved."


followersSaved : Locale -> String
followersSaved l =
    p l "Følgerne er lagret." "Followers saved."


undo : Locale -> String
undo l =
    p l "Angre" "Undo"


conflictTitle : Locale -> String
conflictTitle l =
    p l "Noen andre endret saken mens du endret den" "Someone else changed the ticket while you were changing it"


{-| What the others changed, and what "Keep my change" writes on top of it.
-}
conflictText : Locale -> { theirs : String, mine : String } -> String
conflictText l { theirs, mine } =
    (if theirs == "" then
        p l "Den nyeste versjonen er hentet." "The newest version is loaded."

     else
        p l "Deres endring: " "Their change: " ++ theirs ++ "."
    )
        ++ (if mine == "" then
                ""

            else
                p l
                    (" «Behold min endring» lagrer bare det du endret (" ++ mine ++ ") oppå dette.")
                    (" “Keep my change” saves only what you changed (" ++ mine ++ ") on top of that.")
           )


keepMine : Locale -> String
keepMine l =
    p l "Behold min endring" "Keep my change"


takeTheirs : Locale -> String
takeTheirs l =
    p l "Bruk deres" "Use theirs"


historyTab : Locale -> String
historyTab l =
    p l "Historikk" "History"


historyLabel : Locale -> String
historyLabel l =
    p l "Historikk for saken" "Ticket history"


relatedTab : Locale -> String
relatedTab l =
    p l "Relatert" "Related"


customerTickets : Locale -> String
customerTickets l =
    p l "Kundens andre saker" "Other tickets of this customer"


organisationTickets : Locale -> String
organisationTickets l =
    p l "Andre saker i organisasjonen" "Other tickets in the organisation"


noneYet : Locale -> String
noneYet l =
    p l "Ingen." "None."


organisation : Locale -> String
organisation l =
    p l "Organisasjon" "Organisation"


rating : Locale -> String
rating l =
    p l "Kundens vurdering" "Customer rating"


ratingGiven : Locale -> Int -> String
ratingGiven l score =
    p l ("Vurdering: " ++ String.fromInt score ++ " av 5") ("Rating: " ++ String.fromInt score ++ " of 5")


noRating : Locale -> String
noRating l =
    p l "Kunden har ikke vurdert saken." "The customer has not rated this ticket."


statusFlow : Locale -> String
statusFlow l =
    p l "Statusløp" "Status flow"


formLabel : Locale -> String
formLabel l =
    p l "Egenskaper for saken" "Ticket properties"


{-| The verb on a status change; the control shows the new status after it.
-}
moveTo : Locale -> String -> String -> String
moveTo l from to =
    case ( from, to ) of
        ( "new", "open" ) ->
            p l "Sett til åpen" "Set to open"

        ( _, "open" ) ->
            p l "Gjenåpne" "Reopen"

        ( _, "pending" ) ->
            p l "Sett på vent" "Set pending"

        ( _, "solved" ) ->
            p l "Løs" "Solve"

        _ ->
            p l "Lukk" "Close"
