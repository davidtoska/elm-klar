module Copy.TenantEdit exposing (address, billingEmail, cancel, city, conflictTitle, country, intro, name, orgNumber, postalCode, postalCodeNorway, save, saved, tags, theme, timezone, vatId)

{-| The texts of Edit tenant, in both languages (COMMON 1.13).
-}

import Klar.Locale as Locale exposing (Locale)


intro : Locale -> String
intro locale =
    Locale.pick locale { nb = "Endringer lagres med versjonen du leste. Har noen andre lagret i mellomtiden, velger du hva som gjelder.", en = "Changes are saved against the version you read. If someone else saved meanwhile, you choose what wins." }


name : Locale -> String
name locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


billingEmail : Locale -> String
billingEmail locale =
    Locale.pick locale { nb = "Faktura-e-post", en = "Billing email" }


country : Locale -> String
country locale =
    Locale.pick locale { nb = "Land", en = "Country" }


orgNumber : Locale -> String
orgNumber locale =
    Locale.pick locale { nb = "Organisasjonsnummer", en = "Organisation number" }


vatId : Locale -> String
vatId locale =
    Locale.pick locale { nb = "MVA-nummer", en = "VAT id" }


address : Locale -> String
address locale =
    Locale.pick locale { nb = "Gateadresse", en = "Street address" }


postalCodeNorway : Locale -> String
postalCodeNorway locale =
    Locale.pick locale { nb = "Et norsk postnummer har fire sifre", en = "A Norwegian postal code has four digits" }


postalCode : Locale -> String
postalCode locale =
    Locale.pick locale { nb = "Postnummer", en = "Postal code" }


city : Locale -> String
city locale =
    Locale.pick locale { nb = "Poststed", en = "City" }


timezone : Locale -> String
timezone locale =
    Locale.pick locale { nb = "Tidssone", en = "Time zone" }


theme : Locale -> String
theme locale =
    Locale.pick locale { nb = "Tema", en = "Theme" }


tags : Locale -> String
tags locale =
    Locale.pick locale { nb = "Merker", en = "Tags" }


save : Locale -> String
save locale =
    Locale.pick locale { nb = "Lagre", en = "Save" }


cancel : Locale -> String
cancel locale =
    Locale.pick locale { nb = "Avbryt", en = "Cancel" }


saved : Locale -> String
saved locale =
    Locale.pick locale { nb = "Organisasjonen er lagret.", en = "Tenant saved." }


conflictTitle : Locale -> String
conflictTitle locale =
    Locale.pick locale { nb = "Endret av noen andre", en = "Changed by someone else" }
