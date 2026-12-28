module Teams exposing (byKey, conflict, conflictId, ended, fetchPeople, first, firstKey, keyOptions, notYours, options, ownedActions, owns, showConflict, startKey, timeZones)

{-| What the editors of a team's records share: which teams the person may write for (`ownsTeam` on the server), the
people to choose from, and the two notices that stand above a form.
-}

import Api
import Api.OnCall exposing (Person)
import Context exposing (Context, Out(..))
import Copy.OnCall as Copy
import Html exposing (Html)
import Json.Decode as D
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme


owns : Context -> Int -> Bool
owns ctx teamId =
    ctx.user.role == "admin" || List.any (\t -> t.id == teamId) ctx.user.teams


{-| The team a record names by its key.
-}
byKey : Context -> String -> Maybe { id : Int, name : String }
byKey ctx key =
    List.filter (\t -> t.key == key) ctx.teams |> List.head |> Maybe.map (\t -> { id = t.id, name = t.name })


{-| The controls that change a team's record: open to the team; anyone else sees whose it is beside the disabled ones.
-}
ownedActions : Context -> { team | id : Int, name : String } -> (Bool -> List (Html msg)) -> List (Html msg)
ownedActions ctx team controls =
    if owns ctx team.id then
        controls True

    else
        Text.text (Copy.ownedBy (Settings.locale ctx.settings) team.name) :: controls False


options : Context -> List (Select.Option Int)
options ctx =
    List.filter (\t -> owns ctx t.id) ctx.teams |> List.map (\t -> Select.option t.id t.name)


{-| `options` for a record that names its team by the key.
-}
keyOptions : Context -> List (Select.Option String)
keyOptions ctx =
    List.filter (\t -> owns ctx t.id) ctx.teams |> List.map (\t -> Select.option t.key t.name)


firstKey : Context -> Maybe String
firstKey ctx =
    List.head ctx.user.teams |> Maybe.map .key


{-| The team a copy starts with: the one of the record it is copied from, or the person's own first team when the
person may not write for that one.
-}
startKey : Context -> String -> Maybe String
startKey ctx key =
    if byKey ctx key |> Maybe.map (.id >> owns ctx) |> Maybe.withDefault False then
        Just key

    else
        firstKey ctx


first : Context -> Maybe Int
first ctx =
    List.head ctx.user.teams |> Maybe.map .id


fetchPeople : Locale -> (Result Remote.Problem (List Person) -> msg) -> Cmd msg
fetchPeople l toMsg =
    Api.get l
        "/users?active=1&pageSize=200&sort=name&dir=asc"
        (D.field "items" (D.list (D.map2 Person (D.field "id" D.int) (D.field "name" D.string))))
        toMsg


timeZones : List String
timeZones =
    [ "Europe/Oslo", "Europe/Stockholm", "Europe/Copenhagen", "Europe/Helsinki", "Europe/London", "Europe/Berlin", "UTC", "America/New_York", "America/Los_Angeles", "Asia/Kolkata", "Asia/Singapore", "Australia/Sydney" ]


ended : Remote.Problem -> List Out
ended failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        []


{-| In place of a form the server would refuse (403 `notYourTeam`).
-}
notYours : Context -> String -> Html msg
notYours ctx team =
    Alert.view [ Alert.tone Theme.Info, Alert.id "not-your-team", Alert.settings ctx.settings ] (Copy.notYours (Settings.locale ctx.settings) team)


{-| Above the form, while Save is below it: whoever shows it gives it the focus too (`showConflict`).
-}
conflict : Context -> msg -> Bool -> Html msg
conflict ctx useTheirs shown =
    let
        l =
            Settings.locale ctx.settings
    in
    if shown then
        Alert.view
            [ Alert.tone Theme.Warning
            , Alert.id conflictId
            , Alert.actions [ Button.view [ Button.small, Button.id "use-theirs", Button.onClick useTheirs, Button.settings ctx.settings ] (Copy.useTheirs l) ]
            , Alert.settings ctx.settings
            ]
            (Copy.conflict l)

    else
        Html.text ""


{-| Brings the notice of a conflict into view when there is one, with the keyboard in it.
-}
showConflict : String -> msg -> Maybe theirs -> Cmd msg
showConflict id shown theirs =
    if theirs == Nothing then
        Cmd.none

    else
        Klar.focus id shown


conflictId : String
conflictId =
    "edit-conflict"
