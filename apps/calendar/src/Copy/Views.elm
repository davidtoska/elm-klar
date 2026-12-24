module Copy.Views exposing (agenda, calendarsAndDates, day, month, nextDay, nextDays, nextMonth, nextThree, nextWeek, previousDay, previousDays, previousMonth, previousThree, previousWeek, threeDays, today, view, week, workWeek)

{-| The names of the calendar's views and of the buttons that move between days, weeks and months,
in English and Norwegian.
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb l =
    Locale.pick l { en = en, nb = nb }


today : Locale -> String
today =
    t "Today" "I dag"


day : Locale -> String
day =
    t "Day" "Dag"


workWeek : Locale -> String
workWeek =
    t "Work week" "Arbeidsuke"


week : Locale -> String
week =
    t "Week" "Uke"


month : Locale -> String
month =
    t "Month" "Måned"


agenda : Locale -> String
agenda =
    t "Agenda" "Agenda"


view : Locale -> String
view =
    t "View" "Visning"


previousDay : Locale -> String
previousDay =
    t "Previous day" "Forrige dag"


previousWeek : Locale -> String
previousWeek =
    t "Previous week" "Forrige uke"


previousMonth : Locale -> String
previousMonth =
    t "Previous month" "Forrige måned"


previousThree : Locale -> String
previousThree =
    t "Previous 3 days" "Forrige 3 dager"


nextThree : Locale -> String
nextThree =
    t "Next 3 days" "Neste 3 dager"


threeDays : Locale -> String
threeDays =
    t "3 days" "3 dager"


calendarsAndDates : Locale -> String
calendarsAndDates =
    t "Calendars and dates" "Kalendere og datoer"


previousDays : Locale -> String
previousDays =
    t "Previous 30 days" "Forrige 30 dager"


nextDay : Locale -> String
nextDay =
    t "Next day" "Neste dag"


nextWeek : Locale -> String
nextWeek =
    t "Next week" "Neste uke"


nextMonth : Locale -> String
nextMonth =
    t "Next month" "Neste måned"


nextDays : Locale -> String
nextDays =
    t "Next 30 days" "Neste 30 dager"
