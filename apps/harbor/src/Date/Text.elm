module Date.Text exposing (either, moment, short)

{-| A day and a moment of the server as the reader writes them; anything else is shown as it is.
-}

import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)


{-| An ISO day, or the day of an ISO moment.
-}
short : Locale -> String -> String
short locale iso =
    if String.length iso == 10 || isMoment iso then
        Date.fromIso (String.left 10 iso) |> Maybe.map (Format.date locale) |> Maybe.withDefault iso

    else
        iso


isMoment : String -> Bool
isMoment iso =
    String.slice 10 11 iso == "T"


{-| For a value that may be a day, a moment or any other text.
-}
either : Settings -> String -> String
either settings value =
    if isMoment value then
        moment settings value

    else
        short (Settings.locale settings) value


{-| The day and the time, in the zone of the reader.
-}
moment : Settings -> String -> String
moment settings iso =
    Date.posixFromIso iso |> Maybe.map (Settings.dateTime settings) |> Maybe.withDefault iso
