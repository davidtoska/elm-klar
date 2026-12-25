module Copy.Allocation exposing (..)

{-| The texts of transfers and of who gets the stock (H39).
-}

import Copy exposing (counted, pick)
import Klar.Locale exposing (Locale)


transfer : Locale -> String
transfer locale =
    pick locale "Transfer" "Overfør"


transferTitle : Locale -> String -> String
transferTitle locale product =
    pick locale "Transfer " "Overfør " ++ product


transferOf : Locale -> String -> String -> String
transferOf locale product warehouse =
    pick locale ("Transfer " ++ product ++ " from " ++ warehouse) ("Overfør " ++ product ++ " fra " ++ warehouse)


transferIntro : Locale -> String
transferIntro locale =
    pick locale "Only free goods can be sent, the oldest batch first. On the way they are on hand nowhere and count as incoming." "Bare ledige varer kan sendes, eldste parti først. Underveis er de ikke på lager noe sted og regnes som på vei inn."


nothingFree : Locale -> String
nothingFree locale =
    pick locale "Nothing of this product is free in your warehouses." "Ingenting av dette produktet er ledig i lagrene dine."


from : Locale -> String
from locale =
    pick locale "From" "Fra"


to : Locale -> String
to locale =
    pick locale "To" "Til"


quantity : Locale -> String
quantity locale =
    pick locale "Quantity" "Antall"


reason : Locale -> String
reason locale =
    pick locale "Reason" "Begrunnelse"


freeUnits : Locale -> Int -> String
freeUnits locale n =
    pick locale (String.fromInt n ++ " free") (String.fromInt n ++ " ledige")


atMost : Locale -> Int -> String
atMost locale n =
    pick locale ("At most " ++ String.fromInt n) ("Høyst " ++ String.fromInt n)


arrives : Locale -> Int -> String -> String
arrives locale days date =
    if days == 1 then
        pick locale ("One working day on the road. Arrives " ++ date ++ ".") ("Én arbeidsdag underveis. Kommer frem " ++ date ++ ".")

    else
        pick locale (String.fromInt days ++ " working days on the road. Arrives " ++ date ++ ".") (String.fromInt days ++ " arbeidsdager underveis. Kommer frem " ++ date ++ ".")


noLane : Locale -> String
noLane locale =
    pick locale "Nothing drives between these two warehouses." "Ingen kjører mellom disse to lagrene."


sameWarehouse : Locale -> String
sameWarehouse locale =
    pick locale "Choose another warehouse than the one it leaves from" "Velg et annet lager enn det varene går fra"


send : Locale -> String
send locale =
    pick locale "Send the goods" "Send varene"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"


sent : Locale -> String
sent locale =
    pick locale "The goods are on their way." "Varene er på vei."


openTransfer : Locale -> String
openTransfer locale =
    pick locale "Open the transfer" "Åpne overføringen"


claims : Locale -> String
claims locale =
    pick locale "Who gets the stock" "Hvem får varene"


claimsRule : Locale -> Int -> String
claimsRule locale free =
    let
        units =
            String.fromInt free
    in
    pick locale
        ("Free stock goes to the earliest promised day first, then to the order that was made first. Free now: " ++ units ++ ".")
        ("Ledig lager går først til den tidligste lovede dagen, så til ordren som ble laget først. Ledig nå: " ++ units ++ ".")


noClaims : Locale -> String
noClaims locale =
    pick locale "No open order wants this product" "Ingen åpen ordre venter på dette produktet"


order : Locale -> String
order locale =
    pick locale "Order" "Ordre"


customer : Locale -> String
customer locale =
    pick locale "Customer" "Kunde"


promised : Locale -> String
promised locale =
    pick locale "Promised" "Lovet"


reserved : Locale -> String
reserved locale =
    pick locale "Reserved" "Reservert"


missing : Locale -> String
missing locale =
    pick locale "Missing" "Mangler"


next : Locale -> String
next locale =
    pick locale "Would get now" "Ville fått nå"


change : Locale -> String
change locale =
    pick locale "Release or move" "Frigi eller flytt"


changeOf : Locale -> String -> String
changeOf locale number =
    pick locale ("Release or move the reservation of " ++ number) ("Frigi eller flytt reservasjonen til " ++ number)


changeTitle : Locale -> String -> String
changeTitle locale number =
    pick locale "Reservation of " "Reservasjonen til " ++ number


changeIntro : Locale -> { a | reserved : Int, movable : Int } -> String
changeIntro locale claim =
    if claim.reserved == claim.movable then
        pick locale (counted claim.reserved "unit is" "units are" ++ " reserved for this order.") (counted claim.reserved "enhet" "enheter" ++ " er reservert for denne ordren.")

    else
        pick locale
            (counted claim.reserved "unit is" "units are" ++ " reserved for this order, and planned deliveries count on " ++ String.fromInt (claim.reserved - claim.movable) ++ " of them.")
            (counted claim.reserved "enhet" "enheter" ++ " er reservert for denne ordren, og planlagte leveranser regner med " ++ String.fromInt (claim.reserved - claim.movable) ++ " av dem.")


whereTo : Locale -> String
whereTo locale =
    pick locale "Where they go" "Hvor de skal"


toStock : Locale -> String
toStock locale =
    pick locale "Free stock" "Ledig lager"


toOrder : Locale -> String
toOrder locale =
    pick locale "Another order" "En annen ordre"


waitsFor : Locale -> { a | number : String, party : String, missing : Int } -> String
waitsFor locale claim =
    claim.number ++ " · " ++ claim.party ++ pick locale (" · waits for " ++ String.fromInt claim.missing) (" · venter på " ++ String.fromInt claim.missing)


chooseOrder : Locale -> String
chooseOrder locale =
    pick locale "Choose the order that gets them" "Velg ordren som skal få dem"


nobodyWaits : Locale -> String
nobodyWaits locale =
    pick locale "No other confirmed order waits for this product" "Ingen annen bekreftet ordre venter på dette produktet"


release : Locale -> String
release locale =
    pick locale "Release" "Frigi"


move : Locale -> String
move locale =
    pick locale "Move" "Flytt"


changed : Locale -> String
changed locale =
    pick locale "The reservation is changed." "Reservasjonen er endret."
