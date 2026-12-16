module Copy.Endpoint exposing
    ( backLabel
    , factBehaviour
    , factCreated
    , factDescription
    , factEvents
    , factLastDelivery
    , factOldSecret
    , factSecret
    , factStatus
    , factUrl
    , intro
    , keepOld
    , rollConfirm
    , rollDone
    , rollLabel
    , rollMessage
    , rollQuestion
    , sendTest
    , tabDeliveries
    , tabOverview
    , tabsLabel
    , testBusy
    , testIntro
    , testPayload
    , testResult
    , testTitle
    , testType
    )

import Klar.Locale as Locale exposing (Locale)


intro : Locale -> String
intro locale =
    Locale.pick locale
        { nb = "Helse, signeringshemmelighet og leveringer for ett endepunkt. Mottakeren er simulert."
        , en = "Health, signing secret and deliveries of one endpoint. The receiver is simulated."
        }


backLabel : Locale -> String
backLabel locale =
    Locale.pick locale { nb = "Endepunkter", en = "Endpoints" }


tabsLabel : Locale -> String
tabsLabel locale =
    Locale.pick locale { nb = "Endepunktet", en = "The endpoint" }


tabOverview : Locale -> String
tabOverview locale =
    Locale.pick locale { nb = "Oversikt", en = "Overview" }


tabDeliveries : Locale -> String
tabDeliveries locale =
    Locale.pick locale { nb = "Leveringer", en = "Deliveries" }


factUrl : Locale -> String
factUrl locale =
    Locale.pick locale { nb = "Adresse", en = "Address" }


factDescription : Locale -> String
factDescription locale =
    Locale.pick locale { nb = "Beskrivelse", en = "Description" }


factEvents : Locale -> String
factEvents locale =
    Locale.pick locale { nb = "Hendelser", en = "Events" }


factStatus : Locale -> String
factStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


factBehaviour : Locale -> String
factBehaviour locale =
    Locale.pick locale { nb = "Demo: simulert mottaker", en = "Demo: simulated receiver" }


factCreated : Locale -> String
factCreated locale =
    Locale.pick locale { nb = "Opprettet", en = "Created" }


factLastDelivery : Locale -> String
factLastDelivery locale =
    Locale.pick locale { nb = "Siste levering", en = "Last delivery" }


factSecret : Locale -> String
factSecret locale =
    Locale.pick locale { nb = "Signeringshemmelighet", en = "Signing secret" }


factOldSecret : Locale -> String
factOldSecret locale =
    Locale.pick locale { nb = "Den gamle hemmeligheten virker til", en = "The old secret works until" }


rollLabel : Locale -> String
rollLabel locale =
    Locale.pick locale { nb = "Roter hemmelighet", en = "Roll secret" }


rollQuestion : Locale -> String
rollQuestion locale =
    Locale.pick locale { nb = "Rotere signeringshemmeligheten?", en = "Roll the signing secret?" }


rollMessage : Locale -> String
rollMessage locale =
    Locale.pick locale
        { nb = "En ny hemmelighet lages og vises én gang. Mottakeren må bruke den nye for å bekrefte signaturer."
        , en = "A new secret is made and shown once. The receiver must use the new one to verify signatures."
        }


keepOld : Locale -> String
keepOld locale =
    Locale.pick locale { nb = "La den gamle virke i 24 timer", en = "Keep the old secret valid for 24 hours" }


rollConfirm : Locale -> String
rollConfirm locale =
    Locale.pick locale { nb = "Roter", en = "Roll" }


rollDone : Locale -> String
rollDone locale =
    Locale.pick locale { nb = "Hemmeligheten er rotert.", en = "The secret was rolled." }


sendTest : Locale -> String
sendTest locale =
    Locale.pick locale { nb = "Send testhendelse", en = "Send test event" }


testTitle : Locale -> String
testTitle locale =
    sendTest locale


testIntro : Locale -> String
testIntro locale =
    Locale.pick locale
        { nb = "Velg en av endepunktets hendelsestyper. Eksempelinnholdet sendes til den simulerte mottakeren nå."
        , en = "Choose one of the endpoint's event types. Its example payload is sent to the simulated receiver now."
        }


testType : Locale -> String
testType locale =
    Locale.pick locale { nb = "Hendelsestype", en = "Event type" }


testPayload : Locale -> String
testPayload locale =
    Locale.pick locale { nb = "Eksempelinnhold", en = "Example payload" }


testBusy : Locale -> String
testBusy locale =
    Locale.pick locale { nb = "Sender...", en = "Sending..." }


testResult : Locale -> { code : Int, ms : Int, error : String } -> String
testResult locale r =
    if r.code == 0 then
        Locale.pick locale { nb = "Ingen svar: " ++ r.error ++ " etter " ++ String.fromInt r.ms ++ " ms.", en = "No answer: " ++ r.error ++ " after " ++ String.fromInt r.ms ++ " ms." }

    else
        Locale.pick locale { nb = "Mottakeren svarte " ++ String.fromInt r.code ++ " på " ++ String.fromInt r.ms ++ " ms.", en = "The receiver answered " ++ String.fromInt r.code ++ " in " ++ String.fromInt r.ms ++ " ms." }
