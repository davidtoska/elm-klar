module Copy.RoomRecords exposing (active, add, back, board, booked, bookings, bookingsOn, capacity, changedElsewhere, coming, conflictHelp, csv, declined, departments, departmentsHelp, doorSign, edit, equipment, filters, free, history, inUse, keep, listSubtitle, listTitle, longest, longestHelp, minutes, name, newTitle, noBookings, noHistory, noLimit, noMatch, noRooms, notice, noticeHelp, outOfUse, people, policies, policy, policyHelp, print, reactivate, reactivated, save, saved, search, seats, takeOut, takeOutHelp, takeOutTitle, takenOut, thisWeek, used)

{-| The texts of the rooms as records: their list, page, form and door sign, in English and Norwegian
(N11b).
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    Locale.pick l { en = en, nb = nb }


listTitle : Locale -> String
listTitle l =
    t l "Room list" "Romliste"


listSubtitle : Locale -> String
listSubtitle l =
    t l "Every room, what it holds and who may book it" "Alle rom, hva de har og hvem som kan booke dem"


filters : Locale -> String
filters l =
    t l "Filters of the room list" "Filtre for romlisten"


add : Locale -> String
add l =
    t l "New room" "Nytt rom"


newTitle : Locale -> String
newTitle =
    add


edit : Locale -> String
edit l =
    t l "Edit" "Rediger"


name : Locale -> String
name l =
    t l "Name" "Navn"


capacity : Locale -> String
capacity l =
    t l "Seats" "Plasser"


equipment : Locale -> String
equipment l =
    t l "Equipment" "Utstyr"


policy : Locale -> String -> String
policy l key =
    case key of
        "approval" ->
            t l "Needs approval" "Krever godkjenning"

        "restricted" ->
            t l "Some departments" "Noen avdelinger"

        _ ->
            t l "Everybody" "Alle"


policies : List String
policies =
    [ "open", "approval", "restricted" ]


policyHelp : Locale -> String
policyHelp l =
    t l "Who may book" "Hvem kan booke"


departments : Locale -> String
departments l =
    t l "Departments" "Avdelinger"


departmentsHelp : Locale -> String
departmentsHelp l =
    t l "Only these departments may book the room." "Bare disse avdelingene kan booke rommet."


longest : Locale -> String
longest l =
    t l "Longest booking" "Lengste booking"


longestHelp : Locale -> String
longestHelp l =
    t l "In minutes. 0 is no limit." "I minutter. 0 er ingen grense."


notice : Locale -> String
notice l =
    t l "Shortest notice" "Korteste varsel"


noticeHelp : Locale -> String
noticeHelp l =
    t l "In minutes before the start. 0 is until it starts." "I minutter før start. 0 er helt til det starter."


minutes : Locale -> Int -> String
minutes l n =
    if n == 0 then
        noLimit l

    else
        Format.int l n ++ t l " minutes" " minutter"


noLimit : Locale -> String
noLimit l =
    t l "No limit" "Ingen grense"


coming : Locale -> String
coming l =
    t l "Bookings next 7 days" "Bookinger neste 7 dager"


active : Locale -> String
active l =
    t l "In use" "I bruk"


inUse : Locale -> Bool -> String
inUse l is =
    if is then
        t l "In use" "I bruk"

    else
        outOfUse l


outOfUse : Locale -> String
outOfUse l =
    t l "Out of use" "Ute av bruk"


search : Locale -> String
search l =
    t l "Search by name" "Søk etter navn"


noRooms : Locale -> String
noRooms l =
    t l "No rooms yet" "Ingen rom ennå"


noMatch : Locale -> String
noMatch l =
    t l "No room matches" "Ingen rom passer"


csv : Locale -> String
csv l =
    t l "Download rooms.csv" "Last ned rooms.csv"


takeOut : Locale -> String
takeOut l =
    t l "Take out of use" "Ta ut av bruk"


takeOutTitle : Locale -> Int -> String
takeOutTitle l n =
    if n == 1 then
        t l "Take this room out of use?" "Ta dette rommet ut av bruk?"

    else
        t l ("Take " ++ Format.int l n ++ " rooms out of use?") ("Ta " ++ Format.int l n ++ " rom ut av bruk?")


takeOutHelp : Locale -> String
takeOutHelp l =
    t l "Nobody can book them any more. The bookings they have stay, and an edit puts a room back in use." "Ingen kan booke dem lenger. Bookingene de har, blir stående, og et rom kan tas i bruk igjen."


keep : Locale -> String
keep l =
    t l "Keep in use" "Behold i bruk"


takenOut : Locale -> Int -> String
takenOut l n =
    if n == 1 then
        t l "1 room is out of use" "1 rom er ute av bruk"

    else
        t l (Format.int l n ++ " rooms are out of use") (Format.int l n ++ " rom er ute av bruk")


reactivate : Locale -> String
reactivate l =
    t l "Put back in use" "Ta i bruk igjen"


reactivated : Locale -> String -> String
reactivated l room =
    t l (room ++ " is in use again") (room ++ " er i bruk igjen")


print : Locale -> String
print l =
    t l "Print" "Skriv ut"


doorSign : Locale -> String
doorSign l =
    t l "Print door sign" "Skriv ut dørskilt"


back : Locale -> String
back =
    listTitle


bookings : Locale -> String
bookings l =
    t l "Bookings today" "Bookinger i dag"


bookingsOn : Locale -> String -> String
bookingsOn l date =
    t l ("Bookings on " ++ date) ("Bookinger " ++ date)


noBookings : Locale -> String
noBookings l =
    t l "No bookings this day" "Ingen bookinger denne dagen"


thisWeek : Locale -> String
thisWeek l =
    t l "Booked hours this week" "Bookede timer denne uken"


used : Locale -> Int -> String
used l weeks =
    t l ("Used in " ++ String.fromInt weeks ++ " weeks") ("Brukt på " ++ String.fromInt weeks ++ " uker")


people : Locale -> String
people l =
    t l "Average people" "Personer i snitt"


seats : Locale -> Int -> String
seats l n =
    t l ("of " ++ String.fromInt n ++ " seats") ("av " ++ String.fromInt n ++ " plasser")


declined : Locale -> String
declined l =
    t l "Declined requests" "Avslåtte forespørsler"


history : Locale -> String
history l =
    t l "Changes to the room" "Endringer av rommet"


noHistory : Locale -> String
noHistory l =
    t l "Nothing has been changed." "Ingenting er endret."


board : Locale -> String
board l =
    t l "Rooms board" "Romtavle"


booked : Locale -> String
booked l =
    t l "Busy" "Opptatt"


free : Locale -> String
free l =
    t l "Free all day" "Ledig hele dagen"


save : Locale -> String
save l =
    t l "Save room" "Lagre rom"


saved : Locale -> String -> String
saved l room =
    t l (room ++ " is saved") (room ++ " er lagret")


conflictHelp : Locale -> String
conflictHelp l =
    t l "Somebody changed this room while you had it open. What you have written is still here. Choose below what to keep, then save again." "Noen endret dette rommet mens du hadde det åpent. Det du har skrevet, står her fortsatt. Velg nedenfor hva som skal gjelde, og lagre på nytt."


changedElsewhere : Locale -> String
changedElsewhere l =
    t l "Somebody changed this room" "Noen endret dette rommet"
