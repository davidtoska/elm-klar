module Copy.TenantNew exposing
    ( back
    , city
    , country
    , create
    , createdText
    , createdTitle
    , currency
    , industry
    , intervalMonth
    , intervalName
    , intervalYear
    , intro
    , linkLabel
    , linkLost
    , name
    , next
    , openTenant
    , orgNumber
    , ownerEmail
    , ownerName
    , perMonth
    , plan
    , planPriceNote
    , postalCode
    , reviewIntro
    , seats
    , slug
    , slugTaken
    , stepLabel
    , stepOrganisation
    , stepOwner
    , stepPlan
    , stepReview
    , stepsLabel
    , street
    , trialDays
    , vatId
    )

{-| The texts of the New tenant wizard, in both languages (COMMON 1.13).
-}

import Klar.Locale as Locale exposing (Locale)


intro : Locale -> String
intro locale =
    Locale.pick locale { nb = "Fire steg: organisasjonen, planen, den første eieren og en gjennomgang. Eieren får en invitasjon.", en = "Four steps: the organisation, the plan, the first owner and a review. The owner gets an invitation." }


stepsLabel : Locale -> String
stepsLabel locale =
    Locale.pick locale { nb = "Steg i ny organisasjon", en = "New tenant steps" }


stepOrganisation : Locale -> String
stepOrganisation locale =
    Locale.pick locale { nb = "Organisasjon", en = "Organisation" }


stepPlan : Locale -> String
stepPlan locale =
    Locale.pick locale { nb = "Plan", en = "Plan" }


stepOwner : Locale -> String
stepOwner locale =
    Locale.pick locale { nb = "Første eier", en = "First owner" }


stepReview : Locale -> String
stepReview locale =
    Locale.pick locale { nb = "Gjennomgang", en = "Review" }


stepLabel : Locale -> Int -> String
stepLabel locale n =
    Locale.pick locale { nb = "Steg " ++ String.fromInt n ++ " av 4", en = "Step " ++ String.fromInt n ++ " of 4" }


name : Locale -> String
name locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


slug : Locale -> String
slug locale =
    Locale.pick locale { nb = "Kortnavn", en = "Short name" }


slugTaken : Locale -> String -> String
slugTaken locale suggestion =
    Locale.pick locale { nb = "Kortnavnet er opptatt. Prøv " ++ suggestion ++ ".", en = "This short name is taken. Try " ++ suggestion ++ "." }


country : Locale -> String
country locale =
    Locale.pick locale { nb = "Land", en = "Country" }


orgNumber : Locale -> String
orgNumber locale =
    Locale.pick locale { nb = "Organisasjonsnummer", en = "Organisation number" }


vatId : Locale -> String
vatId locale =
    Locale.pick locale { nb = "MVA-nummer", en = "VAT id" }


street : Locale -> String
street locale =
    Locale.pick locale { nb = "Gateadresse", en = "Street address" }


postalCode : Locale -> String
postalCode locale =
    Locale.pick locale { nb = "Postnummer", en = "Postal code" }


city : Locale -> String
city locale =
    Locale.pick locale { nb = "Poststed", en = "City" }


industry : Locale -> String
industry locale =
    Locale.pick locale { nb = "Bransje", en = "Industry" }


currency : Locale -> String
currency locale =
    Locale.pick locale { nb = "Valuta", en = "Currency" }


plan : Locale -> String
plan locale =
    Locale.pick locale { nb = "Plan", en = "Plan" }


intervalName : Locale -> String
intervalName locale =
    Locale.pick locale { nb = "Fakturering", en = "Billing" }


intervalMonth : Locale -> String
intervalMonth locale =
    Locale.pick locale { nb = "Månedlig", en = "Monthly" }


intervalYear : Locale -> String
intervalYear locale =
    Locale.pick locale { nb = "Årlig", en = "Yearly" }


seats : Locale -> String
seats locale =
    Locale.pick locale { nb = "Plasser", en = "Seats" }


trialDays : Locale -> String
trialDays locale =
    Locale.pick locale { nb = "Prøvedager (0 til 60)", en = "Trial days (0 to 60)" }


ownerName : Locale -> String
ownerName locale =
    Locale.pick locale { nb = "Eierens navn", en = "Owner name" }


ownerEmail : Locale -> String
ownerEmail locale =
    Locale.pick locale { nb = "Eierens e-post", en = "Owner email" }


perMonth : Locale -> String -> String
perMonth locale price =
    Locale.pick locale { nb = price ++ " per måned", en = price ++ " per month" }


planPriceNote : Locale -> String -> String
planPriceNote locale price =
    Locale.pick locale { nb = "Planpris " ++ price ++ " per måned.", en = "Plan price " ++ price ++ " per month." }


reviewIntro : Locale -> String
reviewIntro locale =
    Locale.pick locale { nb = "Se over før du oppretter. Organisasjonen og eierinvitasjonen lagres sammen.", en = "Check everything before you create. The organisation and the owner invitation are saved together." }


back : Locale -> String
back locale =
    Locale.pick locale { nb = "Tilbake", en = "Back" }


next : Locale -> String
next locale =
    Locale.pick locale { nb = "Neste", en = "Next" }


create : Locale -> String
create locale =
    Locale.pick locale { nb = "Opprett organisasjon", en = "Create tenant" }


{-| The first press created it, but its answer, the only one with the owner's link, never arrived.
-}
linkLost : Locale -> String
linkLost locale =
    Locale.pick locale
        { nb = "Organisasjonen ble opprettet, men svaret med lenken til eieren kom aldri frem, og den vises bare én gang. Åpne organisasjonen fra listen og send invitasjonen til eieren på nytt."
        , en = "The organisation was created, but the answer with the owner's link never arrived, and it is shown only once. Open the organisation from the list and send the owner's invitation again."
        }


createdTitle : Locale -> String -> String
createdTitle locale tenantName =
    Locale.pick locale { nb = tenantName ++ " er opprettet", en = tenantName ++ " is created" }


createdText : Locale -> String
createdText locale =
    Locale.pick locale { nb = "Eieren har en ventende invitasjon. Gi dem denne lenken; den vises bare nå.", en = "The owner has a pending invitation. Give them this link; it is shown only now." }


linkLabel : Locale -> String
linkLabel locale =
    Locale.pick locale { nb = "Invitasjonslenke", en = "Invitation link" }


openTenant : Locale -> String
openTenant locale =
    Locale.pick locale { nb = "Åpne organisasjonen", en = "Open the tenant" }
