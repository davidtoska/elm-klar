module Klar.UploadQueue.Pick exposing (addsAtOnce)

{-| When `UploadQueue.addImmediately` sends files straight to `onAdd`: kept apart
from `Klar.UploadQueue` so it can be tested without real browser files, which a
test cannot make.
-}


{-| Whether a staging message, with `addImmediately` on, goes to `onAdd` instead
of staging. `before` and `after` are the staging before and after the message:
its accepted files and how many entries it has (accepted and rejected). `ready`
is `canAdd` of the staging after it.

Only a choice, drop or paste that brings new accepted files adds: the entries
did not become fewer (a removal does) and the accepted files changed (a drag over
the zone changes nothing). The refused files of the choice stay in staging:
`FileDrop` brings them in a message of their own. A batch that is not ready
(changed rules, no browser files) stays in staging, to be fixed and added by hand.

-}
addsAtOnce : { before : { accepted : List a, count : Int }, after : { accepted : List a, count : Int }, ready : Bool } -> Bool
addsAtOnce { before, after, ready } =
    ready && after.count >= before.count && after.accepted /= before.accepted
