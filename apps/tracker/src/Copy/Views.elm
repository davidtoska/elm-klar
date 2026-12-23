module Copy.Views exposing
    ( allViews
    , delete
    , deleteLabel
    , deleteMessage
    , deleteTitle
    , deleted
    , empty
    , emptyHint
    , failed
    , moveDown
    , moveUp
    , myEmpty
    , myHint
    , myIssues
    , myTab
    , myTabs
    , navViews
    , needsPermission
    , open
    , openLabel
    , owner
    , renameLabel
    , scopeName
    , shared
    , sharedBy
    , sharedLabel
    , viewsHint
    , viewsLabel
    , viewsTitle
    )

{-| The texts of My issues, the Views page and the Views part of the navigation.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


myIssues : Locale -> String
myIssues l =
    pick l "My issues" "Mine saker"


myTabs : Locale -> String
myTabs l =
    pick l "My issues, by relation" "Mine saker etter tilknytning"


myTab : Locale -> String -> String
myTab l tab =
    case tab of
        "assigned" ->
            pick l "Assigned to me" "Tildelt meg"

        "reported" ->
            pick l "Reported by me" "Meldt av meg"

        _ ->
            pick l "Watching" "Jeg følger"


myHint : Locale -> String -> String
myHint l tab =
    case tab of
        "assigned" ->
            pick l "Issues with you as the assignee." "Saker der du er ansvarlig."

        "reported" ->
            pick l "Issues you created." "Saker du har opprettet."

        _ ->
            pick l "Issues you follow: you are told when they change." "Saker du følger: du får beskjed når de endres."


myEmpty : Locale -> String -> String
myEmpty l tab =
    case tab of
        "assigned" ->
            pick l "Nothing is assigned to you." "Ingenting er tildelt deg."

        "reported" ->
            pick l "You have not reported an issue." "Du har ikke meldt noen saker."

        _ ->
            pick l "You do not follow an issue yet." "Du følger ingen saker ennå."


navViews : Locale -> String
navViews l =
    pick l "Views" "Visninger"


allViews : Locale -> String
allViews l =
    pick l "All views" "Alle visninger"


viewsTitle : Locale -> String
viewsTitle l =
    pick l "Saved views" "Lagrede visninger"


viewsHint : Locale -> String
viewsHint l =
    pick l "Your views and the ones shared with you. The first five of yours are in the menu." "Dine visninger og de som er delt med deg. De fem første av dine står i menyen."


viewsLabel : Locale -> String
viewsLabel l =
    pick l "Saved views" "Lagrede visninger"


empty : Locale -> String
empty l =
    pick l "No saved views yet" "Ingen lagrede visninger ennå"


emptyHint : Locale -> String
emptyHint l =
    pick l "Filter All issues and choose Save current view." "Filtrer Alle saker og velg Lagre gjeldende visning."


failed : Locale -> String
failed l =
    pick l "The views could not be loaded." "Visningene kunne ikke lastes."


open : Locale -> String -> String
open l name =
    pick l ("Open " ++ name) ("Åpne " ++ name)


moveUp : Locale -> String -> String
moveUp l name =
    pick l ("Move " ++ name ++ " up") ("Flytt " ++ name ++ " opp")


moveDown : Locale -> String -> String
moveDown l name =
    pick l ("Move " ++ name ++ " down") ("Flytt " ++ name ++ " ned")


delete : Locale -> String -> String
delete l name =
    pick l ("Delete " ++ name) ("Slett " ++ name)


deleteTitle : Locale -> String
deleteTitle l =
    pick l "Delete this view?" "Slette denne visningen?"


deleteMessage : Locale -> String -> String
deleteMessage l name =
    pick l ("The view \"" ++ name ++ "\" is deleted for good. The issues are not touched.") ("Visningen «" ++ name ++ "» slettes for godt. Sakene berøres ikke.")


deleted : Locale -> String -> String
deleted l name =
    pick l ("Deleted the view " ++ name) ("Slettet visningen " ++ name)


renameLabel : Locale -> String -> String
renameLabel l name =
    pick l ("Name of the view " ++ name) ("Navn på visningen " ++ name)


sharedLabel : Locale -> String -> String
sharedLabel l name =
    pick l ("Share " ++ name) ("Del " ++ name)


sharedBy : Locale -> String -> String
sharedBy l name =
    pick l ("Shared by " ++ name ++ ". Only the owner can change it.") ("Delt av " ++ name ++ ". Bare eieren kan endre den.")


needsPermission : Locale -> String -> String
needsPermission l permission =
    pick l ("Needs " ++ permission) ("Krever " ++ permission)


owner : Locale -> String
owner l =
    pick l "Owner" "Eier"


scopeName : Locale -> String -> String
scopeName l scope =
    if scope == "my" then
        myIssues l

    else
        Copy.allIssues l


shared : Locale -> String
shared l =
    pick l "Shared" "Delt"


openLabel : Locale -> String
openLabel l =
    pick l "Open" "Åpne"


deleteLabel : Locale -> String
deleteLabel l =
    pick l "Delete" "Slett"
