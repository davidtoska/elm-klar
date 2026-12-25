module Copy.School exposing
    ( absenceLimit
    , absenceWarn
    , bandCaption
    , bandLabel
    , bellCaption
    , bellFrom
    , bellPeriod
    , bellTo
    , changedByOther
    , datesCaption
    , datesSaved
    , fromYear
    , gradingConsequence
    , gradingQuestion
    , keepOpen
    , loading
    , lockDays
    , nextStep
    , notStarted
    , portalSwitch
    , roomType
    , saveDates
    , saveSettings
    , sectionBands
    , sectionBell
    , sectionRules
    , sectionTerms
    , settingsSaved
    , statusName
    , stepped
    , subtitle
    , termEnds
    , termStarts
    , title
    )

{-| The texts of the school settings screen. A term is a "termin"; its states are planlagt, åpen,
vurdering and avsluttet, as on the close-term screen.
-}

import Klar.Locale as Locale exposing (Locale)


say : Locale -> String -> String -> String
say locale nb en =
    Locale.pick locale { nb = nb, en = en }


roomType : Locale -> String -> String
roomType locale kind =
    case kind of
        "classroom" ->
            say locale "Klasserom" "Classroom"

        "lab" ->
            say locale "Laboratorium" "Laboratory"

        "gym" ->
            say locale "Gymsal" "Gym"

        "music" ->
            say locale "Musikkrom" "Music room"

        "art" ->
            say locale "Formingsrom" "Art room"

        _ ->
            say locale "Aula" "Hall"


title : Locale -> String
title locale =
    say locale "Skoleinnstillinger" "School settings"


subtitle : Locale -> String
subtitle locale =
    say locale "Terminer, timeplanens tider, karakterbånd og fraværsregler." "Terms, the bell schedule, grade bands and absence rules."


loading : Locale -> String
loading locale =
    say locale "Laster …" "Loading …"


saveSettings : Locale -> String
saveSettings locale =
    say locale "Lagre innstillinger" "Save settings"


settingsSaved : Locale -> String
settingsSaved locale =
    say locale "Innstillingene er lagret" "Settings saved"


datesSaved : Locale -> String
datesSaved locale =
    say locale "Datoene er lagret" "Dates saved"


sectionTerms : Locale -> String
sectionTerms locale =
    say locale "Terminer" "Terms"


sectionBell : Locale -> String
sectionBell locale =
    say locale "Timeplanens tider" "Bell schedule"


sectionBands : Locale -> String
sectionBands locale =
    say locale "Karakterbånd" "Grade bands"


sectionRules : Locale -> String
sectionRules locale =
    say locale "Fraværsregler og portal" "Absence rules and portal"


termStarts : Locale -> String
termStarts locale =
    say locale "Starter" "Starts"


termEnds : Locale -> String
termEnds locale =
    say locale "Slutter" "Ends"


saveDates : Locale -> String
saveDates locale =
    say locale "Lagre datoer" "Save dates"


changedByOther : Locale -> String
changedByOther locale =
    say locale
        "Noen andre endret innstillingene mens du skrev. Det du har skrevet, står fortsatt i feltene; resten viser det de lagret. Se over og lagre igjen."
        "Someone else changed the settings while you were typing. What you typed is still in the fields; the rest shows what they saved. Check it and save again."


datesCaption : Locale -> String
datesCaption locale =
    say locale "Datoene kan bare endres mens terminen er planlagt." "The dates can only change while a term is planned."


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "planned" ->
            say locale "Planlagt" "Planned"

        "open" ->
            say locale "Åpen" "Open"

        "grading" ->
            say locale "Vurdering" "Grading"

        _ ->
            say locale "Avsluttet" "Closed"


{-| The button of a step; the third step is taken on the close-term screen.
-}
gradingQuestion : Locale -> String -> String
gradingQuestion locale term =
    say locale ("Starte vurderingen for " ++ term ++ "?") ("Start grading for " ++ term ++ "?")


gradingConsequence : Locale -> String
gradingConsequence locale =
    say locale
        "Lærerne setter standpunkt, og elevlistene i terminen låses: ingen kan meldes på, meldes av eller bytte gruppe. Terminen kan ikke åpnes igjen."
        "Teachers set the final marks, and the rosters of the term are locked: nobody can be enrolled, dropped or moved. The term cannot be opened again."


keepOpen : Locale -> String
keepOpen locale =
    say locale "Behold åpen" "Keep it open"


notStarted : Locale -> String -> String
notStarted locale day =
    say locale ("Vurderingen kan starte når terminen begynner, " ++ day ++ ".") ("Grading can start when the term begins, " ++ day ++ ".")


{-| The title of the message after a step of a term.
-}
stepped : Locale -> String -> String
stepped locale status =
    if status == "grading" then
        say locale "Vurderingen er startet" "Grading started"

    else
        say locale "Terminen er åpnet" "Term opened"


nextStep : Locale -> String -> String
nextStep locale event =
    case event of
        "open" ->
            say locale "Åpne terminen" "Open the term"

        "grading" ->
            say locale "Start vurderingen" "Start grading"

        _ ->
            say locale "Avslutt terminen" "Close the term"


bellCaption : Locale -> String
bellCaption locale =
    say locale "Bare lesing: å endre tidene ville ugyldiggjort timeplanen." "Read only: changing the times would invalidate the timetable."


bellPeriod : Locale -> String
bellPeriod locale =
    say locale "Time" "Period"


bellFrom : Locale -> String
bellFrom locale =
    say locale "Fra" "From"


bellTo : Locale -> String
bellTo locale =
    say locale "Til" "To"


bandCaption : Locale -> String
bandCaption locale =
    say locale "Laveste prosent for hver karakter. Endringer flytter karakterer i vurderingsboken." "The lowest percent for each mark. A change moves marks in the gradebook."


bandLabel : Locale -> String -> String
bandLabel locale mark =
    say locale "Karakter " "Mark " ++ mark


absenceLimit : Locale -> String
absenceLimit locale =
    say locale "Fraværsgrense" "Absence limit"


absenceWarn : Locale -> String
absenceWarn locale =
    say locale "Varselnivå" "Warning level"


fromYear : Locale -> String
fromYear locale =
    say locale "Grensen gjelder fra trinn" "The limit applies from year"


lockDays : Locale -> String
lockDays locale =
    say locale "Dager før fraværslisten låses" "Days before a register locks"


portalSwitch : Locale -> String
portalSwitch locale =
    say locale "Foresattportalen viser løpende snitt" "The guardian portal shows the running average"
