module Copy.Conversation exposing
    ( composerTitle
    , conversationTab
    , customerWrites
    , draftFailed
    , draftSaved
    , draftSaving
    , earlierFailed
    , macroChanges
    , macroFallback
    , macroUsed
    , modeInternal
    , modeLabel
    , modePublic
    , noteButton
    , notePlaceholder
    , removeMacro
    , replyEmpty
    , sendAndKeepOpen
    , sendAndPending
    , sendAndSolve
    , sendOptions
    , showEarlier
    , showLess
    , showMore
    , slaTab
    , tabsLabel
    , viaName
    )

{-| The texts of the conversation and the composer of the ticket page (S14), in both languages.
-}

import Klar.Locale as Locale exposing (Locale)


p : Locale -> String -> String -> String
p locale nb en =
    Locale.pick locale { nb = nb, en = en }


tabsLabel : Locale -> String
tabsLabel l =
    p l "Saksvisning" "Ticket view"


conversationTab : Locale -> String
conversationTab l =
    p l "Samtale" "Conversation"


slaTab : Locale -> String
slaTab l =
    p l "SLA" "SLA"


showEarlier : Locale -> Int -> String
showEarlier l n =
    if n == 1 then
        p l "Vis 1 eldre melding" "Show 1 earlier message"

    else
        p l ("Vis " ++ String.fromInt n ++ " eldre meldinger") ("Show " ++ String.fromInt n ++ " earlier messages")


earlierFailed : Locale -> String
earlierFailed l =
    p l "De eldre meldingene kunne ikke hentes. Prøv igjen." "The earlier messages could not be loaded. Try again."


showMore : Locale -> String
showMore l =
    p l "Vis hele meldingen" "Show more"


showLess : Locale -> String
showLess l =
    p l "Vis mindre" "Show less"


viaName : Locale -> String -> String
viaName l via =
    case via of
        "email" ->
            p l "e-post" "email"

        "web" ->
            p l "nett" "web"

        "chat" ->
            p l "chat" "chat"

        "phone" ->
            p l "telefon" "phone"

        "macro" ->
            p l "makro" "macro"

        "automation" ->
            p l "automatisering" "automation"

        "assistant" ->
            p l "assistent" "assistant"

        other ->
            other


composerTitle : Locale -> String
composerTitle l =
    p l "Svar" "Reply"


modeLabel : Locale -> String
modeLabel l =
    p l "Svartype" "Reply type"


modePublic : Locale -> String
modePublic l =
    p l "Offentlig svar" "Public reply"


modeInternal : Locale -> String
modeInternal l =
    p l "Internt notat" "Internal note"


customerWrites : Locale -> String -> Maybe String
customerWrites l language =
    if language == "nb" then
        Just (p l "Kunden skriver norsk" "Customer writes Norwegian")

    else
        Nothing


noteButton : Locale -> String
noteButton l =
    p l "Legg til notat" "Add note"


sendOptions : Locale -> String
sendOptions l =
    p l "Flere måter å sende på" "More ways to send"


sendAndPending : Locale -> String
sendAndPending l =
    p l "Send og sett til venter (på kunden)" "Send and set pending (waiting on customer)"


sendAndSolve : Locale -> String
sendAndSolve l =
    p l "Send og løs" "Send and solve"


sendAndKeepOpen : Locale -> String
sendAndKeepOpen l =
    p l "Send og hold åpen" "Send and keep open"


draftSaved : Locale -> String -> String
draftSaved l time =
    p l ("Utkast lagret " ++ time) ("Draft saved " ++ time)


draftSaving : Locale -> String
draftSaving l =
    p l "Lagrer utkast ..." "Saving draft ..."


draftFailed : Locale -> String
draftFailed l =
    p l "Utkastet ble ikke lagret. Teksten er her fortsatt." "The draft was not saved. The text is still here."


macroUsed : Locale -> String -> String
macroUsed l name =
    p l ("Makro: " ++ name) ("Macro: " ++ name)


{-| What a macro changes when the reply is sent: "sets status Solved, adds tag refund".
-}
macroChanges : Locale -> { status : Maybe String, priority : Maybe String, tag : Maybe String } -> String
macroChanges l changes =
    [ Maybe.map (\s -> p l ("setter status " ++ s) ("sets status " ++ s)) changes.status
    , Maybe.map (\s -> p l ("setter prioritet " ++ s) ("sets priority " ++ s)) changes.priority
    , Maybe.map (\s -> p l ("legger til merket " ++ s) ("adds tag " ++ s)) changes.tag
    ]
        |> List.filterMap identity
        |> String.join ", "


{-| The macro has no version in the language the customer writes: English was inserted.
-}
macroFallback : Locale -> String
macroFallback l =
    p l "Ingen norsk versjon: engelsk tekst er satt inn." "No Norwegian version: English inserted."


removeMacro : Locale -> String
removeMacro l =
    p l "Fjern makroen" "Remove macro"


notePlaceholder : Locale -> String
notePlaceholder l =
    p l "Skriv et notat til kollegene. Kunden ser det ikke." "Write a note for colleagues. The customer does not see it."


replyEmpty : Locale -> String
replyEmpty l =
    p l "Skriv en melding før du sender." "Write a message before sending."
