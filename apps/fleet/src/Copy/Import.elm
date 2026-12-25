module Copy.Import exposing (commit, commitTitle, counts, done, more, status, word)

{-| The texts of the CSV import (plan screen 6), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "title" ->
            pick locale "Importer ordrer" "Import orders"

        "shipper" ->
            pick locale "Avsender" "Shipper"

        "shipperHint" ->
            pick locale "Kunden ordrene hører til. Nye adresser legges i kundens depot." "The customer the orders belong to. New addresses are placed in the customer's depot."

        "searchShipper" ->
            pick locale "Søk etter kunde" "Search for a customer"

        "file" ->
            pick locale "CSV-fil" "CSV file"

        "fileHint" ->
            pick locale "Én fil på inntil 2 MB og 2 000 rader, lagret som CSV UTF-8. Skilletegnet kan være komma eller semikolon, og overskriftene kan være norske eller engelske." "One file of up to 2 MB and 2,000 rows, saved as CSV UTF-8. The separator may be a comma or a semicolon, and the headers may be English or Norwegian."

        "chooseShipper" ->
            pick locale "Velg avsender først." "Choose the shipper first."

        "template" ->
            pick locale "Last ned mal" "Download the template"

        "history" ->
            pick locale "Tidligere importer" "Earlier imports"

        "noHistory" ->
            pick locale "Ingen filer er importert ennå" "No file has been imported yet"

        "noHistoryBody" ->
            pick locale "Velg avsender og fil ovenfor for å starte." "Choose a shipper and a file above to start."

        "stepFile" ->
            pick locale "Velg fil" "Choose a file"

        "stepCheck" ->
            pick locale "Kontroller radene" "Check the rows"

        "stepDone" ->
            pick locale "Importert" "Imported"

        "stepDiscarded" ->
            pick locale "Forkastet" "Discarded"

        "steps" ->
            pick locale "Import trinn for trinn" "Import step by step"

        "status" ->
            pick locale "Status" "Status"

        "rows" ->
            pick locale "Rader" "Rows"

        "valid" ->
            pick locale "Klare" "Ready"

        "problems" ->
            pick locale "Med problemer" "With problems"

        "newAddresses" ->
            pick locale "Nye adresser" "New addresses"

        "orders" ->
            pick locale "Ordrer" "Orders"

        "by" ->
            pick locale "Importert av" "Uploaded by"

        "at" ->
            pick locale "Tidspunkt" "Time"

        "problemRows" ->
            pick locale "Rader som må rettes" "Rows to correct"

        "problemHint" ->
            pick locale "Rett cellene her og lagre, så kontrolleres filen på nytt. Du kan lime inn fra et regneark." "Correct the cells here and save: the file is then checked again. You can paste from a spreadsheet."

        "problemsLeft" ->
            pick locale "Rader som ikke ble importert" "Rows that were not imported"

        "validRows" ->
            pick locale "Rader som er klare" "Rows that are ready"

        "importedRows" ->
            pick locale "Importerte rader" "Imported rows"

        "noValid" ->
            pick locale "Ingen rader er klare ennå" "No row is ready yet"

        "noValidBody" ->
            pick locale "Rett radene ovenfor og lagre." "Correct the rows above and save."

        "searchRows" ->
            pick locale "Søk i radene" "Search the rows"

        "save" ->
            pick locale "Lagre og kontroller på nytt" "Save and check again"

        "saved" ->
            pick locale "Rettingene er lagret og radene kontrollert på nytt." "The corrections are saved and the rows checked again."

        "download" ->
            pick locale "Last ned radene med problemer" "Download the rows with problems"

        "discard" ->
            pick locale "Forkast" "Discard"

        "discardTitle" ->
            pick locale "Forkaste importen?" "Discard this import?"

        "discardBody" ->
            pick locale "Filen blir stående i historikken, men ingen ordrer opprettes." "The file stays in the history, but no orders are created."

        "discarded" ->
            pick locale "Importen er forkastet. Ingen ordrer ble opprettet." "The import was discarded. No orders were created."

        "unsaved" ->
            pick locale "Lagre rettingene før du importerer." "Save your corrections before you import."

        "showOrders" ->
            pick locale "Vis ordrene" "Show the orders"

        "another" ->
            pick locale "Importer en fil til" "Import another file"

        "line" ->
            pick locale "Linje" "Line"

        "recipientName" ->
            pick locale "Mottaker" "Recipient"

        "recipientPhone" ->
            pick locale "Telefon" "Phone"

        "street" ->
            pick locale "Gateadresse" "Street"

        "postalCode" ->
            pick locale "Postnummer" "Postal code"

        "dueOn" ->
            pick locale "Leveringsdato" "Due"

        "windowFrom" ->
            pick locale "Vindu fra" "Window from"

        "windowTo" ->
            pick locale "Vindu til" "Window to"

        "window" ->
            pick locale "Vindu" "Window"

        "weight" ->
            pick locale "Vekt (kg)" "Weight (kg)"

        "volume" ->
            pick locale "Volum (l)" "Volume (l)"

        "parcels" ->
            pick locale "Kolli" "Parcels"

        "cooled" ->
            pick locale "Kjølt" "Cooled"

        "price" ->
            pick locale "Pris (kr)" "Price (kr)"

        "reference" ->
            pick locale "Referanse" "Reference"

        "instructions" ->
            pick locale "Instruks" "Instructions"

        "address" ->
            pick locale "Adresse" "Address"

        "new" ->
            pick locale "ny" "new"

        "yes" ->
            pick locale "Ja" "Yes"

        "no" ->
            pick locale "Nei" "No"

        "chip" ->
            pick locale "Fra import" "From import"

        "chipRemove" ->
            pick locale "Fjern importfilter" "Remove import filter"

        _ ->
            key


status : Locale -> String -> String
status locale code =
    case code of
        "parsed" ->
            pick locale "Til kontroll" "To check"

        "committed" ->
            pick locale "Importert" "Imported"

        "discarded" ->
            pick locale "Forkastet" "Discarded"

        _ ->
            code


orders : Locale -> Int -> String
orders locale n =
    if n == 1 then
        pick locale "1 ordre" "1 order"

    else
        String.fromInt n ++ pick locale " ordrer" " orders"


commit : Locale -> Int -> String
commit locale n =
    pick locale "Importer " "Import " ++ orders locale n


commitTitle : Locale -> Int -> String
commitTitle locale n =
    commit locale n ++ "?"


{-| What the confirmation says will happen, and what will not.
-}
counts : Locale -> { new : Int, left : Int } -> String
counts locale { new, left } =
    String.join " "
        (List.filterMap identity
            [ Just (pick locale "Ordrene blir nye, uplanlagte ordrer." "The orders become new, unplanned orders.")
            , if new > 0 then
                Just (pick locale ("Nye adresser som opprettes: " ++ String.fromInt new ++ ".") ("New addresses created: " ++ String.fromInt new ++ "."))

              else
                Nothing
            , if left > 0 then
                Just (pick locale ("Rader med problemer som ikke importeres: " ++ String.fromInt left ++ ".") ("Rows with problems that are not imported: " ++ String.fromInt left ++ "."))

              else
                Nothing
            , Just (pick locale "En fil kan bare importeres én gang." "A file can be imported only once.")
            ]
        )


{-| The end of a list that shows only the first rows.
-}
more : Locale -> Int -> String
more locale n =
    pick locale "og " "and "
        ++ Copy.count locale n "rad til." "rader til." "more row." "more rows."
        ++ pick locale " Last ned radene for å se alle." " Download the rows to see them all."


done : Locale -> Int -> String
done locale n =
    pick locale (orders locale n ++ " er importert.") (orders locale n ++ " imported.")
