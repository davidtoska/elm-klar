module Copy.Holidays exposing (name)

{-| The public holidays the server sends as a code (`server/holidays.go`), by name.
-}

import Klar.Locale as Locale exposing (Locale)


name : Locale -> String -> String
name l code =
    let
        t en nb =
            Locale.pick l { en = en, nb = nb }
    in
    case code of
        "newYear" ->
            t "New Year’s Day" "Første nyttårsdag"

        "epiphany" ->
            t "Epiphany" "Helligtrekongersdag"

        "martinLutherKingDay" ->
            t "Martin Luther King Jr. Day" "Martin Luther King-dagen"

        "presidentsDay" ->
            t "Presidents’ Day" "Presidentenes dag"

        "maundyThursday" ->
            t "Maundy Thursday" "Skjærtorsdag"

        "goodFriday" ->
            t "Good Friday" "Langfredag"

        "easterSunday" ->
            t "Easter Sunday" "Første påskedag"

        "easterMonday" ->
            t "Easter Monday" "Andre påskedag"

        "labourDay" ->
            t "Labour Day" "Arbeidernes dag"

        "earlyMayBankHoliday" ->
            t "Early May bank holiday" "Britisk fridag i mai"

        "constitutionDay" ->
            t "Constitution Day" "Grunnlovsdagen"

        "ascensionDay" ->
            t "Ascension Day" "Kristi himmelfartsdag"

        "whitSunday" ->
            t "Whit Sunday" "Første pinsedag"

        "whitMonday" ->
            t "Whit Monday" "Andre pinsedag"

        "springBankHoliday" ->
            t "Spring bank holiday" "Britisk vårfridag"

        "memorialDay" ->
            t "Memorial Day" "Memorial Day"

        "nationalDay" ->
            t "National Day" "Nasjonaldag"

        "juneteenth" ->
            t "Juneteenth" "Juneteenth"

        "midsummerEve" ->
            t "Midsummer Eve" "Midtsommeraften"

        "midsummerDay" ->
            t "Midsummer Day" "Midtsommerdag"

        "independenceDay" ->
            t "Independence Day" "USAs uavhengighetsdag"

        "summerBankHoliday" ->
            t "Summer bank holiday" "Britisk sommerfridag"

        "laborDay" ->
            t "Labor Day" "Arbeidernes dag i USA"

        "columbusDay" ->
            t "Columbus Day" "Columbusdagen"

        "allSaintsDay" ->
            t "All Saints’ Day" "Allehelgensdag"

        "veteransDay" ->
            t "Veterans Day" "Veterandagen"

        "thanksgiving" ->
            t "Thanksgiving" "Thanksgiving"

        "christmasEve" ->
            t "Christmas Eve" "Julaften"

        "christmasDay" ->
            t "Christmas Day" "Første juledag"

        "boxingDay" ->
            t "Boxing Day" "Andre juledag"

        "newYearsEve" ->
            t "New Year’s Eve" "Nyttårsaften"

        _ ->
            t "Public holiday" "Helligdag"
