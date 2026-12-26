module Copy.Receiving exposing
    ( bin
    , binForReceipt
    , binHint
    , bucket
    , damaged
    , evidence
    , evidenceHint
    , expectedColumn
    , expectedList
    , expectedNow
    , grid
    , intro
    , lateCount
    , listTitle
    , noQuantity
    , notExpected
    , note
    , noteHint
    , nothingExpected
    , nothingExpectedHint
    , overCode
    , overQuantity
    , pickOne
    , post
    , posted
    , problemLine
    , product
    , receiveTransfer
    , received
    , receivedAtDesk
    , removeHint
    , scanHint
    , scanLabel
    , scanned
    , selectedNext
    , tally
    , transferReceived
    , unknownCode
    )

import Copy exposing (counted, pick)
import Klar.Locale exposing (Locale)


intro : Locale -> String
intro locale =
    pick locale "Purchases and transfers expected for your warehouses, late ones first. Pick one, scan or type what arrived, then post the receipt." "Innkjøp og overføringer som venter på dine lagre, forsinkede først. Velg ett, skann eller skriv det som kom, og bokfør mottaket."


listTitle : Locale -> String
listTitle locale =
    pick locale "Expected deliveries" "Ventede leveranser"


expectedColumn : Locale -> String
expectedColumn locale =
    pick locale "Expected" "Forventet"


expectedList : Locale -> String
expectedList locale =
    pick locale "Expected purchases and transfers" "Ventede innkjøp og overføringer"


bucket : Locale -> String -> String
bucket locale name =
    case name of
        "late" ->
            pick locale "Late" "Forsinket"

        "today" ->
            pick locale "Today" "I dag"

        _ ->
            pick locale "Coming up" "Kommende"


lateCount : Locale -> Int -> String
lateCount locale n =
    pick locale (String.fromInt n ++ " late") (String.fromInt n ++ " forsinket")


noQuantity : Locale -> String
noQuantity locale =
    pick locale "Enter how many were received on at least one line." "Skriv hvor mange som er mottatt på minst én linje."


nothingExpected : Locale -> String
nothingExpected locale =
    pick locale "Nothing is expected" "Ingenting er ventet"


nothingExpectedHint : Locale -> String
nothingExpectedHint locale =
    pick locale "No open purchase or transfer in transit arrives in your warehouses in the next two weeks." "Ingen åpne innkjøp eller overføringer er på vei til lagrene dine de neste to ukene."


{-| The address names a delivery that is not in the list.
-}
notExpected : Locale -> String
notExpected locale =
    pick locale "This delivery is not waiting for your warehouses. It may have been received already. Pick another one." "Denne leveransen venter ikke på dine lagre. Den kan være mottatt alt. Velg en annen."


pickOne : Locale -> String
pickOne locale =
    pick locale "Choose a purchase or transfer on the left." "Velg et innkjøp eller en overføring til venstre."


expectedNow : Locale -> Int -> String
expectedNow locale n =
    pick locale (counted n "unit" "units" ++ " open") (counted n "enhet åpen" "enheter åpne")


grid : Locale -> String
grid locale =
    pick locale "Lines to receive" "Linjer som skal mottas"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


received : Locale -> String
received locale =
    pick locale "Received now" "Mottatt nå"


damaged : Locale -> String
damaged locale =
    pick locale "Damaged" "Skadet"


bin : Locale -> String
bin locale =
    pick locale "Bin" "Hylleplass"


binForReceipt : Locale -> String
binForReceipt locale =
    pick locale "Bin for the whole receipt" "Hylleplass for hele mottaket"


binHint : Locale -> String
binHint locale =
    pick locale "Used for lines without their own bin." "Brukes for linjer uten egen hylleplass."


scanLabel : Locale -> String
scanLabel locale =
    pick locale "Scan or type a code" "Skann eller skriv en kode"


scanHint : Locale -> String
scanHint locale =
    pick locale "An EAN-13 or a SKU, then Enter: adds 1 to that line." "En EAN-13 eller SKU, så Enter: legger til 1 på linjen."


scanned : Locale -> String -> String
scanned locale title =
    pick locale ("Counted 1 of " ++ title) ("Telte 1 av " ++ title)


unknownCode : Locale -> String -> String
unknownCode locale code =
    pick locale ("No line on this receipt has the code " ++ code ++ ".") ("Ingen linje i dette mottaket har koden " ++ code ++ ".")


overCode : Locale -> String -> String
overCode locale title =
    pick locale ("All expected units of " ++ title ++ " are already counted.") ("Alle ventede enheter av " ++ title ++ " er allerede telt.")


overQuantity : Locale -> String
overQuantity locale =
    pick locale "Scan not counted" "Skanning ikke talt"


tally : Locale -> Int -> Int -> String
tally locale unknown over =
    pick locale (String.fromInt unknown ++ " unknown, " ++ String.fromInt over ++ " over the open quantity") (counted unknown "ukjent" "ukjente" ++ ", " ++ String.fromInt over ++ " over åpen mengde")


note : Locale -> String
note locale =
    pick locale "Note" "Merknad"


noteHint : Locale -> String
noteHint locale =
    pick locale "A manager's reason is required when you receive far above the order." "En leders begrunnelse kreves når du mottar langt over bestillingen."


evidence : Locale -> String
evidence locale =
    pick locale "Evidence files" "Dokumentasjon"


evidenceHint : Locale -> String
evidenceHint locale =
    pick locale "Photos or files; required when any units are damaged." "Bilder eller filer; kreves når enheter er skadet."


post : Locale -> String
post locale =
    pick locale "Post receipt" "Bokfør mottak"


receiveTransfer : Locale -> String
receiveTransfer locale =
    pick locale "Receive transfer" "Motta overføring"


posted : Locale -> String -> String
posted locale title =
    pick locale ("Receipt posted for " ++ title) ("Mottak bokført for " ++ title)


transferReceived : Locale -> String -> String
transferReceived locale title =
    pick locale ("Transfer received: " ++ title) ("Overføring mottatt: " ++ title)


selectedNext : Locale -> String -> String
selectedNext locale title =
    pick locale ("Next: " ++ title) ("Neste: " ++ title)


removeHint : Locale -> String
removeHint locale =
    pick locale "Remove a line you are not receiving now; it comes back when you choose the purchase again." "Fjern en linje du ikke mottar nå; den kommer tilbake når du velger innkjøpet på nytt."


problemLine : Locale -> Int -> String -> String -> String
problemLine locale n field message =
    pick locale ("Line " ++ String.fromInt n ++ ", " ++ field ++ ": " ++ message) ("Linje " ++ String.fromInt n ++ ", " ++ field ++ ": " ++ message)


{-| The reason kept in the history when a transfer is received.
-}
receivedAtDesk : Locale -> String
receivedAtDesk locale =
    pick locale "Received at the receiving desk" "Mottatt i varemottaket"
