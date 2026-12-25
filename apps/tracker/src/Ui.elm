module Ui exposing
    ( assigneeText
    , beside
    , categoryTone
    , dayText
    , nonEmpty
    , periodText
    , pointsText
    , priorityTone
    , statusBadge
    , timeText
    )

{-| Small view helpers several pages share: tones of status categories and priorities,
the badge of a status, the text of an empty assignee, and a time in the person's zone.
-}

import Api exposing (Issue)
import Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Date as Date
import Klar.Format as Format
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


{-| The row beside the one with this id: the next one, else the one before. The keyboard goes there when
a row goes away with the button that had the focus.
-}
beside : (row -> id) -> id -> List row -> Maybe row
beside idOf id rows =
    case rows of
        [] ->
            Nothing

        row :: rest ->
            if idOf row == id then
                List.head rest

            else
                case beside idOf id rest of
                    Just found ->
                        Just found

                    Nothing ->
                        if List.any (\r -> idOf r == id) rest then
                            Just row

                        else
                            Nothing


nonEmpty : String -> Maybe String
nonEmpty value =
    if value == "" then
        Nothing

    else
        Just value


{-| A day of the API ("2026-12-16") as the language writes it, and nothing for no day.
-}
dayText : Settings -> String -> String
dayText settings iso =
    Date.fromIso iso |> Maybe.map (Format.date (Settings.locale settings)) |> Maybe.withDefault iso


periodText : Settings -> { a | startDate : String, endDate : String } -> String
periodText settings { startDate, endDate } =
    dayText settings startDate ++ " – " ++ dayText settings endDate


{-| The points of an issue, or that it has no estimate.
-}
pointsText : Locale -> Issue -> String
pointsText l issue =
    Api.pointsOf issue |> Maybe.map String.fromInt |> Maybe.withDefault (Copy.notEstimated l)


{-| A server timestamp in the zone and language of the user.
-}
timeText : Settings -> Time.Posix -> String
timeText settings posix =
    Settings.dateTime settings posix
