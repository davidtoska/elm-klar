module Page.Incident.Title exposing (confirmed, refused, sync)

{-| The title edited in place while others may rename the incident: the page is read again behind the editor, and a
conflict brings the record with it. `InlineEdit.value` is the title the person has seen, so when the incident has another
one, that is told before it is written over; a second try is a choice.
-}

import Api
import Api.Incidents exposing (Detail)
import Klar.InlineEdit as InlineEdit
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote


{-| The title as it is now, unless the person is at work on it.
-}
sync : Detail -> InlineEdit.State -> InlineEdit.State
sync detail state =
    if InlineEdit.isEditing state || InlineEdit.isSaving state || InlineEdit.isFailed state then
        state

    else
        InlineEdit.setValue detail.row.title state


{-| After a message of the editor: the title to send, if one was confirmed.
-}
confirmed : Locale -> Detail -> { before : InlineEdit.State, after : InlineEdit.State } -> ( InlineEdit.State, Maybe String )
confirmed l detail { before, after } =
    if not (InlineEdit.isSaving after) || InlineEdit.isSaving before then
        ( sync detail after, Nothing )

    else if detail.row.title /= InlineEdit.value after then
        ( told l detail after, Nothing )

    else
        ( after, InlineEdit.pending after )


{-| A conflict is one that can be tried again: about the title when somebody else changed it, and otherwise not about the
title at all.
-}
refused : Locale -> Maybe Detail -> Api.Failure -> InlineEdit.State -> InlineEdit.State
refused l current failure state =
    case current of
        Just detail ->
            if detail.row.title /= InlineEdit.value state then
                told l detail state

            else
                again failure.message (Locale.pick l { en = "The title is as it was. Try again to save yours.", nb = "Tittelen er som før. Prøv igjen for å lagre din." }) state

        Nothing ->
            InlineEdit.failed (Api.toProblem failure) state


told : Locale -> Detail -> InlineEdit.State -> InlineEdit.State
told l detail state =
    let
        theirs =
            detail.row.title
    in
    if InlineEdit.pending state == Just theirs then
        -- the two chose the same title
        InlineEdit.saved state

    else
        InlineEdit.setValue theirs state
            |> again (Locale.pick l { en = "Someone else renamed it first", nb = "Noen andre endret tittelen først" })
                (Locale.pick l
                    { en = "It is now “" ++ theirs ++ "”. Try again to use yours, or cancel to keep theirs."
                    , nb = "Den er nå «" ++ theirs ++ "». Prøv igjen for å bruke din, eller avbryt for å beholde deres."
                    }
                )


{-| `Remote.conflict` has no "Try again", which is the way to choose the own title here.
-}
again : String -> String -> InlineEdit.State -> InlineEdit.State
again title detail =
    InlineEdit.failed (Remote.problem Remote.unknown |> Remote.withTitle title |> Remote.withDetail detail)
