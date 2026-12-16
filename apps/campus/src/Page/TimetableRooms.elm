module Page.TimetableRooms exposing (buildingsOf, effectiveBuilding, lastPage, nonEmpty, ofBuilding, pager, roomsPerPage, shown)

{-| The rooms of the timetable's day view (S8): which building is shown, its rooms in code order, and
the page of ten rooms with its previous and next links. Split from `Page.Timetable`.
-}

import Api.Catalogue exposing (Room)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings exposing (Settings)
import Page.TimetableLesson exposing (text)


roomsPerPage : Int
roomsPerPage =
    10


nonEmpty : String -> Maybe String
nonEmpty value =
    if String.isEmpty value then
        Nothing

    else
        Just value


{-| The buildings of the active rooms, in order.
-}
buildingsOf : Remote (List Room) -> List String
buildingsOf rooms =
    rooms
        |> Remote.toMaybe
        |> Maybe.withDefault []
        |> List.filter .active
        |> List.map .building
        |> List.foldr
            (\b acc ->
                if List.member b acc then
                    acc

                else
                    b :: acc
            )
            []


{-| The building asked for, else B (the demo's), else the first one.
-}
effectiveBuilding : Remote (List Room) -> String -> String
effectiveBuilding rooms wanted =
    let
        all =
            buildingsOf rooms
    in
    if List.member wanted all then
        wanted

    else if List.member "B" all then
        "B"

    else
        List.head all |> Maybe.withDefault ""


{-| The active rooms of the building shown, by code.
-}
ofBuilding : Remote (List Room) -> String -> List Room
ofBuilding rooms wanted =
    let
        building =
            effectiveBuilding rooms wanted
    in
    rooms
        |> Remote.toMaybe
        |> Maybe.withDefault []
        |> List.filter (\r -> r.active && r.building == building)
        |> List.sortBy .code


lastPage : List Room -> Int
lastPage rooms =
    max 1 (ceiling (toFloat (List.length rooms) / toFloat roomsPerPage))


{-| The rooms of one page of the building.
-}
shown : Remote (List Room) -> String -> Int -> List Room
shown rooms building roomPage =
    let
        all =
            ofBuilding rooms building

        page =
            min roomPage (lastPage all)
    in
    all |> List.drop ((page - 1) * roomsPerPage) |> List.take roomsPerPage


{-| The links to the previous and next page of rooms, and where the page is; nothing when one page
holds all. `address` gives the address of a page.
-}
pager : Settings -> Locale -> (Int -> String) -> Int -> Int -> List (Html msg)
pager settings locale address roomPage roomCount =
    let
        pages =
            max 1 (ceiling (toFloat roomCount / toFloat roomsPerPage))

        page =
            min roomPage pages

        go id label target icon enabled =
            Button.view
                ([ Button.secondary, Button.icon icon, Button.id id, Button.settings settings ]
                    ++ (if enabled then
                            [ Button.href (Link.internal (address target)) ]

                        else
                            [ Button.disabled True ]
                       )
                )
                label
    in
    if roomCount <= roomsPerPage then
        []

    else
        [ go "timetable-rooms-previous" (text locale "Forrige rom" "Previous rooms") (page - 1) Icon.chevronLeft (page > 1)
        , go "timetable-rooms-next" (text locale "Neste rom" "Next rooms") (page + 1) Icon.chevronRight (page < pages)
        , Html.text
            (text locale "Rom " "Rooms "
                ++ String.fromInt ((page - 1) * roomsPerPage + 1)
                ++ "–"
                ++ String.fromInt (min roomCount (page * roomsPerPage))
                ++ text locale " av " " of "
                ++ String.fromInt roomCount
            )
        ]
