module Copy.FindTime exposing
    ( addPeople
    , addPeopleHelp
    , anySite
    , back
    , blocked
    , columnsLabel
    , days
    , everybody
    , excluded
    , find
    , firstPeople
    , gridHelp
    , length
    , minutes
    , mustBeThere
    , mustHint
    , needRoom
    , needRoomHint
    , noFit
    , noRoomFree
    , noTime
    , noTimeHelp
    , overFocus
    , picked
    , proposal
    , roomsFree
    , ruler
    , suggestions
    , title
    , without
    )

{-| The words of "Find a time", English and Norwegian.
-}

import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    Locale.pick l { en = en, nb = nb }


find : Locale -> String
find l =
    t l "Find a time" "Finn et tidspunkt"


title : Locale -> String -> String
title l event =
    if String.trim event == "" then
        t l "For the new event" "For den nye hendelsen"

    else
        t l "For “" "For «" ++ event ++ t l "”" "»"


back : Locale -> String
back l =
    t l "Use this time" "Bruk dette tidspunktet"


addPeople : Locale -> String
addPeople l =
    t l "Add people to compare their time" "Legg til personer for å sammenligne tiden deres"


addPeopleHelp : Locale -> String
addPeopleHelp l =
    t l "Invite somebody in the event first; their day then stands beside yours here." "Inviter noen i hendelsen først; dagen deres vises da ved siden av din her."


noTime : Locale -> String
noTime l =
    t l "There is no time to move" "Det er ikke noe tidspunkt å flytte"


noTimeHelp : Locale -> String
noTimeHelp l =
    t l "Give the event a start and an end on the clock, at most 8 hours apart." "Gi hendelsen en start og en slutt på klokken, høyst 8 timer fra hverandre."


proposal : Locale -> String
proposal l =
    t l "Proposed time" "Foreslått tid"


gridHelp : Locale -> String
gridHelp l =
    t l "Drag the proposal, or press an empty slot, to move it for everybody." "Dra forslaget, eller trykk på en ledig plass, for å flytte det for alle."


columnsLabel : Locale -> String -> String
columnsLabel l day =
    t l "Everybody’s day, " "Dagen til alle, " ++ day


firstPeople : Locale -> Int -> Int -> String
firstPeople l shown all =
    t l "The first " "De første " ++ String.fromInt shown ++ t l " of " " av " ++ String.fromInt all ++ t l " people have a column." " personene har en kolonne."


length : Locale -> String
length l =
    t l "Length" "Varighet"


minutes : Locale -> Int -> String
minutes l n =
    let
        ( h, m ) =
            ( n // 60, modBy 60 n )
    in
    String.join " "
        (List.filterMap identity
            [ if h > 0 then
                Just (String.fromInt h ++ t l " h" " t")

              else
                Nothing
            , if m > 0 || h == 0 then
                Just (String.fromInt m ++ " min")

              else
                Nothing
            ]
        )


mustBeThere : Locale -> String
mustBeThere l =
    t l "Must be there" "Må være med"


mustHint : Locale -> String
mustHint l =
    t l "Times without the others are still suggested, further down." "Tider uten de andre blir fortsatt foreslått, lenger ned."


needRoom : Locale -> String
needRoom l =
    t l "Needs a room" "Trenger et rom"


needRoomHint : Locale -> String
needRoomHint l =
    t l "Only times when a room with enough seats is free." "Bare tider da et rom med nok plasser er ledig."


anySite : Locale -> String
anySite l =
    t l "Any site" "Alle steder"


days : Locale -> String
days l =
    t l "Days with a time for everybody" "Dager med tid for alle"


ruler : Locale -> Int -> String
ruler l n =
    if n == 1 then
        t l "1 time fits everybody" "1 tid passer for alle"

    else
        String.fromInt n ++ t l " times fit everybody" " tider passer for alle"


suggestions : Locale -> String
suggestions l =
    t l "Suggested times" "Foreslåtte tider"


everybody : Locale -> String
everybody l =
    t l "Everybody can" "Alle kan"


without : Locale -> List String -> String
without l names =
    t l "Without " "Uten " ++ String.join ", " names


overFocus : Locale -> String
overFocus l =
    t l "over your focus time" "over fokustiden din"


roomsFree : Locale -> String -> Int -> String
roomsFree l first count =
    if count > 1 then
        first ++ t l " and " " og " ++ String.fromInt (count - 1) ++ t l " more rooms are free" " rom til er ledige"

    else
        first ++ t l " is free" " er ledig"


picked : Locale -> String
picked l =
    t l "Chosen" "Valgt"


noFit : Locale -> String
noFit l =
    t l "No time fits in these 14 days" "Ingen tid passer i disse 14 dagene"


noRoomFree : Locale -> String
noRoomFree l =
    t l "Make it shorter, ask fewer to be there, or look for a room at another site." "Gjør det kortere, la færre måtte være med, eller se etter rom et annet sted."


blocked : Locale -> { name : String, days : Int } -> String
blocked l who =
    who.name ++ t l " alone is unavailable on " " er alene opptatt på " ++ String.fromInt who.days ++ t l " of the days." " av dagene."


excluded : Locale -> { day : String, holiday : String, site : String } -> String
excluded l d =
    d.day ++ ": " ++ d.holiday ++ " (" ++ d.site ++ ")"
