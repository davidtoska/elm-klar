module Ui exposing
    ( Attempt
    , attemptAnswered
    , attemptKey
    , dateText
    , dateTimeText
    , days
    , driverTone
    , errorOf
    , exceptionTone
    , exportLink
    , failureAlert
    , kg
    , kilos
    , km
    , link
    , money
    , orderTone
    , otherDepot
    , posixOr
    , priorityTone
    , routeTone
    , statusOptions
    , stopTone
    , vehicleTone
    , weight
    , windowMinutes
    , windowText
    )

{-| Helpers every page shares: the Idempotency-Key of a write, the colour of a status and the way a server timestamp is shown.
-}

import Api exposing (Failure)
import Clock
import Context exposing (Context)
import Copy
import Copy.Failure as Failure
import Copy.Orders as Words
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Date as Date
import Klar.Format as Format
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Time



-- IDEMPOTENCY


{-| The key and body of the last write that has no answer yet.
-}
type alias Attempt =
    Maybe { key : String, body : String }


{-| A retry of the same body reuses the key of the attempt that got no answer, so the
server cannot apply it twice; anything else gets the fresh key.
-}
attemptKey : String -> Attempt -> String -> ( String, Attempt )
attemptKey fresh attempt body =
    case attempt of
        Just previous ->
            if previous.body == body then
                ( previous.key, attempt )

            else
                ( fresh, Just { key = fresh, body = body } )

        Nothing ->
            ( fresh, Just { key = fresh, body = body } )


{-| After a reply the key is spent, except when the server never answered (network,
timeout, 5xx): then the user's retry must be the same write.
-}
attemptAnswered : Maybe Failure -> Attempt -> Attempt
attemptAnswered failure attempt =
    case failure of
        Just f ->
            if f.status == 0 || f.status >= 500 then
                attempt

            else
                Nothing

        Nothing ->
            Nothing



-- TEXT


kg : Settings.Settings -> Int -> String
kg settings amount =
    Format.int (Settings.locale settings) amount ++ " kg"


{-| Grams as whole kilos, rounded the same way on every page. (What a vehicle can still take is the
one number that is rounded down where it is shown.)
-}
kilos : Int -> Int
kilos grams =
    (grams + 500) // 1000


weight : Settings.Settings -> Int -> String
weight settings grams =
    kg settings (kilos grams)


km : Settings.Settings -> Int -> String
km settings amount =
    Format.int (Settings.locale settings) amount ++ " km"


{-| Money from the server's minor units (øre), as Klar writes it in tiles, tables and fields.
-}
money : Context -> Int -> String
money ctx minor =
    Money.fromMinor Money.nok minor |> Maybe.map (Money.toString ctx.locale) |> Maybe.withDefault ""


{-| Why the actions of a record are not here: a dispatcher changes only the own depots.
-}
otherDepot : Context -> String -> Html msg
otherDepot ctx depotName =
    Alert.view [ Alert.tone Theme.Info, Alert.id "other-depot", Alert.settings ctx.settings ] (Copy.otherDepot ctx.locale depotName)


{-| A server timestamp (RFC 3339) in the language and zone of the settings.
-}
dateTimeText : Settings.Settings -> String -> String
dateTimeText settings iso =
    case Date.posixFromIso iso of
        Just posix ->
            Settings.dateTime settings posix

        Nothing ->
            iso


posixOr : String -> Time.Posix
posixOr iso =
    Date.posixFromIso iso |> Maybe.withDefault (Time.millisToPosix 0)


dateText : Settings.Settings -> String -> String
dateText settings iso =
    case Date.fromIso (String.left 10 iso) of
        Just date ->
            Format.date (Settings.locale settings) date

        Nothing ->
            iso


{-| The first and the last day of something; one date when it is a single day.
-}
days : Settings.Settings -> String -> String -> String
days settings from to =
    if from == to then
        dateText settings from

    else
        dateText settings from ++ " – " ++ dateText settings to


{-| What went wrong, if anything did.
-}
errorOf : Result x a -> Maybe x
errorOf result =
    case result of
        Err x ->
            Just x

        Ok _ ->
            Nothing


windowText : Settings.Settings -> String -> String -> String
windowText settings start end =
    case ( Date.posixFromIso start, Date.posixFromIso end ) of
        ( Just a, Just b ) ->
            Settings.dateTime settings a ++ " – " ++ Settings.time settings b

        _ ->
            start ++ " – " ++ end


{-| A window given as minutes of the local day, as 07:30 - 09:30.
-}
windowMinutes : Int -> Int -> String
windowMinutes from to =
    Clock.window from to


link : Settings.Settings -> String -> String -> Html msg
link settings path label =
    Link.view [ Link.settings settings ] (Link.internal path) label


failureAlert : Settings.Settings -> Failure -> Html msg
failureAlert settings failure =
    Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ] (Failure.text (Settings.locale settings) failure)



-- TONES


orderTone : String -> Theme.Tone
orderTone status =
    case status of
        "delivered" ->
            Theme.Success

        "failed" ->
            Theme.Danger

        "dispatched" ->
            Theme.Info

        "out" ->
            Theme.Info

        "on_hold" ->
            Theme.Warning

        "planned" ->
            Theme.Primary

        _ ->
            Theme.Neutral


stopTone : String -> Theme.Tone
stopTone status =
    case status of
        "delivered" ->
            Theme.Success

        "failed" ->
            Theme.Danger

        "partial" ->
            Theme.Warning

        _ ->
            Theme.Neutral


priorityTone : String -> Theme.Tone
priorityTone priority =
    case priority of
        "critical" ->
            Theme.Danger

        "express" ->
            Theme.Warning

        _ ->
            Theme.Neutral


vehicleTone : String -> Theme.Tone
vehicleTone status =
    case status of
        "in_service" ->
            Theme.Success

        "workshop" ->
            Theme.Warning

        _ ->
            Theme.Neutral


routeTone : String -> Theme.Tone
routeTone status =
    case status of
        "completed" ->
            Theme.Success

        "out" ->
            Theme.Info

        "loading" ->
            Theme.Warning

        "published" ->
            Theme.Primary

        _ ->
            Theme.Neutral


exceptionTone : String -> Theme.Tone
exceptionTone status =
    if status == "open" then
        Theme.Warning

    else
        Theme.Success


driverTone : Bool -> Theme.Tone
driverTone active =
    if active then
        Theme.Success

    else
        Theme.Neutral


{-| The options of a status `Select`, each with its text in the language.
-}
statusOptions : Locale.Locale -> List String -> List (Select.Option String)
statusOptions locale values =
    List.map (\value -> Select.option value (Copy.status locale value)) values


{-| The CSV file of a list as it is cut now: the server's whole answer, not the page.
A `Link.serverFile`, so the application does not take the click as navigation and the address stays.
-}
exportLink : Context -> String -> Html msg
exportLink ctx url =
    Link.view [ Link.id "export-csv", Link.settings ctx.settings ] (Link.serverFile { url = url, fileName = "fleet-export.csv" }) (Words.exportCsv ctx.locale)
