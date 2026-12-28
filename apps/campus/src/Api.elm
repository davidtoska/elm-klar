module Api exposing
    ( Write
    , current
    , exportUrl
    , fieldMessage
    , get
    , listUrl
    , query
    , reason
    , whenValid
    , write
    , writeAnew
    )

{-| The ways a page asks the server: `get`, `query`, `write` and `writeAnew`. `Klar.Api` makes the requests and
reads every answer, so a failure is a Klar `Remote.Problem` from the start; `Transport` sends them. The types and
decoders of each area live in `Api.<Area>`.
-}

import Dict
import Json.Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Transport
import Url.Builder



-- LOADS


get : Locale -> String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get language path decoder =
    Transport.send language (KlarApi.get path decoder)


{-| A question that needs a body (a count, a preview, a sign-in). It changes nothing, so it has no key.
-}
query : { language : Locale, path : String, body : Encode.Value, decoder : Decoder a, toMsg : Result Remote.Problem a -> msg } -> Cmd msg
query config =
    Transport.send config.language (KlarApi.query config.path config.body config.decoder) config.toMsg



-- WRITES


{-| One change of the server's data. The answer is a `KlarApi.Reply`, which the page takes in with `KlarApi.settle`.
-}
type alias Write a msg =
    { language : Locale
    , method : String
    , path : String
    , body : Maybe Encode.Value
    , decoder : Decoder a
    , toMsg : KlarApi.Reply a -> msg
    }


{-| A write whose retry after a lost answer is the same write: for what adds something, and for what carries the
version that this very change raises.
-}
write : Write a msg -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
write config keys =
    KlarApi.write { method = config.method, url = config.path, body = config.body } config.decoder keys
        |> Tuple.mapSecond (\request -> Transport.send config.language request config.toMsg)


{-| A write that is new at every press: for what says how things shall be, and does no harm when it is done twice.
-}
writeAnew : Write a msg -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
writeAnew config keys =
    KlarApi.writeAnew { method = config.method, url = config.path, body = config.body } config.decoder keys
        |> Tuple.mapSecond (\request -> Transport.send config.language request config.toMsg)


{-| The write of a form, which is made only when the form had something to send (`attempt.request`). A form that is
refused in the browser takes no key.
-}
whenValid : Maybe request -> (request -> Write a msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
whenValid maybeRequest toWrite keys =
    case maybeRequest of
        Just request ->
            write (toWrite request) keys

        Nothing ->
            ( keys, Cmd.none )



-- PROBLEMS


{-| What the server says of one field, by the name the server has for it (`guardians.1.email`).
-}
fieldMessage : String -> Remote.Problem -> Maybe String
fieldMessage name problem =
    Dict.get name (KlarApi.fields problem)


{-| The record as it is now, which the server sends with the refusal of a late save (409 `conflict`). Another 409 may
carry another `current`: the clash of a lesson has its clashes there.
-}
current : Decoder a -> Remote.Problem -> Maybe a
current decoder problem =
    if Remote.kind problem == Remote.conflict && KlarApi.code problem == "conflict" then
        Remote.extension "current" decoder problem

    else
        Nothing


{-| The reason of a refusal as one text, for an alert or a toast. It is never empty: a lost connection says so.
-}
reason : Locale -> Remote.Problem -> String
reason locale problem =
    Remote.detail locale problem |> Maybe.withDefault (Remote.title locale problem)



-- LISTS


{-| The address of one page of a server list: the list's own request, and what the page says beside it (name and
value; an empty value is left out). Column ids are the server's sort keys.
-}
listUrl : String -> List ( String, String ) -> ServerList.Request -> String
listUrl path filters request =
    Url.Builder.absolute [ "api", path ] (KlarApi.listParams (\_ -> []) request ++ strings filters)


{-| The CSV of everything the list matches: the list's own address without the paging.
-}
exportUrl : String -> List ( String, String ) -> Table.Query -> String
exportUrl path filters tableQuery =
    Url.Builder.absolute [ "api", path ] (KlarApi.queryParams tableQuery ++ strings filters)


strings : List ( String, String ) -> List Url.Builder.QueryParameter
strings pairs =
    pairs
        |> List.filter (\( _, value ) -> value /= "")
        |> List.map (\( name, value ) -> Url.Builder.string name value)
