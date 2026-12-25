module Page.StudentFilters exposing
    ( Filters
    , allowed
    , describe
    , fromQuery
    , fromRule
    , names
    , noFilters
    , params
    , ruleOf
    , seededViews
    , setChronic
    , setGroup
    , setStatus
    , setYear
    , statuses
    , years
    )

{-| The filters of the students list (year, group, status): what the address carries, the
`Rule` a saved view holds, and the two views every person starts with.
-}

import Api.People exposing (Group, StudentRow)
import Copy
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule exposing (Rule)
import Klar.SavedViews as SavedViews exposing (SavedView)
import Url


type alias Filters =
    { year : String
    , group : String
    , status : String
    , chronic : String
    }


noFilters : Filters
noFilters =
    { year = "", group = "", status = "", chronic = "" }


{-| Absence is not for every role: without the right to read it, the list is never asked for it.
-}
allowed : { attendance : Bool } -> Filters -> Filters
allowed may filters =
    if may.attendance then
        filters

    else
        { filters | chronic = "" }


{-| Chronic absence on or off.
-}
setChronic : Bool -> Filters -> Filters
setChronic on filters =
    { filters
        | chronic =
            if on then
                "true"

            else
                ""
    }


setYear : String -> Filters -> Filters
setYear year filters =
    { filters | year = year }


setStatus : String -> Filters -> Filters
setStatus status filters =
    { filters | status = status }


setGroup : String -> Filters -> Filters
setGroup group filters =
    { filters | group = group }


years : List String
years =
    [ "8", "9", "10", "11", "12", "13" ]


statuses : List String
statuses =
    [ "active", "leave", "admitted", "graduated", "withdrawn" ]


{-| The names of the filters in the address and to the server.
-}
names : List String
names =
    [ "yearLevel", "group", "status", "chronic" ]


params : Filters -> List ( String, String )
params f =
    List.filter (\( _, value ) -> value /= "")
        [ ( "yearLevel", f.year )
        , ( "group", f.group )
        , ( "status", f.status )
        , ( "chronic", f.chronic )
        ]


fromQuery : String -> Filters
fromQuery query =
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

        known choices value =
            if List.member value choices then
                value

            else
                ""

        whole value =
            String.toInt value |> Maybe.map String.fromInt |> Maybe.withDefault ""
    in
    { year = known years (get "yearLevel")
    , group = whole (get "group")
    , status = known statuses (get "status")
    , chronic = known [ "true" ] (get "chronic")
    }


{-| The fields a saved view can say something about: three choices.
-}
fields : Locale -> List Group -> List (Rule.Field StudentRow)
fields locale groups =
    [ Rule.choiceField "yearLevel" (Locale.pick locale { nb = "Trinn", en = "Year" }) (List.map (\y -> { value = y, label = y }) years) (.yearLevel >> String.fromInt)
    , Rule.choiceField "group"
        (Locale.pick locale { nb = "Klasse", en = "Group" })
        (List.map (\g -> { value = String.fromInt g.id, label = g.name }) groups)
        .group
    , Rule.choiceField "status" (Locale.pick locale { nb = "Status", en = "Status" }) (List.map (\s -> { value = s, label = Copy.statusName locale s }) statuses) .status
    , Rule.choiceField "chronic" (Locale.pick locale { nb = "Kronisk fravær", en = "Chronic absence" }) [ { value = "true", label = Locale.pick locale { nb = "Ja", en = "Yes" } } ] (\_ -> "")
    ]


{-| The filters as the rule a saved view keeps: "all of" the filters that are set.
-}
ruleOf : Filters -> Rule
ruleOf f =
    Rule.allOf (List.map (\( name, value ) -> Rule.is name value) (params f))


{-| The filters a rule says; whatever it does not limit to one value stays empty.
-}
fromRule : Locale -> List Group -> Rule -> Filters
fromRule locale groups rule =
    let
        one name =
            Rule.valuesOf (fields locale groups) name rule |> Maybe.andThen List.head |> Maybe.withDefault ""
    in
    { year = one "yearLevel", group = one "group", status = one "status", chronic = one "chronic" }


describe : Locale -> List Group -> Filters -> String
describe locale groups f =
    Rule.describe locale (fields locale groups) (ruleOf f)


{-| "Year 10" and "On leave", what a person sees before they save a view of their own.
-}
seededViews : Locale -> List SavedView
seededViews locale =
    [ SavedViews.savedView (Locale.pick locale { nb = "Trinn 10", en = "Year 10" }) (ruleOf { noFilters | year = "10" })
        |> SavedViews.withKey "year-10"
    , SavedViews.savedView (Locale.pick locale { nb = "I permisjon", en = "On leave" }) (ruleOf { noFilters | status = "leave" })
        |> SavedViews.withKey "on-leave"
    , SavedViews.savedView (Locale.pick locale { nb = "Tatt opp til 2027/28", en = "Admitted for 2027/28" }) (ruleOf { noFilters | status = "admitted" })
        |> SavedViews.withKey "admitted-next-year"
    , SavedViews.savedView (Locale.pick locale { nb = "Kronisk fravær", en = "Chronic absence" }) (ruleOf { noFilters | chronic = "true" })
        |> SavedViews.withKey "chronic-absence"
    ]
