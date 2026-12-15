module Ui exposing
    ( assigneeText
    , categoryTone
    , nonEmpty
    , priorityTone
    , statusBadge
    , timeText
    )

{-| Small view helpers several pages share: tones of status categories and priorities,
the badge of a status, the text of an empty assignee, and a time in the person's zone.
-}

import Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Time


categoryTone : String -> Theme.Tone
categoryTone category =
    case category of
        "done" ->
            Theme.Success

        "doing" ->
            Theme.Primary

        _ ->
            Theme.Neutral


priorityTone : String -> Theme.Tone
priorityTone priority =
    case priority of
        "urgent" ->
            Theme.Danger

        "high" ->
            Theme.Warning

        "medium" ->
            Theme.Info

        _ ->
            Theme.Neutral


statusBadge : { a | statusCategory : String, statusName : String } -> Html msg
statusBadge issue =
    Badge.status (categoryTone issue.statusCategory) issue.statusName


assigneeText : Locale -> String -> String
assigneeText l name =
    if name == "" then
        Copy.unassigned l

    else
        name


nonEmpty : String -> Maybe String
nonEmpty value =
    if value == "" then
        Nothing

    else
        Just value


{-| A server timestamp in the zone and language of the user.
-}
timeText : Settings -> Time.Posix -> String
timeText settings posix =
    Settings.dateTime settings posix
