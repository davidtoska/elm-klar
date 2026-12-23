module Copy.Replies exposing
    ( addNote
    , allEvents
    , answerFailed
    , answerNames
    , answered
    , clash
    , clashes
    , dayLabel
    , empty
    , emptyHelp
    , inboxHelp
    , inboxTitle
    , itemNames
    , many
    , mayNot
    , note
    , noteHint
    , noteLabel
    , onlyThis
    , openPage
    , organiser
    , otherAnswers
    , pick
    , picked
    , queueLabel
    , room
    , scopeLabel
    , selectWaiting
    , shortcutGroup
    , waiting
    , yourReply
    )

{-| The texts of replying to an invitation, in English and Norwegian (N15a).
-}

import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    if l == Locale.nb then
        nb

    else
        en


inboxTitle : Locale -> String
inboxTitle l =
    t l "Meeting invitations" "Møteinvitasjoner"


inboxHelp : Locale -> String
inboxHelp l =
    t l
        "Unanswered first. Press Y, M or N to answer the invitation you are reading."
        "Ubesvarte først. Trykk Y, M eller N for å svare på invitasjonen du leser."


queueLabel : Locale -> String
queueLabel l =
    t l "Invitations to answer" "Invitasjoner å svare på"


empty : Locale -> String
empty l =
    t l "Nothing waits for your reply" "Ingenting venter på svar fra deg"


emptyHelp : Locale -> String
emptyHelp l =
    t l
        "When someone invites you to a meeting, it shows here beside your own day."
        "Når noen inviterer deg til et møte, vises det her ved siden av din egen dag."


{-| The words on the buttons: yes, maybe, no.
-}
answerNames : Locale -> String -> String
answerNames l response =
    case response of
        "accepted" ->
            t l "Yes" "Ja"

        "tentative" ->
            t l "Maybe" "Kanskje"

        "declined" ->
            t l "No" "Nei"

        _ ->
            t l "Not answered" "Ikke besvart"


answered : Locale -> String -> String -> String
answered l response title =
    t l "You answered " "Du svarte " ++ String.toLower (answerNames l response) ++ t l " to " " på " ++ title ++ "."


many : Locale -> String -> Int -> String
many l response n =
    t l "You answered " "Du svarte " ++ String.toLower (answerNames l response) ++ t l " to " " på " ++ String.fromInt n ++ t l " invitations." " invitasjoner."


answerFailed : Locale -> String
answerFailed l =
    t l "The reply was not sent." "Svaret ble ikke sendt."


mayNot : Locale -> String
mayNot l =
    t l
        "Your role may read invitations, not answer them. It needs the permission calendar.write."
        "Rollen din kan lese invitasjoner, men ikke svare. Det krever tillatelsen calendar.write."


waiting : Locale -> String
waiting l =
    t l "Not answered" "Ikke besvart"


clash : Locale -> String
clash l =
    t l "Clash" "Kollisjon"


clashes : Locale -> Int -> String
clashes l n =
    if n == 1 then
        t l "Another meeting of yours is at the same time." "Du har et annet møte samtidig."

    else
        String.fromInt n ++ t l " other meetings of yours are at the same time." " andre av møtene dine er samtidig."


organiser : Locale -> String
organiser l =
    t l "Organiser" "Arrangør"


otherAnswers : Locale -> String
otherAnswers l =
    t l "Other answers" "Andre svar"


room : Locale -> String
room l =
    t l "Room" "Rom"


yourReply : Locale -> String
yourReply l =
    t l "Your reply" "Ditt svar"


note : Locale -> String
note l =
    t l "Your note" "Merknaden din"


noteLabel : Locale -> String
noteLabel l =
    t l "Note to the organiser" "Merknad til arrangøren"


noteHint : Locale -> String
noteHint l =
    t l "Sent with your answer; the other guests see it too." "Sendes med svaret; de andre gjestene ser den også."


addNote : Locale -> String
addNote l =
    t l "optional" "valgfritt"


scopeLabel : Locale -> String
scopeLabel l =
    t l "Which events do you answer?" "Hvilke hendelser svarer du på?"


onlyThis : Locale -> String
onlyThis l =
    t l "This event" "Denne hendelsen"


allEvents : Locale -> String
allEvents l =
    t l "All events" "Alle hendelser"


openPage : Locale -> String
openPage l =
    t l "Open the event page" "Åpne hendelsessiden"


dayLabel : Locale -> String -> String
dayLabel l day =
    t l "Your day, " "Dagen din, " ++ day


pick : Locale -> String
pick l =
    t l "Answer together with others" "Svar sammen med andre"


picked : Locale -> String
picked l =
    t l "Selected" "Valgt"


selectWaiting : Locale -> String
selectWaiting l =
    t l "Select all unanswered" "Velg alle ubesvarte"


itemNames : Locale -> { one : String, other : String }
itemNames l =
    { one = t l "invitation" "invitasjon", other = t l "invitations" "invitasjoner" }


shortcutGroup : Locale -> String
shortcutGroup l =
    t l "Invitations" "Invitasjoner"
