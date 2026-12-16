module Page.StudentParts exposing (address, dash, identityItems)

{-| Pure helpers of the student page: the identity rows, the postal address and the dash for empty text.
-}

import Api.People exposing (Student)
import Copy.People as People
import Klar.DescriptionList as DescriptionList
import Klar.Settings as Settings


identityItems : Settings.Settings -> Student -> List (DescriptionList.Item msg)
identityItems settings student =
    let
        locale =
            Settings.locale settings
    in
    [ DescriptionList.text (People.number locale) student.number
    , DescriptionList.text (People.name locale) (student.firstName ++ " " ++ student.lastName)
    , DescriptionList.text (People.yearLabel locale) (String.fromInt student.yearLevel)
    , DescriptionList.text (People.groupLabel locale) (dash student.group)
    ]


dash : String -> String
dash text =
    if String.isEmpty text then
        "–"

    else
        text


address : Api.People.Detail -> String
address detail =
    [ detail.address, String.join " " (List.filter (not << String.isEmpty) [ detail.postalCode, detail.city ]) ]
        |> List.filter (not << String.isEmpty)
        |> String.join ", "
        |> dash
