module Api.Calendars exposing (Item, entry, fetch, subscribe)

{-| Every calendar the person has a role on (N19b), also those taken off their list:
`GET api/calendars`, and `POST` and `DELETE api/calendars/<id>/subscribe`.
-}

import Api exposing (Failure)
import Api.Write exposing (Request)
import Gcal exposing (AccessRole, CalendarEntry)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Url


{-| `people` is how many the owner shares it with, themselves counted; 0 when it is not told.
`external` is a copy of a Google calendar.
-}
type alias Item =
    { id : String, name : String, description : String, zone : String, role : AccessRole, color : String, primary : Bool, listed : Bool, owner : String, people : Int, external : Bool }


decoder : Decoder Item
decoder =
    Decode.succeed Item
        |> and (Decode.field "id" Decode.string)
        |> and (Decode.field "name" Decode.string)
        |> and (Decode.field "description" Decode.string)
        |> and (Decode.field "zone" Decode.string)
        |> and (Decode.field "role" (Decode.map Gcal.accessRoleFromString Decode.string))
        |> and (Decode.field "color" Decode.string)
        |> and (Decode.field "primary" Decode.bool)
        |> and (Decode.field "listed" Decode.bool)
        |> and (Decode.at [ "owner", "name" ] Decode.string)
        |> and (Decode.oneOf [ Decode.field "people" Decode.int, Decode.succeed 0 ])
        |> and (Decode.field "kind" (Decode.map ((==) "external") Decode.string))


and : Decoder a -> Decoder (a -> b) -> Decoder b
and =
    Decode.map2 (|>)


fetch : (Result Failure (List Item) -> msg) -> Cmd msg
fetch =
    Api.call { method = "GET", path = "api/calendars", key = Nothing, body = Nothing } (Decode.field "items" (Decode.list decoder))


{-| Put it on the person's list (`True`) or take it off.
-}
subscribe : String -> Bool -> Request Item
subscribe id listed =
    { method =
        if listed then
            "POST"

        else
            "DELETE"
    , path = "api/calendars/" ++ Url.percentEncode id ++ "/subscribe"
    , body = Encode.object []
    , decoder = Decode.field "item" decoder
    }


{-| The calendar as the sharing and settings form knows it.
-}
entry : Item -> CalendarEntry
entry item =
    { id = item.id
    , summary = item.name
    , description = item.description
    , timeZone = item.zone
    , backgroundColor = item.color
    , foregroundColor = ""
    , accessRole = item.role
    , primary = item.primary
    , selected = True
    }
