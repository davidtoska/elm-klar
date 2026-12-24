module Copy.StatusEditor exposing
    ( addComponent
    , addUpdate
    , apply
    , bodyLabel
    , cancel
    , componentsLabel
    , conflictBody
    , conflictTitle
    , didAdd
    , didEdit
    , didIntro
    , didRemove
    , didRename
    , didReorder
    , didTitle
    , editComponent
    , endsLabel
    , groupDown
    , groupHint
    , groupUp
    , introLabel
    , keepMine
    , kindLabel
    , kindName
    , lastUpdate
    , linked
    , nameLength
    , nameOf
    , newPost
    , noPosts
    , noServices
    , openPublic
    , orderOf
    , pageHeading
    , postsHeading
    , previewHeading
    , publish
    , published
    , refused
    , removeComponent
    , save
    , saved
    , startsLabel
    , subtitle
    , taken
    , titleLabel
    , titleLength
    , unsaved
    , updateTitle
    , useTheirs
    )

{-| The words of the status page editor (screen 25). Both languages sit next to each other so that a text changes in one place.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


subtitle : Locale -> String
subtitle l =
    pick l "What everyone sees on the public page. Changes to the page show after Save; posts show at once." "Det alle ser på den offentlige siden. Endringer på siden vises når du lagrer; innlegg vises med en gang."


openPublic : Locale -> String
openPublic l =
    pick l "Open the public page" "Åpne den offentlige siden"


save : Locale -> String
save l =
    pick l "Save page" "Lagre siden"


saved : Locale -> String
saved l =
    pick l "The status page is saved." "Statussiden er lagret."


unsaved : Locale -> String
unsaved l =
    pick l "Unsaved changes" "Ulagrede endringer"


pageHeading : Locale -> String
pageHeading l =
    pick l "Title and introduction" "Tittel og innledning"


titleLabel : Locale -> String
titleLabel l =
    pick l "Title" "Tittel"


introLabel : Locale -> String
introLabel l =
    pick l "Introduction" "Innledning"


previewHeading : Locale -> String
previewHeading l =
    pick l "Preview" "Forhåndsvisning"


addComponent : Locale -> String
addComponent l =
    pick l "Add component" "Legg til komponent"


editComponent : Locale -> String -> String
editComponent l name =
    pick l ("Edit " ++ name) ("Endre " ++ name)


removeComponent : Locale -> String -> String
removeComponent l name =
    pick l ("Remove " ++ name) ("Fjern " ++ name)


nameOf : Locale -> String -> String
nameOf l name =
    pick l ("Name of " ++ name) ("Navn på " ++ name)


orderOf : Locale -> String -> String
orderOf l group =
    pick l ("Components in " ++ group) ("Komponenter i " ++ group)


groupUp : Locale -> String -> String
groupUp l group =
    pick l ("Move the group " ++ group ++ " up") ("Flytt gruppen " ++ group ++ " opp")


groupDown : Locale -> String -> String
groupDown l group =
    pick l ("Move the group " ++ group ++ " down") ("Flytt gruppen " ++ group ++ " ned")


noServices : Locale -> String
noServices l =
    pick l "No services linked: incidents never choose it by themselves" "Ingen tjenester koblet: hendelser velger den aldri av seg selv"


linked : Locale -> List String -> String
linked l services =
    pick l "Services: " "Tjenester: " ++ String.join ", " services


nameLength : Locale -> String
nameLength l =
    pick l "Use 2 to 60 characters." "Bruk 2 til 60 tegn."


titleLength : Locale -> String
titleLength l =
    pick l "Use 3 to 80 characters." "Bruk 3 til 80 tegn."


taken : Locale -> String
taken l =
    pick l "Another component has this name." "En annen komponent har dette navnet."


groupHint : Locale -> List String -> String
groupHint l names =
    pick l "A new name makes a new group. In use: " "Et nytt navn lager en ny gruppe. I bruk: " ++ String.join ", " names


apply : Locale -> String
apply l =
    pick l "Use" "Bruk"


cancel : Locale -> String
cancel l =
    pick l "Cancel" "Avbryt"



-- STEPS OF THE HISTORY


didReorder : Locale -> String
didReorder l =
    pick l "Changed the order" "Endret rekkefølgen"


didRename : Locale -> String
didRename l =
    pick l "Renamed a component" "Ga en komponent nytt navn"


didEdit : Locale -> String
didEdit l =
    pick l "Changed a component" "Endret en komponent"


didAdd : Locale -> String
didAdd l =
    pick l "Added a component" "La til en komponent"


didRemove : Locale -> String
didRemove l =
    pick l "Removed a component" "Fjernet en komponent"


didTitle : Locale -> String
didTitle l =
    pick l "Changed the title" "Endret tittelen"


didIntro : Locale -> String
didIntro l =
    pick l "Changed the introduction" "Endret innledningen"



-- PROBLEMS


refused : Locale -> String
refused l =
    pick l "The page was not saved" "Siden ble ikke lagret"


conflictTitle : Locale -> String
conflictTitle l =
    pick l "Someone else saved the status page first" "Noen andre lagret statussiden først"


conflictBody : Locale -> String
conflictBody l =
    pick l "Your changes are still here. Take the other version, or keep yours and save over it." "Endringene dine er fortsatt her. Bruk den andre versjonen, eller behold din og lagre over den."


useTheirs : Locale -> String
useTheirs l =
    pick l "Use the other version" "Bruk den andre versjonen"


keepMine : Locale -> String
keepMine l =
    pick l "Save mine" "Lagre min"



-- POSTS


postsHeading : Locale -> String
postsHeading l =
    pick l "Open and planned posts" "Åpne og planlagte innlegg"


noPosts : Locale -> String
noPosts l =
    pick l "No open posts. The public page says that nothing is wrong." "Ingen åpne innlegg. Den offentlige siden sier at alt virker."


newPost : Locale -> String
newPost l =
    pick l "New post" "Nytt innlegg"


kindLabel : Locale -> String
kindLabel l =
    pick l "Kind" "Type"


kindName : Locale -> String -> String
kindName l kind =
    if kind == "maintenance" then
        pick l "Maintenance" "Vedlikehold"

    else
        pick l "Incident" "Hendelse"


componentsLabel : Locale -> String
componentsLabel l =
    pick l "Components" "Komponenter"


startsLabel : Locale -> String
startsLabel l =
    pick l "Starts" "Starter"


endsLabel : Locale -> String
endsLabel l =
    pick l "Ends" "Slutter"


bodyLabel : Locale -> String
bodyLabel l =
    pick l "Text for the public" "Tekst til publikum"


addUpdate : Locale -> String
addUpdate l =
    pick l "Add update" "Legg til oppdatering"


updateTitle : Locale -> String -> String
updateTitle l title =
    pick l ("Update: " ++ title) ("Oppdater: " ++ title)


publish : Locale -> String
publish l =
    pick l "Publish" "Publiser"


published : Locale -> String
published l =
    pick l "The post is on the status page." "Innlegget er på statussiden."


lastUpdate : Locale -> String -> String
lastUpdate l when =
    pick l ("Last update " ++ when) ("Sist oppdatert " ++ when)
