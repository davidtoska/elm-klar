module Copy.Discussion exposing
    ( accept
    , addRelation
    , cantDelete
    , closeAsDuplicate
    , commentsLabel
    , decline
    , declineReason
    , declined
    , deleteComment
    , deleteConsequence
    , deleteQuestion
    , duplicateOf
    , duplicateOfLabel
    , duplicateOfShort
    , editComment
    , editCommentLabel
    , epicProgress
    , hiddenRelation
    , kindLabel
    , noRelations
    , noTarget
    , progressLabel
    , relationKind
    , relationKinds
    , relationTarget
    , relations
    , removeRelation
    , searchHint
    , triageBanner
    , triageDeclineTitle
    , triageDuplicateTitle
    )

{-| The texts of comments, relations, triage and epic progress on the issue page.
-}

import Copy exposing (pick)
import Copy.Count as Count
import Klar.Locale exposing (Locale)


commentsLabel : Locale -> String
commentsLabel l =
    pick l "Discussion on this issue" "Samtale om saken"


editComment : Locale -> String
editComment l =
    pick l "Edit" "Rediger"


editCommentLabel : Locale -> String
editCommentLabel l =
    pick l "Edit comment" "Rediger kommentar"


deleteComment : Locale -> String
deleteComment l =
    pick l "Delete" "Slett"


deleteQuestion : Locale -> String
deleteQuestion l =
    pick l "Delete this comment?" "Slette denne kommentaren?"


deleteConsequence : Locale -> String
deleteConsequence l =
    pick l "The text is removed. The replies below it stay." "Teksten fjernes. Svarene under den blir stående."


cantDelete : Locale -> String
cantDelete l =
    pick l "The comment could not be deleted." "Kommentaren kunne ikke slettes."



-- RELATIONS


relations : Locale -> String
relations l =
    pick l "Relations" "Relasjoner"


noRelations : Locale -> String
noRelations l =
    pick l "No relations yet." "Ingen relasjoner ennå."


hiddenRelation : Locale -> String
hiddenRelation l =
    pick l "An issue you cannot see" "En sak du ikke ser"


relationKind : Locale -> String
relationKind l =
    pick l "Relation" "Relasjon"


relationTarget : Locale -> String
relationTarget l =
    pick l "Other issue" "Den andre saken"


searchHint : Locale -> String
searchHint l =
    pick l "Search by key or title" "Søk på nøkkel eller tittel"


addRelation : Locale -> String
addRelation l =
    pick l "Add relation" "Legg til relasjon"


removeRelation : Locale -> String
removeRelation l =
    pick l "Remove" "Fjern"


relationKinds : Locale -> List ( String, String )
relationKinds l =
    [ ( "blockedBy", kindLabel l "blocks" False )
    , ( "blocks", kindLabel l "blocks" True )
    , ( "duplicates", kindLabel l "duplicates" True )
    , ( "relates", kindLabel l "relates" True )
    ]


{-| How a link reads from this issue: `outgoing` is true when this issue is the source.
-}
kindLabel : Locale -> String -> Bool -> String
kindLabel l kind outgoing =
    case ( kind, outgoing ) of
        ( "blocks", True ) ->
            pick l "Blocks" "Blokkerer"

        ( "blocks", False ) ->
            pick l "Blocked by" "Blokkert av"

        ( "duplicates", True ) ->
            pick l "Duplicate of" "Duplikat av"

        ( "duplicates", False ) ->
            pick l "Duplicated by" "Duplisert av"

        _ ->
            pick l "Relates to" "Relatert til"



-- TRIAGE


triageBanner : Locale -> String
triageBanner l =
    pick l "This issue has not been triaged yet." "Denne saken er ikke triagert ennå."


accept : Locale -> String
accept l =
    pick l "Accept" "Godta"


closeAsDuplicate : Locale -> String
closeAsDuplicate l =
    pick l "Close as duplicate" "Lukk som duplikat"


decline : Locale -> String
decline l =
    pick l "Decline" "Avvis"


duplicateOfLabel : Locale -> String
duplicateOfLabel l =
    pick l "Key of the original issue" "Nøkkel til den opprinnelige saken"


declineReason : Locale -> String
declineReason l =
    pick l "Why you decline it" "Hvorfor du avviser den"


triageDuplicateTitle : Locale -> String
triageDuplicateTitle l =
    pick l "Close as duplicate" "Lukk som duplikat"


triageDeclineTitle : Locale -> String
triageDeclineTitle l =
    pick l "Decline this issue" "Avvis denne saken"


duplicateOf : Locale -> String -> String
duplicateOf l key =
    pick l ("Duplicate of " ++ key) ("Duplikat av " ++ key)


duplicateOfShort : Locale -> String
duplicateOfShort l =
    pick l "Duplicate" "Duplikat"


declined : Locale -> String
declined l =
    pick l "Declined" "Avvist"



-- EPIC PROGRESS


progressLabel : Locale -> String
progressLabel l =
    pick l "Progress of the epic by points" "Fremdrift for epicen etter poeng"


epicProgress : Locale -> Int -> Int -> Int -> Int -> String
epicProgress l donePoints totalPoints doneCount totalCount =
    pick l
        (String.fromInt donePoints ++ " of " ++ String.fromInt totalPoints ++ " " ++ Count.pointsWord l totalPoints ++ " done, " ++ String.fromInt doneCount ++ " of " ++ Count.issues l totalCount)
        (String.fromInt donePoints ++ " av " ++ String.fromInt totalPoints ++ " poeng ferdig, " ++ String.fromInt doneCount ++ " av " ++ Count.issues l totalCount)


noTarget : Locale -> String
noTarget l =
    pick l "Pick the other issue first." "Velg den andre saken først."
