port module Ports exposing (printPage)

{-| Browser facts only `window` can answer, kept out of `Main` so that it stays small.
`printPage` opens the print dialog of the browser (COMMON 1.19).
-}


port printPage : () -> Cmd msg
