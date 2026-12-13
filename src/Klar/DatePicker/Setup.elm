module Klar.DatePicker.Setup exposing (Attribute(..), Config, invalid)

{-| The attributes of [Klar.DatePicker](Klar-DatePicker), in a module of their own so that
`invalid`, which only [Klar.DateTimePicker](Klar-DateTimePicker) needs (it draws one
message for the pair of fields), is not part of the public API.
-}

import Klar.Calendar as Calendar
import Klar.Date exposing (Date)
import Klar.Field as Field
import Klar.Locale exposing (Locale)
import Klar.Settings exposing (Settings)
import Klar.Theme exposing (Size)


{-| A setting of a date field.
-}
type Attribute msg
    = Attribute (Config -> Config)


{-| Everything the attributes set.
-}
type alias Config =
    { field : Field.Config
    , placeholder : Maybe String
    , disabled : Bool
    , readOnly : Bool
    , clearable : Bool
    , invalid : Bool
    , size : Size
    , locale : Locale
    , today : Maybe Date
    , min : Maybe Date
    , max : Maybe Date
    , disabledWhen : Date -> Bool
    , markers : List Calendar.Marker
    , weekNumbers : Bool
    , alignEnd : Bool
    , name : Maybe String
    }


{-| Marks the field as invalid without a message of its own: `aria-invalid` on the
input and the red border, for the date and time fields of a `DateTimePicker`, whose
message is drawn once below the pair.
-}
invalid : Bool -> Attribute msg
invalid given =
    Attribute (\config -> { config | invalid = given })
