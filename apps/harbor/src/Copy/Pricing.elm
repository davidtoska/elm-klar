module Copy.Pricing exposing (..)

{-| The texts of the price lists (H37).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


prices : Locale -> String
prices locale =
    pick locale "Prices" "Priser"


listIntro : Locale -> String
listIntro locale =
    pick locale "What each product costs on this list today. A change is a draft until it is approved, and applies from its day." "Hva hvert produkt koster på denne listen i dag. En endring er et utkast til den er godkjent, og gjelder fra dagen sin."


standard : Locale -> String
standard locale =
    pick locale "Standard list: used where a customer has no list, or the list has no price." "Standardlisten: brukes når kunden ikke har en egen liste, eller listen mangler en pris."


changes : Locale -> String
changes locale =
    pick locale "Price changes" "Prisendringer"


noChanges : Locale -> String
noChanges locale =
    pick locale "No price change has been made for this list." "Ingen prisendring er laget for denne listen."


number : Locale -> String
number locale =
    pick locale "Number" "Nummer"


validFrom : Locale -> String
validFrom locale =
    pick locale "Valid from" "Gjelder fra"


changed : Locale -> String
changed locale =
    pick locale "Changed prices" "Endrede priser"


by : Locale -> String
by locale =
    pick locale "Prepared by" "Laget av"


state : Locale -> String
state locale =
    pick locale "Status" "Status"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


category : Locale -> String
category locale =
    pick locale "Category" "Kategori"


cost : Locale -> String
cost locale =
    pick locale "Cost" "Kost"


today : Locale -> String
today locale =
    pick locale "Price today" "Pris i dag"


next : Locale -> String
next locale =
    pick locale "New price" "Ny pris"


before : Locale -> String
before locale =
    pick locale "Before" "Før"


difference : Locale -> String
difference locale =
    pick locale "Change" "Endring"


margin : Locale -> String
margin locale =
    pick locale "Margin after" "Margin etter"


categories : Locale -> String
categories locale =
    pick locale "Categories" "Kategorier"


loading : Locale -> String
loading locale =
    pick locale "Loading prices" "Henter priser"


lists : Locale -> String
lists locale =
    pick locale "Price lists" "Prislister"


save : Locale -> String
save locale =
    pick locale "Save prices" "Lagre priser"


adjust : Locale -> String
adjust locale =
    pick locale "Adjust ..." "Juster ..."


adjustTitle : Locale -> String
adjustTitle locale =
    pick locale "Adjust prices" "Juster priser"


apply : Locale -> String
apply locale =
    pick locale "Apply" "Bruk"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"


adjustIntro : Locale -> String
adjustIntro locale =
    pick locale "A price already changed in the draft is adjusted from there. If one product would fall below its cost, nothing is changed." "En pris som alt er endret i utkastet, justeres videre derfra. Hvis ett produkt havner under kost, endres ingenting."


scope : Locale -> String
scope locale =
    pick locale "Which products" "Hvilke produkter"


wholeList : Locale -> String
wholeList locale =
    pick locale "The whole list" "Hele listen"


mode : Locale -> String
mode locale =
    pick locale "Adjust by" "Juster med"


percentMode : Locale -> String
percentMode locale =
    pick locale "Percent" "Prosent"


amountMode : Locale -> String
amountMode locale =
    pick locale "Amount" "Beløp"


value : Locale -> String
value locale =
    pick locale "Change" "Endring"


valueHint : Locale -> String
valueHint locale =
    pick locale "A minus lowers the prices, for example -5." "Et minustegn senker prisene, for eksempel -5."


rounding : Locale -> String
rounding locale =
    pick locale "Round to" "Rund av til"


noRounding : Locale -> String
noRounding locale =
    pick locale "Do not round" "Ikke rund av"


notZero : Locale -> String
notZero locale =
    pick locale "Enter a change other than zero." "Skriv en endring som ikke er null."


snapshot : Locale -> String
snapshot locale =
    pick locale "Quotations and orders that are already made keep their prices." "Tilbud og ordrer som alt er laget, beholder prisene sine."


unsaved : Locale -> String
unsaved locale =
    pick locale "Save or undo the prices you typed before you go on." "Lagre eller angre prisene du har skrevet, før du går videre."


sentBack : Locale -> String
sentBack locale =
    pick locale "Sent back: " "Sendt tilbake: "


review : Locale -> String
review locale =
    pick locale "Review" "Gjennomgang"


nothingChanged : Locale -> String
nothingChanged locale =
    pick locale "No price is changed yet. Type a new price in the table, or adjust a category." "Ingen priser er endret ennå. Skriv en ny pris i tabellen, eller juster en kategori."


largestDecrease : Locale -> String
largestDecrease locale =
    pick locale "Largest decrease" "Største nedgang"


lowestMargin : Locale -> String
lowestMargin locale =
    pick locale "Lowest margin" "Laveste margin"


approval : Locale -> String
approval locale =
    pick locale "Approval" "Godkjenning"


history : Locale -> String
history locale =
    pick locale "History" "Historikk"


grid : Locale -> String
grid locale =
    pick locale "New prices" "Nye priser"


saved : Locale -> String
saved locale =
    pick locale "Prices saved" "Prisene er lagret"


adjusted : Locale -> String
adjusted locale =
    pick locale "Prices adjusted" "Prisene er justert"


roundTo : Locale -> String -> String
roundTo locale amount =
    pick locale ("Whole " ++ amount) ("Hele " ++ amount)


lineProblem : Locale -> String -> String -> String
lineProblem locale name message =
    pick locale (name ++ ", new price: " ++ message) (name ++ ", ny pris: " ++ message)


stateName : Locale -> String -> String
stateName locale name =
    case name of
        "draft" ->
            pick locale "Draft" "Utkast"

        "in review" ->
            pick locale "Waiting for approval" "Venter på godkjenning"

        "approved" ->
            pick locale "Approved, applies from its day" "Godkjent, gjelder fra dagen sin"

        "published" ->
            pick locale "Published" "Publisert"

        "withdrawn" ->
            pick locale "Withdrawn" "Trukket tilbake"

        "active" ->
            pick locale "Active" "Aktiv"

        _ ->
            name


marginNow : Locale -> String
marginNow locale =
    pick locale "Margin %" "Margin %"


belowCost : Locale -> String
belowCost locale =
    pick locale "Below cost" "Under kost"


upDown : Locale -> Int -> Int -> String
upDown locale up down =
    pick locale (String.fromInt up ++ " up, " ++ String.fromInt down ++ " down") (String.fromInt up ++ " opp, " ++ String.fromInt down ++ " ned")
