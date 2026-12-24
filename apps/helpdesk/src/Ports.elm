port module Ports exposing (copyToClipboard, printPage, savePreferences)

{-| The three ports, each one line in `public/boot.js`: the preferences in `localStorage`, the
browser's print dialog and the clipboard (`Klar.CopyField`).
-}


port savePreferences : String -> Cmd msg


port printPage : () -> Cmd msg


port copyToClipboard : String -> Cmd msg
