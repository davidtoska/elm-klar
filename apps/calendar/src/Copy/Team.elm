module Copy.Team exposing
    ( chooseColleague
    , colleague
    , colleagueFailed
    , colleagueHelp
    , colleagueNoCalendar
    , failed
    , gridHelp
    , gridLabel
    , keepColumn
    , noCalendar
    , nobody
    , people
    , peopleHelp
    , searchPeople
    , subtitle
    , team
    )

{-| The words of the team day and of "Show a colleague", English and Norwegian.
-}

import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    Locale.pick l { en = en, nb = nb }


team : Locale -> String
team l =
    t l "Team day" "Teamets dag"


{-| Whose day it is: the chosen people, or the reader's own team.
-}
subtitle : Locale -> { own : Bool, team : String, total : Int } -> String
subtitle l day =
    let
        heads =
            if day.total == 1 then
                t l "1 person" "1 person"

            else
                String.fromInt day.total ++ t l " people" " personer"
    in
    if not day.own then
        t l "The people you chose, " "Personene du har valgt, " ++ heads

    else if day.team == "" then
        t l "The people nearest to you, " "De nærmeste kollegene dine, " ++ heads

    else
        t l "Your team, " "Teamet ditt, " ++ day.team ++ ", " ++ heads


people : Locale -> String
people l =
    t l "People and teams" "Personer og team"


peopleHelp : Locale -> String
peopleHelp l =
    t l "Empty shows your own team, or the people nearest to you." "Tomt felt viser ditt eget team, eller de nærmeste kollegene dine."


searchPeople : Locale -> String
searchPeople l =
    t l "Type a name or a team" "Skriv et navn eller et team"


gridLabel : Locale -> String -> String
gridLabel l day =
    t l "The day of each person, " "Dagen til hver person, " ++ day


gridHelp : Locale -> Bool -> String
gridHelp l mayWrite =
    if mayWrite then
        t l "Drag a meeting you may change to another time. Press a free hour to invite the person." "Dra et møte du kan endre til et annet tidspunkt. Trykk på en ledig time for å invitere personen."

    else
        t l "Open a meeting to read it." "Åpne et møte for å lese det."


keepColumn : Locale -> String
keepColumn l =
    t l "A meeting stays with its people. Change the guests on the meeting's page." "Et møte blir hos deltakerne sine. Endre gjestene på siden til møtet."


noCalendar : Locale -> String -> String
noCalendar l names =
    t l "Without a calendar here: " "Uten kalender her: " ++ names


failed : Locale -> String
failed l =
    t l "The day could not be fetched" "Dagen kunne ikke hentes"


nobody : Locale -> String
nobody l =
    t l "Nobody to show" "Ingen å vise"


colleague : Locale -> String
colleague l =
    t l "Show a colleague" "Vis en kollega"


chooseColleague : Locale -> String
chooseColleague l =
    t l "Type a name" "Skriv et navn"


colleagueHelp : Locale -> String
colleagueHelp l =
    t l "The hours are drawn in the day, week and month views." "Timene tegnes i dag-, uke- og månedsvisningen."


colleagueNoCalendar : Locale -> String -> String
colleagueNoCalendar l name =
    name ++ t l " has no calendar here." " har ingen kalender her."


colleagueFailed : Locale -> String -> String -> String
colleagueFailed l name reason =
    t l "The hours of " "Timene til " ++ name ++ t l " could not be fetched. " " kunne ikke hentes. " ++ reason
