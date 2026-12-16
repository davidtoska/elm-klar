module Copy.Collision exposing
    ( activityBy
    , activityTitle
    , bannerLabel
    , demoCustomerReply
    , demoMenu
    , demoPresence
    , draftFrom
    , internalNote
    , moreMessages
    , replyingLine
    , review
    , sendAnyway
    , viewingLine
    )

{-| The texts of collision (S16): the banner of who else is on the ticket, the review state of
a reply that met new activity, and the demo menu's two ticket entries.
-}

import Klar.Locale as Locale exposing (Locale)


p : Locale -> String -> String -> String
p locale nb en =
    Locale.pick locale { nb = nb, en = en }


bannerLabel : Locale -> String
bannerLabel l =
    p l "Andre på saken" "Others on this ticket"


replyingLine : Locale -> String -> String
replyingLine l name =
    p l (name ++ " svarer nå") (name ++ " is replying")


viewingLine : Locale -> String -> String
viewingLine l name =
    p l (name ++ " ser på saken") (name ++ " is viewing")


draftFrom : Locale -> String -> String -> String
draftFrom l name time =
    p l (name ++ " har et utkast fra " ++ time) (name ++ " has a draft from " ++ time)


activityTitle : Locale -> String
activityTitle l =
    p l "Nytt på saken siden du leste sist" "New on this ticket since you last looked"


activityBy : Locale -> String -> String -> String
activityBy l name time =
    p l (name ++ " kl. " ++ time) (name ++ " at " ++ time)


internalNote : Locale -> String
internalNote l =
    p l "internt notat" "internal note"


moreMessages : Locale -> String
moreMessages l =
    p l "Det finnes flere nye meldinger." "There are more new messages."


review : Locale -> String
review l =
    p l "Se gjennom" "Review"


sendAnyway : Locale -> String
sendAnyway l =
    p l "Send likevel" "Send anyway"


demoMenu : Locale -> String
demoMenu l =
    p l "Demo" "Demo"


demoCustomerReply : Locale -> String
demoCustomerReply l =
    p l "Simuler kundesvar" "Simulate customer reply"


demoPresence : Locale -> String -> String
demoPresence l name =
    p l ("Simuler at " ++ name ++ " svarer her") ("Simulate " ++ name ++ " replying here")
