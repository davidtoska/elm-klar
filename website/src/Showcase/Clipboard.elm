port module Showcase.Clipboard exposing (copyToClipboard)

{-| The website's clipboard port for `Klar.CopyField`: `index.html` subscribes to it with
`navigator.clipboard.writeText`, as an application does.
-}


{-| Write the text to the clipboard.
-}
port copyToClipboard : String -> Cmd msg
