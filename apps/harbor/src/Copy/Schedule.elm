module Copy.Schedule exposing
    ( access
    , booked
    , calendar
    , cancelBooking
    , cancelled
    , changedElsewhere
    , chooseResource
    , chooseResourceError
    , chooseWork
    , chooseWorkError
    , close
    , day
    , done
    , earliest
    , firstTime
    , hours
    , hoursError
    , hoursHint
    , hoursUnit
    , intro
    , introRead
    , missingTime
    , month
    , moveBooking
    , moved
    , next
    , nothingWaits
    , nothingWaitsHint
    , ofHours
    , onDay
    , openWork
    , perHours
    , plan
    , previous
    , reason
    , reasonError
    , reasonHint
    , reasonHintManager
    , refused
    , repeated
    , resource
    , resources
    , resourcesHint
    , save
    , schedule
    , scheduleIt
    , scheduleNamed
    , scheduleWork
    , secondTime
    , span
    , start
    , startError
    , startHint
    , toSchedule
    , today
    , workItem
    , workWeek
    )

{-| The texts of the schedule (H29): the backlog, the grid of teams and vans, and the booking dialog.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


schedule : Locale -> String
schedule locale =
    pick locale "Schedule" "Tidsplan"


intro : Locale -> String
intro locale =
    pick locale "Drag in the grid to book the chosen work, or press Schedule on a job. The server checks the team, the site and the goods." "Dra i planen for å bestille det valgte arbeidet, eller trykk Planlegg på en jobb. Serveren sjekker laget, stedet og varene."


introRead : Locale -> String
introRead locale =
    pick locale "What the teams and vans do, and what waits for a time." "Hva lagene og bilene gjør, og hva som venter på en tid."


toSchedule : Locale -> String
toSchedule locale =
    pick locale "To schedule" "Skal planlegges"


calendar : Locale -> String
calendar locale =
    pick locale "Days with bookings" "Dager med bestillinger"


plan : Locale -> String
plan locale =
    pick locale "Plan" "Plan"


previous : Locale -> String
previous locale =
    pick locale "Previous" "Forrige"


next : Locale -> String
next locale =
    pick locale "Next" "Neste"


today : Locale -> String
today locale =
    pick locale "Today" "I dag"


span : Locale -> String
span locale =
    pick locale "Show" "Vis"


day : Locale -> String
day locale =
    pick locale "Day" "Dag"


workWeek : Locale -> String
workWeek locale =
    pick locale "Work week" "Arbeidsuke"


month : Locale -> String
month locale =
    pick locale "Month" "Måned"


resources : Locale -> String
resources locale =
    pick locale "Teams and vans" "Lag og biler"


resourcesHint : Locale -> String
resourcesHint locale =
    pick locale "At most eight at a time." "Høyst åtte om gangen."


scheduleIt : Locale -> String
scheduleIt locale =
    pick locale "Schedule" "Planlegg"


nothingWaits : Locale -> String
nothingWaits locale =
    pick locale "Nothing waits for a time" "Ingenting venter på en tid"


nothingWaitsHint : Locale -> String
nothingWaitsHint locale =
    pick locale "New installations and cancelled bookings come here." "Nye monteringer og avbestilt arbeid kommer hit."


hoursUnit : Locale -> String
hoursUnit locale =
    pick locale "h" "t"


scheduleWork : Locale -> String
scheduleWork locale =
    pick locale "Schedule work item" "Planlegg arbeid"


moveBooking : Locale -> String
moveBooking locale =
    pick locale "Move booking" "Flytt bestilling"


workItem : Locale -> String
workItem locale =
    pick locale "Work item" "Arbeid"


chooseWork : Locale -> String
chooseWork locale =
    pick locale "Choose a job" "Velg en jobb"


resource : Locale -> String
resource locale =
    pick locale "Team or van" "Lag eller bil"


chooseResource : Locale -> String
chooseResource locale =
    pick locale "Choose a team or van" "Velg lag eller bil"


start : Locale -> String
start locale =
    pick locale "Start" "Start"


startHint : Locale -> String
startHint locale =
    pick locale "In the organisation's time zone." "I organisasjonens tidssone."


hours : Locale -> String
hours locale =
    pick locale "Duration" "Varighet"


hoursHint : Locale -> String
hoursHint locale =
    pick locale "From half an hour." "Fra en halv time."


repeated : Locale -> String
repeated locale =
    pick locale "The clock is put back that night: which hour?" "Klokken stilles tilbake den natten: hvilken time?"


firstTime : Locale -> String
firstTime locale =
    pick locale "The first (summer time)" "Den første (sommertid)"


secondTime : Locale -> String
secondTime locale =
    pick locale "The second (standard time)" "Den andre (normaltid)"


reason : Locale -> String
reason locale =
    pick locale "Reason" "Årsak"


reasonHint : Locale -> String
reasonHint locale =
    pick locale "Needed to cancel a booking." "Trengs for å avbestille."


reasonHintManager : Locale -> String
reasonHintManager locale =
    pick locale "Needed to cancel a booking, or to book on a holiday or outside the working hours." "Trengs for å avbestille, eller for å bestille på en helligdag eller utenfor arbeidstiden."


save : Locale -> String
save locale =
    pick locale "Save booking" "Lagre bestilling"


cancelBooking : Locale -> String
cancelBooking locale =
    pick locale "Cancel booking" "Avbestill"


close : Locale -> String
close locale =
    pick locale "Close" "Lukk"


openWork : Locale -> String
openWork locale =
    pick locale "Open the work item" "Åpne arbeidet"


chooseWorkError : Locale -> String
chooseWorkError locale =
    pick locale "Choose what to schedule." "Velg hva som skal planlegges."


chooseResourceError : Locale -> String
chooseResourceError locale =
    pick locale "Choose a team or a van." "Velg et lag eller en bil."


startError : Locale -> String
startError locale =
    pick locale "Give a date and a time." "Oppgi dato og klokkeslett."


hoursError : Locale -> String
hoursError locale =
    pick locale "Give at least half an hour." "Oppgi minst en halv time."


missingTime : Locale -> String
missingTime locale =
    pick locale "This time does not exist: the clock is put forward that night. Choose an earlier or a later time." "Dette klokkeslettet finnes ikke: klokken stilles frem den natten. Velg et tidligere eller senere tidspunkt."


reasonError : Locale -> String
reasonError locale =
    pick locale "Say why the booking is cancelled." "Si hvorfor bestillingen avbestilles."


refused : Locale -> String
refused locale =
    pick locale "The booking was not changed" "Bestillingen ble ikke endret"


changedElsewhere : Locale -> String
changedElsewhere locale =
    pick locale "Someone else changed this work item. The plan is loaded again; try once more." "Noen andre endret dette arbeidet. Planen er hentet på nytt; prøv en gang til."


done : Locale -> String
done locale =
    pick locale "Done" "Utført"


booked : Locale -> String -> String
booked locale title =
    pick locale (title ++ " is booked.") (title ++ " er bestilt.")


moved : Locale -> String -> String
moved locale title =
    pick locale (title ++ " is moved.") (title ++ " er flyttet.")


cancelled : Locale -> String -> String
cancelled locale title =
    pick locale ("The booking of " ++ title ++ " is cancelled.") ("Bestillingen av " ++ title ++ " er avbestilt.")


scheduleNamed : Locale -> String -> String
scheduleNamed locale title =
    pick locale ("Schedule " ++ title) ("Planlegg " ++ title)


perHours : Locale -> Int -> String
perHours locale count =
    pick locale ("about " ++ String.fromInt count ++ " h") ("omtrent " ++ String.fromInt count ++ " t")


earliest : Locale -> String -> String
earliest locale date =
    pick locale ("goods on " ++ date) ("varene kommer " ++ date)


access : Locale -> String -> String
access locale window =
    pick locale ("access " ++ window) ("adgang " ++ window)


{-| The caption of a utilisation figure: the working hours the booked ones are a part of.
-}
ofHours : Locale -> String -> String -> String
ofHours locale total share =
    pick locale ("of " ++ total ++ " h, " ++ share) ("av " ++ total ++ " t, " ++ share)


onDay : Locale -> Int -> String
onDay locale count =
    if count == 1 then
        pick locale "1 booking" "1 bestilling"

    else
        pick locale (String.fromInt count ++ " bookings") (String.fromInt count ++ " bestillinger")
