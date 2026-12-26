module Copy.Workflow exposing
    ( addStatus
    , addTransition
    , basics
    , category
    , categoryName
    , checkValues
    , chooseTarget
    , created
    , diagram
    , discard
    , edit
    , editorHint
    , free
    , initial
    , keyTaken
    , membersHint
    , membersStep
    , mode
    , moveIssuesHint
    , moveIssuesTitle
    , moveTo
    , next
    , noStatusSelected
    , noTransitions
    , previous
    , problemSentence
    , redo
    , remapLabel
    , removeStatus
    , resetTemplate
    , review
    , save
    , saved
    , showDiagram
    , stale
    , statusName
    , statuses
    , steps
    , strict
    , template
    , templateHint
    , templateStep
    , transitionName
    , transitionsOf
    , undo
    , unsaved
    , view
    , visibility
    , wipLimit
    , workflow
    , workflowMenu
    , workflowTitle
    )

{-| The texts of the new-project wizard (screen 10) and the workflow editor (screen 18).
-}

import Api.Workflow exposing (Flow)
import Copy exposing (pick)
import Copy.Count as Count
import Klar.Locale exposing (Locale)
import Workflow


workflow : Locale -> String
workflow l =
    pick l "Workflow" "Arbeidsflyt"


workflowTitle : Locale -> String -> String
workflowTitle l key =
    pick l ("Workflow of " ++ key) ("Arbeidsflyten til " ++ key)


steps : Locale -> String
steps l =
    pick l "Steps" "Steg"


basics : Locale -> String
basics l =
    pick l "Basics" "Grunnlag"


templateStep : Locale -> String
templateStep l =
    pick l "Workflow" "Arbeidsflyt"


membersStep : Locale -> String
membersStep l =
    pick l "Members" "Medlemmer"


review : Locale -> String
review l =
    pick l "Review" "Gjennomgang"


template : Locale -> String
template l =
    pick l "Template" "Mal"


templateHint : Locale -> String
templateHint l =
    pick l "The statuses are named in your language; you can change them later in the workflow editor." "Statusene får navn på ditt språk; du kan endre dem senere i arbeidsflyt-redigereren."


membersHint : Locale -> String
membersHint l =
    pick l "The lead is a member too." "Lederen er også medlem."


visibility : Locale -> String
visibility l =
    pick l "Visibility" "Synlighet"


keyTaken : Locale -> String
keyTaken l =
    pick l "That key is taken." "Den nøkkelen er tatt."


checkValues : Locale -> String
checkValues l =
    pick l "Check the values, then create the project." "Sjekk verdiene, og opprett så prosjektet."


next : Locale -> String
next l =
    pick l "Next" "Neste"


previous : Locale -> String
previous l =
    pick l "Back" "Tilbake"


created : Locale -> String
created l =
    pick l "Create project" "Opprett prosjekt"


edit : Locale -> String
edit l =
    pick l "Edit" "Rediger"


view : Locale -> String
view l =
    pick l "View" "Vis"


workflowMenu : Locale -> String
workflowMenu l =
    pick l "Workflow editor" "Arbeidsflyt-redigerer"


editorHint : Locale -> String
editorHint l =
    pick l "Order, name and limit the statuses; choose where each status can go." "Ordne, navngi og begrens statusene; velg hvor hver status kan gå."


save : Locale -> String
save l =
    pick l "Save workflow" "Lagre arbeidsflyt"


saved : Locale -> String
saved l =
    pick l "Workflow saved." "Arbeidsflyten er lagret."


discard : Locale -> String
discard l =
    pick l "Discard changes" "Forkast endringer"


resetTemplate : Locale -> String
resetTemplate l =
    pick l "Reset to template" "Tilbakestill til malen"


undo : Locale -> String
undo l =
    pick l "Undo" "Angre"


redo : Locale -> String
redo l =
    pick l "Redo" "Gjør om"


addStatus : Locale -> String
addStatus l =
    pick l "Add status" "Legg til status"


removeStatus : Locale -> String
removeStatus l =
    pick l "Remove status" "Fjern status"


showDiagram : Locale -> String
showDiagram l =
    pick l "Show diagram" "Vis diagram"


strict : Locale -> String
strict l =
    pick l "Strict: only the named transitions" "Streng: bare de navngitte overgangene"


free : Locale -> String
free l =
    pick l "Free: any status to any status" "Fri: fra hvilken som helst status til hvilken som helst"


mode : Locale -> String
mode l =
    pick l "Mode" "Modus"


statuses : Locale -> String
statuses l =
    pick l "Statuses" "Statuser"


statusName : Locale -> String
statusName l =
    pick l "Status name" "Statusnavn"


category : Locale -> String
category l =
    pick l "Category" "Kategori"


categoryName : Locale -> String -> String
categoryName l code =
    case code of
        "todo" ->
            pick l "To do" "Å gjøre"

        "doing" ->
            pick l "In progress" "Pågår"

        _ ->
            pick l "Done" "Ferdig"


wipLimit : Locale -> String
wipLimit l =
    pick l "WIP limit" "WIP-grense"


initial : Locale -> String
initial l =
    pick l "Initial status" "Startstatus"


transitionsOf : Locale -> String -> String
transitionsOf l name =
    pick l ("Transitions from " ++ name) ("Overganger fra " ++ name)


noTransitions : Locale -> String
noTransitions l =
    pick l "No transitions from this status." "Ingen overganger fra denne statusen."


noStatusSelected : Locale -> String
noStatusSelected l =
    pick l "Choose a status to edit." "Velg en status å redigere."


transitionName : Locale -> String -> String
transitionName l target =
    pick l ("Name of the move to " ++ target) ("Navn på flyttet til " ++ target)


addTransition : Locale -> String
addTransition l =
    pick l "Can move to" "Kan flyttes til"


moveTo : Locale -> String -> String
moveTo l name =
    pick l ("Move to " ++ name) ("Flytt til " ++ name)


diagram : Locale -> String
diagram l =
    pick l "Diagram" "Diagram"


unsaved : Locale -> String
unsaved l =
    pick l "Unsaved changes" "Ulagrede endringer"


{-| What is wrong with a workflow that cannot be saved yet.
-}
problemSentence : Locale -> Flow -> Workflow.Problem -> String
problemSentence l f problem =
    let
        nameOf key =
            List.filter (\s -> s.key == key) f.statuses |> List.head |> Maybe.map .name |> Maybe.withDefault key
    in
    case problem of
        Workflow.StatusCount ->
            pick l "A workflow has 2 to 12 statuses." "En arbeidsflyt har 2 til 12 statuser."

        Workflow.NeedsTodoAndDone ->
            pick l "A workflow needs at least one to-do and one done status." "En arbeidsflyt trenger minst én status i kategorien Å gjøre og én i kategorien Ferdig."

        Workflow.OneInitial ->
            pick l "Mark exactly one status as the initial one." "Merk nøyaktig én status som startstatus."

        Workflow.EmptyName _ ->
            pick l "Every status needs a name." "Hver status trenger et navn."

        Workflow.LimitOnDone key ->
            pick l (nameOf key ++ " is done and has no WIP limit.") (nameOf key ++ " er ferdig og har ingen WIP-grense.")

        Workflow.LimitRange key ->
            pick l ("The WIP limit of " ++ nameOf key ++ " is 1 to 50.") ("WIP-grensen til " ++ nameOf key ++ " er 1 til 50.")

        Workflow.Unreachable key ->
            pick l (nameOf key ++ " cannot be reached from the initial status.") (nameOf key ++ " kan ikke nås fra startstatusen.")


stale : Locale -> String
stale l =
    pick l "Someone else saved this workflow first. Their version is loaded; make your change again." "Noen andre lagret arbeidsflyten først. Deres versjon er lastet; gjør endringen på nytt."


moveIssuesTitle : Locale -> String
moveIssuesTitle l =
    pick l "Move the issues of removed statuses" "Flytt sakene i fjernede statuser"


moveIssuesHint : Locale -> String
moveIssuesHint l =
    pick l "These statuses still hold issues. Choose where they go; the save moves them." "Disse statusene har fortsatt saker. Velg hvor de skal; lagringen flytter dem."


remapLabel : Locale -> String -> Int -> String
remapLabel l name n =
    name ++ " (" ++ Count.issues l n ++ pick l ") goes to" ") går til"


chooseTarget : Locale -> String
chooseTarget l =
    pick l "Choose a status" "Velg en status"
