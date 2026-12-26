module Copy.Rooms exposing
    ( age
    , allFloors
    , approve
    , approved
    , asked
    , boardLabel
    , book
    , bookIt
    , booked
    , cancel
    , clash
    , clashTag
    , date
    , dayOf
    , decline
    , declined
    , equipment
    , feature
    , features
    , floor
    , floorHelp
    , floorName
    , minSeats
    , move
    , needsApproval
    , nextDay
    , noOther
    , noRooms
    , noRoomsHelp
    , noRoomsYet
    , noRoomsYetHelp
    , noSites
    , noSitesAsk
    , noSitesHelp
    , ofSeats
    , otherRoom
    , people
    , previousDay
    , queueEmpty
    , queueEmptyHelp
    , queueLabel
    , reason
    , reasonNeeded
    , repeats
    , repeatsLabel
    , requested
    , requests
    , requestsHelp
    , roomLabel
    , roomNeeded
    , rooms
    , roomsHelp
    , roomsReadOnly
    , seats
    , shortcutGroup
    , site
    , taken
    , takenOn
    , timedOnly
    , titleLabel
    , titleNeeded
    , toSites
    , today
    , tooSmall
    , waiting
    , when
    , who
    )

{-| The texts of the rooms board and the room requests, in English and Norwegian (N12).
-}

import Klar.Date exposing (Date)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    Locale.pick l { en = en, nb = nb }


rooms : Locale -> String
rooms l =
    t l "Rooms" "Rom"


roomsHelp : Locale -> String
roomsHelp l =
    t l "Drag in a room's column to book it. Drag your own meeting to another room or time." "Dra i kolonnen til et rom for å booke det. Dra ditt eget møte til et annet rom eller tidspunkt."


roomsReadOnly : Locale -> String
roomsReadOnly l =
    t l "How the rooms are booked on one day." "Hvordan rommene er booket en dag."


site : Locale -> String
site l =
    t l "Site" "Sted"


floor : Locale -> String
floor l =
    t l "Floor" "Etasje"


floorName : Locale -> Int -> String
floorName l n =
    t l "Floor " "Etasje " ++ String.fromInt n


floorHelp : Locale -> String
floorHelp l =
    t l "The number the building uses. A basement is -1." "Tallet bygningen selv bruker. En kjeller er -1."


allFloors : Locale -> String
allFloors l =
    t l "All floors" "Alle etasjer"


date : Locale -> String
date l =
    t l "Date" "Dato"


today : Locale -> String
today l =
    t l "Today" "I dag"


previousDay : Locale -> String
previousDay l =
    t l "Previous day" "Forrige dag"


nextDay : Locale -> String
nextDay l =
    t l "Next day" "Neste dag"


minSeats : Locale -> String
minSeats l =
    t l "Seats, at least" "Plasser, minst"


equipment : Locale -> String
equipment l =
    t l "Equipment" "Utstyr"


features : List String
features =
    [ "video", "screen", "whiteboard", "phone", "accessible" ]


feature : Locale -> String -> String
feature l key =
    case key of
        "video" ->
            t l "Video" "Video"

        "screen" ->
            t l "Screen" "Skjerm"

        "whiteboard" ->
            t l "Whiteboard" "Tavle"

        "phone" ->
            t l "Phone" "Telefon"

        "accessible" ->
            t l "Step-free" "Trinnfri"

        other ->
            other


seats : Locale -> Int -> String
seats l n =
    String.fromInt n ++ t l " seats" " plasser"


noRooms : Locale -> String
noRooms l =
    t l "No room matches" "Ingen rom passer"


noRoomsYet : Locale -> String
noRoomsYet l =
    t l "There are no rooms yet" "Det finnes ingen rom ennå"


noRoomsYetHelp : Locale -> String
noRoomsYetHelp l =
    t l "Rooms that are added to the room list are shown here." "Rom som legges til i romlisten, vises her."


noSites : Locale -> String
noSites l =
    t l "There are no sites yet" "Det finnes ingen steder ennå"


noSitesHelp : Locale -> String
noSitesHelp l =
    t l "A room belongs to a site. Add the first site on the Organisation page." "Et rom hører til et sted. Legg til det første stedet på siden Organisasjon."


noSitesAsk : Locale -> String
noSitesAsk l =
    t l "A room belongs to a site. An administrator adds the sites." "Et rom hører til et sted. En administrator legger til stedene."


toSites : Locale -> String
toSites l =
    t l "Go to Organisation" "Gå til Organisasjon"


noRoomsHelp : Locale -> String
noRoomsHelp l =
    t l "Ask for fewer seats or less equipment, or choose another floor or site." "Velg færre plasser eller mindre utstyr, eller en annen etasje eller et annet sted."


boardLabel : Locale -> String -> String
boardLabel l day =
    t l "Rooms, " "Rom, " ++ day


waiting : Locale -> String
waiting l =
    t l "Waiting for approval" "Venter på godkjenning"


book : Locale -> String -> String
book l room =
    t l "Book " "Book " ++ room


bookIt : Locale -> String
bookIt l =
    t l "Book the room" "Book rommet"


cancel : Locale -> String
cancel l =
    t l "Cancel" "Avbryt"


titleLabel : Locale -> String
titleLabel l =
    t l "What is the meeting about?" "Hva handler møtet om?"


titleNeeded : Locale -> String
titleNeeded l =
    t l "Give the meeting a title." "Gi møtet en tittel."


needsApproval : Locale -> String
needsApproval l =
    t l "This room is approved by the facilities team. The meeting is stored now; you are told when they have decided." "Dette rommet godkjennes av driftsavdelingen. Møtet lagres nå; du får beskjed når de har bestemt."


booked : Locale -> String -> String -> String
booked l title room =
    title ++ t l " is booked in " " er booket i " ++ room ++ "."


requested : Locale -> String -> String
requested l room =
    t l ("The request for " ++ room ++ " was sent.") ("Forespørselen om " ++ room ++ " er sendt.")


taken : Locale -> String -> String -> String
taken l room time =
    t l (room ++ " is already booked " ++ time ++ ".") (room ++ " er allerede booket " ++ time ++ ".")


timedOnly : Locale -> String
timedOnly l =
    t l "Rooms are booked by the hour here. Use Create event for a whole day." "Rom bookes per time her. Bruk Create event for en hel dag."


requests : Locale -> String
requests l =
    t l "Room requests" "Romforespørsler"


requestsHelp : Locale -> String
requestsHelp l =
    t l "Oldest first. A approves, X declines with a reason, M approves in another room." "Eldste først. A godkjenner, X avslår med begrunnelse, M godkjenner i et annet rom."


queueLabel : Locale -> String
queueLabel l =
    t l "Requests waiting" "Forespørsler som venter"


queueEmpty : Locale -> String
queueEmpty l =
    t l "No request is waiting" "Ingen forespørsler venter"


queueEmptyHelp : Locale -> String
queueEmptyHelp l =
    t l "When somebody asks for a room that needs approval, it shows here beside the room's day." "Når noen ber om et rom som krever godkjenning, vises det her ved siden av dagen til rommet."


age : Locale -> Int -> String
age l n =
    if n == 0 then
        t l "Asked today" "Spurt i dag"

    else if n == 1 then
        t l "1 working day" "1 arbeidsdag"

    else
        String.fromInt n ++ t l " working days" " arbeidsdager"


who : Locale -> String
who l =
    t l "Asked by" "Spurt av"


when : Locale -> String
when l =
    t l "When" "Når"


people : Locale -> String
people l =
    t l "People" "Personer"


ofSeats : Locale -> Int -> Int -> String
ofSeats l n capacity =
    String.fromInt n ++ t l " people, " " personer, " ++ seats l capacity


tooSmall : Locale -> String
tooSmall l =
    t l "The room has fewer seats than the meeting has people." "Rommet har færre plasser enn møtet har personer."


repeats : Locale -> Int -> String
repeats l n =
    String.fromInt n ++ t l " dates ahead" " datoer fremover"


asked : Locale -> String
asked l =
    t l "Asked" "Spurt"


roomLabel : Locale -> String
roomLabel l =
    t l "Room" "Rom"


clash : Locale -> String
clash l =
    t l "The room is already booked at that time. Decline, or approve in another room." "Rommet er allerede booket på det tidspunktet. Avslå, eller godkjenn i et annet rom."


clashTag : Locale -> String
clashTag l =
    t l "Room taken" "Rommet er opptatt"


approve : Locale -> String
approve l =
    t l "Approve" "Godkjenn"


decline : Locale -> String
decline l =
    t l "Decline" "Avslå"


move : Locale -> String
move l =
    t l "Approve in another room" "Godkjenn i et annet rom"


reason : Locale -> String
reason l =
    t l "Why not? The organiser reads this." "Hvorfor ikke? Arrangøren leser dette."


reasonNeeded : Locale -> String
reasonNeeded l =
    t l "Say why, so the organiser knows what to do." "Skriv hvorfor, så arrangøren vet hva som må gjøres."


otherRoom : Locale -> String
otherRoom l =
    t l "Free rooms with enough seats" "Ledige rom med nok plasser"


roomNeeded : Locale -> String
roomNeeded l =
    t l "Choose a room." "Velg et rom."


noOther : Locale -> String
noOther l =
    t l "No other room at this site is free then" "Ingen andre rom på stedet er ledige da"


approved : Locale -> String -> String -> Int -> String
approved l title name others =
    t l (title ++ " has " ++ name ++ ".") (title ++ " har fått " ++ name ++ ".")
        ++ (if others == 0 then
                ""

            else if others == 1 then
                t l " 1 overlapping request was declined." " 1 overlappende forespørsel ble avslått."

            else
                " " ++ String.fromInt others ++ t l " overlapping requests were declined." " overlappende forespørsler ble avslått."
           )


declined : Locale -> String -> String
declined l title =
    t l ("The request for " ++ title ++ " was declined.") ("Forespørselen for " ++ title ++ " ble avslått.")


dayOf : Locale -> String -> String -> String
dayOf l name day =
    name ++ ", " ++ day


shortcutGroup : Locale -> String
shortcutGroup l =
    requests l


repeatsLabel : Locale -> String
repeatsLabel l =
    t l "Repeats" "Gjentas"


{-| The dates of a series on which the room is booked: the first five, and how many more.
-}
takenOn : Locale -> List Date -> String
takenOn l dates =
    let
        n =
            List.length dates

        rest =
            if n > 5 then
                t l " and " " og " ++ String.fromInt (n - 5) ++ t l " more" " til"

            else
                ""

        unit =
            if n == 1 then
                t l " date: " " dag: "

            else
                t l " dates: " " dager: "
    in
    t l "The room is taken on " "Rommet er opptatt " ++ String.fromInt n ++ unit ++ String.join ", " (List.map (Format.date l) (List.take 5 dates)) ++ rest ++ "."
