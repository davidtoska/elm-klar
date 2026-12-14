module Ui exposing
    ( Attempt
    , Ctx
    , attemptAnswered
    , attemptKey
    , dateText
    , dateTimeText
    , driverTone
    , exceptionTone
    , exportLink
    , failureAlert
    , kg
    , link
    , orderTone
    , posixOr
    , priorityTone
    , routeTone
    , staff
    , statusOptions
    , t
    , vehicleTone
    , windowMinutes
    , windowText
    )

{-| Helpers every page shares: the context a page receives, the Idempotency-Key of a
write, the colour of a status and the way a server timestamp is shown.
-}

import Api exposing (Failure)
import Browser.Navigation as Nav
import Clock
import Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Date as Date
import Klar.Format as Format
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Time


{-| What Main gives a page on every message. `key` is fresh for every message, so a
write that starts now can use it as its Idempotency-Key.
-}
type alias Ctx =
    { settings : Settings.Settings
    , navKey : Nav.Key
    , key : String
    , user : Api.User
    }


t : Settings.Settings -> Copy.Key -> String
t settings =
    Copy.text (Settings.locale settings)


staff : Ctx -> Bool
staff ctx =
    ctx.user.role /= "driver"



-- IDEMPOTENCY


{-| The key and body of the last write that has no answer yet.
-}
type alias Attempt =
    Maybe { key : String, body : String }


{-| A retry of the same body reuses the key of the attempt that got no answer, so the
server cannot apply it twice; anything else gets the fresh key.
-}
attemptKey : Ctx -> Attempt -> String -> ( String, Attempt )
attemptKey ctx attempt body =
    case attempt of
        Just previous ->
            if previous.body == body then
                ( previous.key, attempt )

            else
                ( ctx.key, Just { key = ctx.key, body = body } )

        Nothing ->
            ( ctx.key, Just { key = ctx.key, body = body } )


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
    Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ] failure.message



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

        "in_progress" ->
            Theme.Info

        "dispatched" ->
            Theme.Primary

        "planned" ->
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
A `download` link, so the application does not take the click as navigation and the address stays.
-- KLAR GAP: `Klar.Link` has no link to a server file that the browser downloads (`internal`
is taken by the router), so this is a plain anchor.
-}
exportLink : Settings.Settings -> String -> Html msg
exportLink settings url =
    Html.a [ Attr.href url, Attr.download "", Attr.id "export-csv" ] [ Html.text (t settings Copy.ExportCsv) ]
