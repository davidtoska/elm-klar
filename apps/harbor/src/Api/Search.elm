module Api.Search exposing (Group, Hit, one, search)

{-| `P/search`: up to eight records of each kind the person may read, with the number there are.
-}

import Api
import Json.Decode as D exposing (Decoder)
import Klar.Remote as Remote
import Url.Builder


type alias Hit =
    { kind : String, id : String, number : String, title : String, status : String }


type alias Group =
    { kind : String, total : Int, items : List Hit }


search : (String -> String) -> String -> (Result Remote.Problem (List Group) -> msg) -> Cmd msg
search scope text toMsg =
    Api.get (scope (Url.Builder.relative [ "search" ] [ Url.Builder.string "q" text ])) decoder toMsg


{-| One record by its id: its name for the list of recent records.
-}
one : (String -> String) -> String -> String -> (Result Remote.Problem (List Group) -> msg) -> Cmd msg
one scope kind id toMsg =
    Api.get (scope (Url.Builder.relative [ "search" ] [ Url.Builder.string "kind" kind, Url.Builder.string "id" id ])) decoder toMsg


decoder : Decoder (List Group)
decoder =
    D.field "groups" (D.list (D.map3 Group (D.field "kind" D.string) (D.field "total" D.int) (D.field "items" (D.list hitDecoder))))


hitDecoder : Decoder Hit
hitDecoder =
    D.map5 Hit (D.field "kind" D.string) (D.field "id" D.string) (D.field "number" D.string) (D.field "title" D.string) (D.field "status" D.string)
