port module Ports exposing (copyToClipboard, printPage)

{-| The ports of the console. `public/boot.js` subscribes to each with one line.

`copyToClipboard` is the port of `Klar.CopyField`: the Copy button of the secret of a new key.
`printPage` asks the browser to print the page: the printed invoice (S19).

-}


port copyToClipboard : String -> Cmd msg


port printPage : () -> Cmd msg
