module Copy.OrderForm exposing
    ( address
    , addressSection
    , cancel
    , cod
    , codeHint
    , codeRequired
    , conflictBody
    , conflictTitle
    , cooled
    , create
    , customer
    , customerPlaceholder
    , dateSection
    , dueOn
    , duplicate
    , duplicateTitle
    , edit
    , editTitle
    , goodsSection
    , instructions
    , language
    , languageName
    , locked
    , mergedNotice
    , moneySection
    , newAddress
    , newOrder
    , newTitle
    , noCustomers
    , notesSection
    , orderCreated
    , orderSaved
    , parcels
    , pickAddress
    , pod
    , postalCode
    , postalCodeFour
    , price
    , priority
    , recipientName
    , recipientPhone
    , reference
    , requirementsSection
    , save
    , serviceLabel
    , serviceName
    , street
    , streetRequired
    , tailLift
    , volume
    , weight
    )

{-| The texts of the order form (screen 4): labels, sections, hints, the conflict view and the
messages after a save. Norwegian first, then English; the labels are given to the form's
declaration as functions of the language, so they follow it while the form is open.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


newOrder : Locale -> String
newOrder locale =
    pick locale "Ny ordre" "New order"


newTitle : Locale -> String
newTitle locale =
    pick locale "Ny ordre" "New order"


editTitle : Locale -> String -> String
editTitle locale number =
    pick locale "Rediger ordre " "Edit order " ++ number


duplicateTitle : Locale -> String -> String
duplicateTitle locale number =
    pick locale "Dupliser ordre " "Duplicate order " ++ number


edit : Locale -> String
edit locale =
    pick locale "Rediger" "Edit"


duplicate : Locale -> String
duplicate locale =
    pick locale "Dupliser" "Duplicate"


create : Locale -> String
create locale =
    pick locale "Opprett ordre" "Create order"


save : Locale -> String
save locale =
    pick locale "Lagre endringer" "Save changes"


cancel : Locale -> String
cancel locale =
    pick locale "Avbryt" "Cancel"


addressSection : Locale -> String
addressSection locale =
    pick locale "Kunde og adresse" "Customer and address"


goodsSection : Locale -> String
goodsSection locale =
    pick locale "Tjeneste og gods" "Service and goods"


dateSection : Locale -> String
dateSection locale =
    pick locale "Dato og tidsvindu" "Date and window"


moneySection : Locale -> String
moneySection locale =
    pick locale "Penger" "Money"


requirementsSection : Locale -> String
requirementsSection locale =
    pick locale "Krav" "Requirements"


notesSection : Locale -> String
notesSection locale =
    pick locale "Notater" "Notes"


customer : Locale -> String
customer locale =
    pick locale "Kunde" "Customer"


customerPlaceholder : Locale -> String
customerPlaceholder locale =
    pick locale "Søk på navn eller kundenummer" "Search by name or customer number"


noCustomers : Locale -> String
noCustomers locale =
    pick locale "Ingen kunder funnet." "No customers found."


address : Locale -> String
address locale =
    pick locale "Adresse" "Address"


pickAddress : Locale -> String
pickAddress locale =
    pick locale "Velg adresse" "Choose an address"


newAddress : Locale -> String
newAddress locale =
    pick locale "Ny mottakeradresse" "New recipient address"


street : Locale -> String
street locale =
    pick locale "Gate og nummer" "Street and number"


streetRequired : Locale -> String
streetRequired locale =
    pick locale "Skriv gate og nummer." "Enter the street and number."


postalCode : Locale -> String
postalCode locale =
    pick locale "Postnummer" "Postal code"


postalCodeFour : Locale -> String
postalCodeFour locale =
    pick locale "Et postnummer har fire sifre." "A postal code has four digits."


recipientName : Locale -> String
recipientName locale =
    pick locale "Mottaker" "Recipient"


recipientPhone : Locale -> String
recipientPhone locale =
    pick locale "Mottakers telefon" "Recipient phone"


language : Locale -> String
language locale =
    pick locale "Språk i meldinger" "Language of messages"


languageName : Locale -> String -> String
languageName locale code =
    case code of
        "en" ->
            pick locale "Engelsk" "English"

        _ ->
            pick locale "Norsk" "Norwegian"


serviceLabel : Locale -> String
serviceLabel locale =
    pick locale "Tjeneste" "Service"


serviceName : Locale -> String -> String
serviceName locale value =
    case value of
        "pickup" ->
            pick locale "Henting" "Pickup"

        _ ->
            pick locale "Levering" "Delivery"


dueOn : Locale -> String
dueOn locale =
    pick locale "Leveringsdato" "Due date"


priority : Locale -> String
priority locale =
    pick locale "Prioritet" "Priority"


weight : Locale -> String
weight locale =
    pick locale "Vekt (kg)" "Weight (kg)"


volume : Locale -> String
volume locale =
    pick locale "Volum (liter)" "Volume (litres)"


parcels : Locale -> String
parcels locale =
    pick locale "Antall kolli" "Parcels"


price : Locale -> String
price locale =
    pick locale "Pris" "Price"


cod : Locale -> String
cod locale =
    pick locale "Oppkrav" "Cash on delivery"


cooled : Locale -> String
cooled locale =
    pick locale "Kjølt" "Cooled"


tailLift : Locale -> String
tailLift locale =
    pick locale "Trenger bakløfter" "Needs a tail lift"


pod : Locale -> String
pod locale =
    pick locale "Leveringsbevis kreves" "Proof of delivery required"


codeRequired : Locale -> String
codeRequired locale =
    pick locale "Leveringskode kreves" "Delivery code required"


codeHint : Locale -> String
codeHint locale =
    pick locale "Serveren trekker koden; den skrives aldri inn her." "The server draws the code; it is never typed here."


reference : Locale -> String
reference locale =
    pick locale "Referanse" "Reference"


instructions : Locale -> String
instructions locale =
    pick locale "Instruksjoner til sjåføren" "Instructions for the driver"


orderCreated : Locale -> String -> String
orderCreated locale number =
    pick locale "Ordre opprettet: " "Order created: " ++ number


orderSaved : Locale -> String -> String
orderSaved locale number =
    pick locale "Ordre lagret: " "Order saved: " ++ number


locked : Locale -> String
locked locale =
    pick locale "Ordren er låst: den kan ikke lenger endres." "This order is locked: it can no longer be edited."


conflictTitle : Locale -> String
conflictTitle locale =
    pick locale "Noen andre har endret ordren" "Someone else changed this order"


conflictBody : Locale -> String
conflictBody locale =
    pick locale "Velg verdien for hvert felt som er endret begge steder. Utkastet ditt er beholdt." "Choose the value for each field that was changed in both places. Your draft is kept."


{-| After a 409, when their version is in the draft: with choices of the person, or without.
-}
mergedNotice : Locale -> Bool -> String
mergedNotice locale chosen =
    if chosen then
        pick locale "Valgene er satt inn i skjemaet. Lagre igjen for å fullføre." "Your choices are in the form. Save again to finish."

    else
        pick locale "Nyeste versjon er tatt inn. Lagre for å beholde endringene dine." "The latest version is taken in. Save to keep your changes."
