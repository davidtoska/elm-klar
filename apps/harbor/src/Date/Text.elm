module Date.Text exposing (short)

{-| An ISO day of the server as the reader writes it; anything else is shown as it is.
-}

import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale exposing (Locale)


short : Locale -> String -> String
short locale iso =
    Date.fromIso iso |> Maybe.map (Format.date locale) |> Maybe.withDefault iso
