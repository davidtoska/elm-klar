module Page.Ticket.Kept exposing (composer, resume)

{-| The reply box across a sign-in. The session can end while somebody is typing (it expired, or
the account signed out elsewhere): what the server does not have yet waits in the page, and is
in the box again when the same person has signed in.
-}

import Page.Ticket.Composer as Composer
import Page.Ticket.Draft as Draft


{-| The reply box to keep when the session ends. A text the server has as a draft comes from
there; a send that was on its way is answered by nobody now, and its key makes a second try the
same write.
-}
composer : Composer.State -> Composer.State
composer state =
    if state.pending || Draft.waits state.draft then
        { state | pending = False, draft = Draft.Unsaved, draftSeq = state.draftSeq + 1 }

    else
        let
            fresh =
                Composer.init state.ticketId
        in
        { fresh | writes = state.writes, draftSeq = state.draftSeq + 1 }


{-| The same ticket is opened again: a text that waits is saved after the usual pause.
-}
resume : Composer.State -> ( Composer.State, Cmd Composer.Msg )
resume state =
    if not state.pending && state.loaded && state.draft == Draft.Unsaved then
        ( { state | draftSeq = state.draftSeq + 1 }, Composer.draftTimer (state.draftSeq + 1) )

    else
        ( state, Cmd.none )
