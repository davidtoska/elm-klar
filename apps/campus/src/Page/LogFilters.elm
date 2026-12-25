module Page.LogFilters exposing
    ( Filters
    , defaults
    , describe
    , fromQuery
    , fromRule
    , names
    , params
    , ruleOf
    , seededViews
    , statuses
    , years
    )

{-| The filters of the absence log: the required range, what the address carries, the `Rule` a
saved view holds (everything but the range) and the two views a person starts with.
-}

import Api.AbsenceLog exposing (LogRow)
import Api.People exposing (Group)
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule exposing (Rule)
import Klar.SavedViews as SavedViews exposing (SavedView)
import Url


type alias Filters =
    { from : String
    , to : String
    , status : String
    , year : String
    , group : String
    , section : String
    , noNotice : String
    }


defaults : String -> String -> Filters
defaults from to =
    { from = from, to = to, status = "", year = "", group = "", section = "", noNotice = "" }


statuses : List String
statuses =
    [ "absent", "late", "excused" ]


years : List String
years =
    [ "8", "9", "10", "11", "12", "13" ]


{-| The names of the filters in the address and to the server.
-}
names : List String
names =
    [ "from", "to", "status", "yearLevel", "group", "section", "noNotice" ]


params : Filters -> List ( String, String )
params f =
    List.filter (\( _, value ) -> value /= "")
        [ ( "from", f.from )
        , ( "to", f.to )
        , ( "status", f.status )
        , ( "yearLevel", f.year )
        , ( "group", f.group )
        , ( "section", f.section )
        , ( "noNotice", f.noNotice )
        ]


{-| The filters an address says, with the given range where it has none.
-}
fromQuery : Filters -> String -> Filters
fromQuery fallback query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Url.percentDecode value |> Maybe.map (Tuple.pair name)

                            _ ->
                                Nothing
                    )

        get name =
            pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

        known allowed value =
            if List.member value allowed then
                value

            else
                ""

        whole value =
            String.toInt value |> Maybe.map String.fromInt |> Maybe.withDefault ""

        day name other =
            if String.length (get name) == 10 then
                get name

            else
                other
    in
    { from = day "from" fallback.from
    , to = day "to" fallback.to
    , status = known statuses (get "status")
    , year = known years (get "yearLevel")
    , group = whole (get "group")
    , section = whole (get "section")
    , noNotice = known [ "true" ] (get "noNotice")
    }


fields : Locale -> List Group -> List (Rule.Field LogRow)
fields locale groups =
    [ Rule.choiceField "status" (Locale.pick locale { nb = "Status", en = "Status" }) (List.map (\s -> { value = s, label = statusName locale s }) statuses) .status
    , Rule.choiceField "yearLevel" (Locale.pick locale { nb = "Trinn", en = "Year" }) (List.map (\y -> { value = y, label = y }) years) (\_ -> "")
    , Rule.choiceField "group"
        (Locale.pick locale { nb = "Klasse", en = "Group" })
        (List.map (\g -> { value = String.fromInt g.id, label = g.name }) groups)
        .group
    , Rule.choiceField "noNotice" (Locale.pick locale { nb = "Uten melding", en = "No notice" }) [ { value = "true", label = Locale.pick locale { nb = "Ja", en = "Yes" } } ] (\_ -> "")
    ]


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "absent" ->
            Locale.pick locale { nb = "Udokumentert fravær", en = "Absent" }

        "late" ->
            Locale.pick locale { nb = "For sent", en = "Late" }

        _ ->
            Locale.pick locale { nb = "Dokumentert fravær", en = "Excused" }


{-| The filters except the range and the section (a section is of one term: no view keeps it), as the rule a saved view keeps.
-}
ruleOf : Filters -> Rule
ruleOf f =
    Rule.allOf (params f |> List.filter (\( n, _ ) -> n /= "from" && n /= "to" && n /= "section") |> List.map (\( name, value ) -> Rule.is name value))


fromRule : Locale -> List Group -> Rule -> Filters -> Filters
fromRule locale groups rule current =
    let
        one name =
            Rule.valuesOf (fields locale groups) name rule |> Maybe.andThen List.head |> Maybe.withDefault ""
    in
    { current | status = one "status", year = one "yearLevel", group = one "group", noNotice = one "noNotice" }


{-| The filters in words, for the confirmation of a bulk action: the range, the section by its
name (when one is chosen) and the rule.
-}
describe : Locale -> List Group -> String -> Filters -> String
describe locale groups sectionName f =
    f.from
        ++ " – "
        ++ f.to
        ++ "; "
        ++ (if f.section == "" then
                ""

            else
                Locale.pick locale { nb = "Gruppe ", en = "Section " } ++ sectionName ++ "; "
           )
        ++ Rule.describe locale (fields locale groups) (ruleOf f)


seededViews : Locale -> List SavedView
seededViews locale =
    let
        base =
            defaults "" ""
    in
    [ SavedViews.savedView (Locale.pick locale { nb = "Fravær uten melding", en = "Absence without notice" }) (ruleOf { base | status = "absent", noNotice = "true" })
        |> SavedViews.withKey "no-notice"
    , SavedViews.savedView (Locale.pick locale { nb = "Forsentkomminger", en = "Late arrivals" }) (ruleOf { base | status = "late" })
        |> SavedViews.withKey "late"
    ]
