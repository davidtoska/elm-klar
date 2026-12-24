module Copy.Survey exposing (about, comment, commentHint, copyHint, copyLabel, expired, expiredBody, greeting, language, lead, makeLink, optional, reopened, reopenedBody, score, scoreLabel, send, thanks, thanksBody)

{-| The texts of the customer's survey page and of the link on the ticket page (X2).
-}

import Copy exposing (p)
import Klar.Locale exposing (Locale)


greeting : Locale -> String -> String
greeting l name =
    p l ("Hei, " ++ name ++ ".") ("Hello, " ++ name ++ ".")


lead : Locale -> String
lead l =
    p l "Vi har løst saken din, og vil gjerne vite hvordan det gikk. Det tar et halvt minutt." "We solved your ticket and would like to know how it went. It takes half a minute."


about : Locale -> Int -> String -> String
about l id subject =
    p l "Sak" "Ticket" ++ " #" ++ String.fromInt id ++ ": " ++ subject


scoreLabel : Locale -> String
scoreLabel l =
    p l "Hvor fornøyd er du med hjelpen?" "How satisfied are you with the help?"


score : Locale -> Int -> String
score l n =
    case n of
        5 ->
            p l "5 - Svært fornøyd" "5 - Very satisfied"

        4 ->
            p l "4 - Fornøyd" "4 - Satisfied"

        3 ->
            p l "3 - Verken eller" "3 - Neither"

        2 ->
            p l "2 - Misfornøyd" "2 - Dissatisfied"

        _ ->
            p l "1 - Svært misfornøyd" "1 - Very dissatisfied"


comment : Locale -> String
comment l =
    p l "Vil du si litt mer?" "Would you like to say more?"


commentHint : Locale -> String
commentHint l =
    p l "De som hjalp deg, kan lese dette." "The people who helped you can read this."


optional : Locale -> String
optional l =
    p l "valgfritt" "optional"


send : Locale -> String
send l =
    p l "Send vurdering" "Send rating"


thanks : Locale -> String
thanks l =
    p l "Takk for vurderingen" "Thank you for your rating"


thanksBody : Locale -> Int -> String
thanksBody l n =
    p l ("Du ga " ++ String.fromInt n ++ " av 5. Du kan lukke siden.") ("You gave " ++ String.fromInt n ++ " of 5. You can close this page.")


expired : Locale -> String
expired l =
    p l "Undersøkelsen er avsluttet" "This survey has ended"


expiredBody : Locale -> String
expiredBody l =
    p l "En sak kan vurderes i 30 dager etter at den ble løst." "A ticket can be rated for 30 days after it was solved."


reopened : Locale -> String
reopened l =
    p l "Vi jobber med saken igjen" "We are working on this ticket again"


reopenedBody : Locale -> String
reopenedBody l =
    p l "Du kan vurdere hjelpen når saken er løst. Behold lenken." "You can rate the help when the ticket is solved. Keep the link."


{-| The button that switches the page to the other language, in that language.
-}
language : Locale -> String
language l =
    p l "English" "Norsk"


makeLink : Locale -> String
makeLink l =
    p l "Lag lenke til undersøkelse" "Make a survey link"


copyLabel : Locale -> String
copyLabel l =
    p l "Lenke til kunden" "Link for the customer"


copyHint : Locale -> String
copyHint l =
    p l "Lim den inn i et svar. Den kan brukes én gang, i 30 dager etter at saken ble løst." "Paste it into a reply. It works once, for 30 days after the ticket was solved."
