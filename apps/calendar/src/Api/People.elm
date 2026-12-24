module Api.People exposing (Detail, Hour, Person, csv, detail, fetch, options, parameters, personDecoder, saveHours)

{-| The people of the company (N13a): `GET api/people` (the directory), `export.csv`, one person, and
the change of the person's own working hours.
-}

import Api exposing (Failure)
import Api.Csv as Csv
import Api.Write exposing (Request)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Url.Builder as Builder


{-| `offset` is the person's clock against UTC now, in minutes.
-}
type alias Person =
    { email : String
    , name : String
    , title : String
    , department : String
    , team : String
    , role : String
    , siteId : String
    , site : String
    , zone : String
    , offset : Int
    , managerEmail : String
    , manager : String
    , hasCalendar : Bool
    , hasAccount : Bool
    , active : Bool
    , version : Int
    }


{-| One stretch of work: the weekday from 1 (Monday), and "08:00" to "16:00" (or "24:00").
-}
type alias Hour =
    { weekday : Int, from : String, to : String }


type alias Detail =
    { person : Person, me : Bool, hours : List Hour, hoursSet : Bool, version : Int }


and : Decoder a -> Decoder (a -> b) -> Decoder b
and =
    Decode.map2 (|>)


personDecoder : Decoder Person
personDecoder =
    let
        text path =
            and (Decode.at path Decode.string)

        flag name =
            and (Decode.field name Decode.bool)
    in
    Decode.succeed Person
        |> text [ "email" ]
        |> text [ "name" ]
        |> text [ "title" ]
        |> text [ "department" ]
        |> text [ "team" ]
        |> text [ "role" ]
        |> text [ "site", "id" ]
        |> text [ "site", "name" ]
        |> text [ "zone" ]
        |> and (Decode.field "offsetMinutes" Decode.int)
        |> text [ "manager", "email" ]
        |> text [ "manager", "name" ]
        |> flag "hasCalendar"
        |> flag "hasAccount"
        |> flag "active"
        |> and (Decode.field "version" Decode.int)


detailDecoder : Decoder Detail
detailDecoder =
    Decode.field "item"
        (Decode.map5 Detail
            personDecoder
            (Decode.field "me" Decode.bool)
            (Decode.field "workingHours"
                (Decode.list (Decode.map3 Hour (Decode.field "weekday" Decode.int) (Decode.field "from" Decode.string) (Decode.field "to" Decode.string)))
            )
            (Decode.field "hoursSet" Decode.bool)
            (Decode.field "version" Decode.int)
        )


{-| The filters of the list, from the filter bar's rule. The names are the server's.
-}
parameters : List (Rule.Field Person) -> Rule.Rule -> List ( String, String )
parameters fields rule =
    [ "department", "site", "role", "active", "hasCalendar", "hasAccount" ]
        |> List.filterMap (\name -> Rule.valuesOf fields name rule |> Maybe.map (\values -> ( name, String.join "," values )))


fetch : List (Rule.Field Person) -> ServerList.Request -> (Result Problem (ServerList.Answer Person) -> msg) -> Cmd msg
fetch fields request toMsg =
    Api.call { method = "GET", path = Api.listUrl "people" (parameters fields request.rule) request, key = Nothing, body = Nothing }
        (Decode.map2 ServerList.Answer
            (Decode.field "items" (Decode.list personDecoder))
            (Decode.map Just (Decode.field "total" Decode.int))
        )
        (Result.mapError Api.toProblem >> toMsg)


csv : List (Rule.Field Person) -> { query : Table.Query, rule : Rule.Rule } -> (Result Problem String -> msg) -> Cmd msg
csv fields current toMsg =
    Csv.get toMsg (Csv.url "people" (parameters fields current.rule) current.query)


{-| The departments, as the guest picker names them.
-}
options : (Result Failure (List String) -> msg) -> Cmd msg
options =
    Api.call { method = "GET", path = "api/people?groups=1&q=", key = Nothing, body = Nothing }
        (Decode.field "groups" (Decode.list (Decode.map2 Tuple.pair (Decode.field "kind" Decode.string) (Decode.field "name" Decode.string)))
            |> Decode.map (List.filter (\( kind, _ ) -> kind == "department") >> List.map Tuple.second)
        )


detail : String -> (Result Failure Detail -> msg) -> Cmd msg
detail email =
    Api.call { method = "GET", path = Builder.relative [ "api", "people", email ] [], key = Nothing, body = Nothing } detailDecoder


saveHours : String -> Int -> List Hour -> Request Detail
saveHours email version hours =
    { method = "PATCH"
    , path = Builder.relative [ "api", "people", email, "working-hours" ] []
    , body =
        Encode.object
            [ ( "version", Encode.int version )
            , ( "hours"
              , Encode.list (\h -> Encode.object [ ( "weekday", Encode.int h.weekday ), ( "from", Encode.string h.from ), ( "to", Encode.string h.to ) ]) hours
              )
            ]
    , decoder = detailDecoder
    }
