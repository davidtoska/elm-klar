port module Ports exposing (copyToClipboard)

{-| The port of `Klar.CopyField`: the Copy button of the secret of a new key. `public/boot.js`
subscribes to it with one line.
-}


port copyToClipboard : String -> Cmd msg
