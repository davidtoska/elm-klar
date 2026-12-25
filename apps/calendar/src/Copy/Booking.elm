module Copy.Booking exposing (active, activeHelp, after, askDelete, back, before, bookings, changedElsewhere, confirmDelete, created, daysAhead, daysAheadHelp, deleteHelp, deletePage, deleted, description, descriptionHelp, details, duration, edit, email, everybody, filters, form, held, history, historyLine, isBooked, isCancelled, isPast, keep, lengthOf, limit, limitHelp, limitOf, link, linkHelp, listSubtitle, listTitle, mine, minutes, minutesHelp, new, next, noBookings, noHistory, noMatch, noNotice, noPages, noPagesHelp, noRoom, note, notice, noticeHelp, noticeOf, openPage, owner, ownerLeft, period, previous, recent, review, reviewHelp, room, roomHelp, roomProblem, rules, save, saved, search, searchBookings, showSaved, slug, slugHelp, slugLabel, slugShape, status, step, stepHelp, steps, times, timesHelp, title, titleHelp, turned, unitless, upcoming, weekly, when, whereHelp, where_, who, zone, zoneHelp)

{-| The texts of booking pages as their owner keeps them, in English and Norwegian (E1).
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb l =
    Locale.pick l { en = en, nb = nb }


listTitle : Locale -> String
listTitle =
    t "Booking pages" "Bestillingssider"


listSubtitle : Locale -> String
listSubtitle =
    t "Let people without an account book a time with you" "La folk uten konto bestille en tid hos deg"


new : Locale -> String
new =
    t "New booking page" "Ny bestillingsside"


edit : Locale -> String
edit =
    t "Edit" "Rediger"


back : Locale -> String
back =
    t "All booking pages" "Alle bestillingssider"


filters : Locale -> String
filters =
    t "Filters of the booking pages" "Filtre for bestillingssidene"


search : Locale -> String
search =
    t "Search title, address or owner" "Søk på tittel, adresse eller eier"


noPages : Locale -> String
noPages =
    t "No booking pages yet" "Ingen bestillingssider ennå"


noPagesHelp : Locale -> String
noPagesHelp =
    t "Make a page with the times you offer, and send its link." "Lag en side med tidene du tilbyr, og send lenken."


noMatch : Locale -> String
noMatch =
    t "No booking pages match" "Ingen bestillingssider passer"


owner : Locale -> String
owner =
    t "Owner" "Eier"


mine : Locale -> String
mine =
    t "Mine" "Mine"


everybody : Locale -> String
everybody =
    t "Everybody's" "Alles"


active : Locale -> String
active =
    t "Open for booking" "Åpen for bestilling"


activeHelp : Locale -> String -> String
activeHelp l name =
    t ("Open for booking: " ++ name) ("Åpen for bestilling: " ++ name) l


turned : Locale -> Bool -> String -> String
turned l on name =
    if on then
        t (name ++ " is open for booking") (name ++ " er åpen for bestilling") l

    else
        t (name ++ " is closed; what is booked stands") (name ++ " er stengt; det som er bestilt, står ved lag") l


title : Locale -> String
title =
    t "Title" "Tittel"


titleHelp : Locale -> String
titleHelp =
    t "What visitors see, such as \"30 min intro\"" "Det de besøkende ser, som «30 min introduksjon»"


slugLabel : Locale -> String
slugLabel =
    t "Address" "Adresse"


{-| The same words as the server's.
-}
slugShape : Locale -> String
slugShape =
    t "Use 3 to 40 small letters (a to z), digits and hyphens." "Bruk 3 til 40 små bokstaver (a til z), sifre og bindestreker."


{-| In place of the switch: the page is closed, whatever its owner chose.
-}
ownerLeft : Locale -> String
ownerLeft =
    t "Closed: the owner is not active" "Stengt: eieren er ikke aktiv"


slugHelp : Locale -> String -> String
slugHelp l example =
    t "The end of the link: " "Slutten av lenken: " l ++ example


slug : String -> String
slug text =
    "/" ++ text


description : Locale -> String
description =
    t "Description" "Beskrivelse"


descriptionHelp : Locale -> String
descriptionHelp =
    t "Shown above the times" "Vises over tidene"


where_ : Locale -> String
where_ =
    t "Where" "Hvor"


whereHelp : Locale -> String
whereHelp =
    t "Such as \"Video call\" or an address" "Som «Videosamtale» eller en adresse"


room : Locale -> String
room =
    t "Room" "Rom"


roomHelp : Locale -> String
roomHelp =
    t "Booked with each time; only times when it is free are offered" "Bestilles med hver tid; bare tider der det er ledig, tilbys"


noRoom : Locale -> String
noRoom =
    t "No room" "Uten rom"


roomProblem : Locale -> String
roomProblem =
    t "The room can no longer be booked without asking, or is out of use, so visitors see no times. Choose another room." "Rommet kan ikke lenger bestilles uten å spørre, eller er ute av bruk, så de besøkende ser ingen tider. Velg et annet rom."


zone : Locale -> String
zone =
    t "Time zone" "Tidssone"


zoneHelp : Locale -> String
zoneHelp =
    t "The clock of the times below; visitors see them on their own" "Klokken for tidene under; besøkende ser dem på sin egen"


times : Locale -> String
times =
    t "Times you offer" "Tider du tilbyr"


timesHelp : Locale -> String
timesHelp =
    t "Your own meetings, days away and public holidays are left out by themselves. Several rows on one day make a break." "Dine egne møter, fraværsdager og helligdager utelates av seg selv. Flere rader på samme dag gir en pause."


weekly : Locale -> String
weekly =
    t "Every week" "Hver uke"


duration : Locale -> String
duration =
    t "Length (minutes)" "Lengde (minutter)"


lengthOf : Locale -> String
lengthOf =
    t "Length" "Lengde"


step : Locale -> String
step =
    t "A time starts every (minutes)" "En tid starter hvert (minutter)"


stepHelp : Locale -> String
stepHelp =
    t "The same as the length gives times one after the other" "Det samme som lengden gir tider etter hverandre"


before : Locale -> String
before =
    t "Free before (minutes)" "Fri før (minutter)"


after : Locale -> String
after =
    t "Free after (minutes)" "Fri etter (minutter)"


notice : Locale -> String
notice =
    t "Shortest notice" "Korteste varsel"


noticeHelp : Locale -> String
noticeHelp =
    t "How long before the time it can be booked" "Hvor lenge før tiden den kan bestilles"


noNotice : Locale -> String
noNotice =
    t "None" "Ingen"


{-| "4 hours", "2 days"; what is neither is in minutes.
-}
noticeOf : Locale -> Int -> String
noticeOf l n =
    if n == 0 then
        noNotice l

    else if modBy 1440 n == 0 then
        counted l (n // 1440) ( "day", "dag" ) ( "days", "dager" )

    else if modBy 60 n == 0 then
        counted l (n // 60) ( "hour", "time" ) ( "hours", "timer" )

    else
        minutes l n


minutes : Locale -> Int -> String
minutes l n =
    counted l n ( "minute", "minutt" ) ( "minutes", "minutter" )


minutesHelp : Locale -> String
minutesHelp =
    t "5 to 480" "5 til 480"


counted : Locale -> Int -> ( String, String ) -> ( String, String ) -> String
counted l n ( oneEn, oneNb ) ( otherEn, otherNb ) =
    Format.int l n
        ++ " "
        ++ (if n == 1 then
                t oneEn oneNb l

            else
                t otherEn otherNb l
           )


daysAhead : Locale -> String
daysAhead =
    t "Days ahead" "Dager fram"


daysAheadHelp : Locale -> String
daysAheadHelp =
    t "How far ahead it can be booked, 180 at the most" "Hvor langt fram den kan bestilles, høyst 180"


period : Locale -> Int -> String
period l n =
    counted l n ( "day", "dag" ) ( "days", "dager" )


limit : Locale -> String
limit =
    t "Most in a day" "Flest på en dag"


limitHelp : Locale -> String
limitHelp =
    t "0 is no limit" "0 er ingen grense"


limitOf : Locale -> Int -> String
limitOf l n =
    if n == 0 then
        t "No limit" "Ingen grense" l

    else
        Format.int l n


{-| The steps of the wizard.
-}
steps : { page : Locale -> String, times : Locale -> String, rules : Locale -> String, review : Locale -> String }
steps =
    { page = t "Page" "Siden", times = times, rules = rules, review = review }


rules : Locale -> String
rules =
    t "Rules" "Regler"


review : Locale -> String
review =
    t "Check and save" "Se over og lagre"


reviewHelp : Locale -> { new : Bool } -> String
reviewHelp l page =
    if page.new then
        t "Is this right? The page is open for booking as soon as it is saved." "Stemmer dette? Siden er åpen for bestilling så snart den er lagret." l

    else
        t "Is this right? What is booked already is not changed." "Stemmer dette? Det som allerede er bestilt, endres ikke." l


form : Locale -> String
form =
    t "Steps of the booking page" "Stegene for bestillingssiden"


next : Locale -> String
next =
    t "Next" "Neste"


previous : Locale -> String
previous =
    t "Back" "Tilbake"


save : Locale -> String
save =
    t "Save page" "Lagre siden"


created : Locale -> String -> String
created l name =
    t (name ++ " is ready; send its link") (name ++ " er klar; send lenken") l


saved : Locale -> String -> String
saved l name =
    t (name ++ " is saved") (name ++ " er lagret") l


changedElsewhere : Locale -> String
changedElsewhere =
    t "The page was changed in another window while you were here. Save again to use what you have typed, or show what is saved." "Siden ble endret i et annet vindu mens du var her. Lagre på nytt for å bruke det du har skrevet, eller vis det som er lagret."


showSaved : Locale -> String
showSaved =
    t "Show what is saved" "Vis det som er lagret"


openPage : Locale -> String
openPage =
    t "Open as a visitor" "Åpne som besøkende"


link : Locale -> String
link =
    t "Link to send" "Lenke å sende"


linkHelp : Locale -> String
linkHelp =
    t "Whoever has the link can book, without an account" "Den som har lenken, kan bestille, uten konto"


details : Locale -> String
details =
    t "What is offered" "Det som tilbys"


upcoming : Locale -> String
upcoming =
    t "Coming bookings" "Kommende bestillinger"


recent : Locale -> String
recent =
    t "Booked in the last 30 days" "Bestilt de siste 30 dagene"


held : Locale -> String
held =
    t "Held" "Gjennomført"


bookings : Locale -> String
bookings =
    t "Bookings" "Bestillinger"


searchBookings : Locale -> String
searchBookings =
    t "Filters of the bookings" "Filtre for bestillingene"


noBookings : Locale -> String
noBookings =
    t "Nobody has booked yet" "Ingen har bestilt ennå"


when : Locale -> String
when =
    t "When" "Når"


email : Locale -> String
email =
    t "Email" "E-post"


note : Locale -> String
note =
    t "What it is about" "Hva det gjelder"


{-| The name of a field without the unit it is typed in, where the value has its own.
-}
unitless : String -> String
unitless text =
    String.split " (" text |> List.head |> Maybe.withDefault text


who : Locale -> String
who =
    t "Who" "Hvem"


status : Locale -> String
status =
    t "Status" "Status"


isBooked : Locale -> String
isBooked =
    t "Coming" "Kommer"


isPast : Locale -> String
isPast =
    t "Past" "Over"


isCancelled : Locale -> String
isCancelled =
    t "Cancelled" "Avlyst"


history : Locale -> String
history =
    t "What has happened" "Det som har skjedd"


noHistory : Locale -> String
noHistory =
    t "Nothing yet" "Ingenting ennå"


{-| A line of the history: the visitor's is "Ingrid Aas booked 10 March 09:00".
-}
historyLine : Locale -> { action : String, guest : String, user : String, at : String } -> String
historyLine l change =
    case change.action of
        "booking.create" ->
            change.guest ++ t " booked " " bestilte " l ++ change.at

        "booking.move" ->
            change.guest ++ t " moved to " " flyttet til " l ++ change.at

        "booking.cancel" ->
            change.guest ++ t " cancelled " " avlyste " l ++ change.at

        "booking.page.create" ->
            change.user ++ t " made the page" " laget siden" l

        "booking.page.open" ->
            change.user ++ t " opened the page" " åpnet siden" l

        "booking.page.close" ->
            change.user ++ t " closed the page" " stengte siden" l

        _ ->
            change.user ++ t " changed the page" " endret siden" l


deletePage : Locale -> String
deletePage =
    t "Delete" "Slett"


askDelete : Locale -> String -> String
askDelete l name =
    t ("Delete " ++ name ++ "?") ("Slette " ++ name ++ "?") l


deleteHelp : Locale -> String
deleteHelp =
    t "The link stops working. Meetings that were held stay in the calendar. A page with coming bookings cannot be deleted; close it instead." "Lenken slutter å virke. Møter som er holdt, blir i kalenderen. En side med kommende bestillinger kan ikke slettes; steng den i stedet."


confirmDelete : Locale -> String
confirmDelete =
    t "Delete the page" "Slett siden"


keep : Locale -> String
keep =
    t "Keep it" "Behold den"


deleted : Locale -> String -> String
deleted l name =
    t (name ++ " is deleted") (name ++ " er slettet") l
