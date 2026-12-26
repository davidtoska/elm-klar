module Api.EventEdit exposing
    ( Body
    , Editor
    , Saved
    , cancel
    , cancelScoped
    , colleagues
    , editPath
    , encode
    , encodeWith
    , get
    , people
    , person
    , save
    , siteChoices
    , sites
    , zones
    )

{-| The event editor's routes (N9): `GET api/events/<cal>/<id>/edit` gives a stored event in
the editor's shape, `POST api/events` and `PATCH api/events/<cal>/<id>` take that shape back.
Times are a wall clock (`2027-03-10T10:00`) in `zone`; a 409 carries `current` in the same
shape, read again through `get`.
-}

import Api exposing (Failure)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Select as Select
import Url


{-| `named` are the guests as the picker shows them.
-}
type alias Editor =
    { calendarId : String
    , id : String
    , version : Int
    , title : String
    , allDay : Bool
    , start : String
    , end : String
    , from : String
    , to : String
    , zone : String
    , rrule : String
    , location : String
    , visibility : String
    , description : String
    , color : String
    , guests : List String
    , named : List (Select.Option String)
    , rooms : List String
    }


{-| What the form sends: the values and, for an edit, the version it was loaded at.
-}
type alias Body =
    { calendarId : String
    , title : String
    , allDay : Bool
    , start : String
    , end : String
    , from : String
    , to : String
    , zone : String
    , rrule : String
    , guests : List String
    , rooms : List String
    , skipRoomOn : List String
    , location : String
    , visibility : String
    , color : String
    , description : String
    , version : Maybe Int
    }


type alias Saved =
    { event : Editor
    , warnings : List String
    }


decoder : Decoder Editor
decoder =
    Decode.succeed Editor
        |> field "calendarId" Decode.string
        |> field "id" Decode.string
        |> field "version" Decode.int
        |> field "title" Decode.string
        |> field "allDay" Decode.bool
        |> field "start" Decode.string
        |> field "end" Decode.string
        |> field "from" Decode.string
        |> field "to" Decode.string
        |> field "zone" Decode.string
        |> field "rrule" Decode.string
        |> field "location" Decode.string
        |> field "visibility" Decode.string
        |> field "description" Decode.string
        |> field "colorId" Decode.string
        |> field "guests" (Decode.list (Decode.field "email" Decode.string))
        |> field "guests" (Decode.list personDecoder)
        |> field "rooms" (Decode.list (Decode.field "id" Decode.string))


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name inner =
    Decode.map2 (|>) (Decode.field name inner)


savedDecoder : Decoder Saved
savedDecoder =
    Decode.map2 Saved
        (Decode.field "event" decoder)
        (Decode.field "warnings" (Decode.list (Decode.field "message" Decode.string)))


{-| A guest is an address, or a group written `team:<name>` or `department:<name>`. An
all-day event sends its inclusive dates as `from` and `to`, a timed one its wall clock.
-}
encode : Body -> Encode.Value
encode =
    encodeWith []


{-| `encode` with more fields, such as the series `scope` and `originalStartMs` of a move.
-}
encodeWith : List ( String, Encode.Value ) -> Body -> Encode.Value
encodeWith extra body =
    let
        guest text =
            if String.startsWith "team:" text || String.startsWith "department:" text then
                Encode.object [ ( "group", Encode.string text ) ]

            else
                Encode.object [ ( "email", Encode.string text ) ]
    in
    Encode.object
        ([ ( "calendarId", Encode.string body.calendarId )
         , ( "title", Encode.string body.title )
         , ( "allDay", Encode.bool body.allDay )
         ]
            ++ (if body.allDay then
                    [ ( "from", Encode.string body.from ), ( "to", Encode.string body.to ) ]

                else
                    [ ( "start", Encode.string body.start ), ( "end", Encode.string body.end ) ]
               )
            ++ [ ( "zone", Encode.string body.zone )
               , ( "rrule", Encode.string body.rrule )
               , ( "guests", Encode.list guest body.guests )
               , ( "rooms", Encode.list Encode.string body.rooms )
               , ( "skipRoomOn", Encode.list Encode.string body.skipRoomOn )
               , ( "location", Encode.string body.location )
               , ( "visibility", Encode.string body.visibility )
               , ( "colorId", Encode.string body.color )
               , ( "description", Encode.string body.description )
               ]
            ++ (case body.version of
                    Just v ->
                        [ ( "version", Encode.int v ) ]

                    Nothing ->
                        []
               )
            ++ extra
        )


eventPath : String -> String -> String
eventPath calendarId eventId =
    "api/events/" ++ Url.percentEncode calendarId ++ "/" ++ Url.percentEncode eventId


editPath : String -> String -> String
editPath calendarId eventId =
    eventPath calendarId eventId ++ "/edit"


get : String -> String -> (Result Failure Editor -> msg) -> Cmd msg
get calendarId eventId =
    Api.call { method = "GET", path = editPath calendarId eventId, key = Nothing, body = Nothing } decoder


{-| POST for a new event (no id), PATCH for a stored one, with its Idempotency-Key.
-}
save : Maybe { calendarId : String, eventId : String } -> String -> Encode.Value -> (Result Failure Saved -> msg) -> Cmd msg
save target key value =
    case target of
        Nothing ->
            Api.call { method = "POST", path = "api/events", key = Just key, body = Just value } savedDecoder

        Just t ->
            Api.call { method = "PATCH", path = eventPath t.calendarId t.eventId, key = Just key, body = Just value } savedDecoder


{-| DELETE of an event (it is cancelled), with its Idempotency-Key.
-}
cancel : { calendarId : String, eventId : String } -> String -> (Result Failure Saved -> msg) -> Cmd msg
cancel target key =
    cancelScoped target { scope = "", originalStartMs = 0 } key


{-| DELETE of one occurrence (`this`), of it and the later ones (`following`) or of the whole
series (`all` or empty), addressed by the occurrence's original start.
-}
cancelScoped : { calendarId : String, eventId : String } -> { scope : String, originalStartMs : Int } -> String -> (Result Failure Saved -> msg) -> Cmd msg
cancelScoped target which key =
    let
        query =
            if which.scope == "" || which.scope == "all" then
                ""

            else
                "?scope=" ++ which.scope ++ "&originalStartMs=" ++ String.fromInt which.originalStartMs
    in
    Api.call { method = "DELETE", path = eventPath target.calendarId target.eventId ++ query, key = Just key, body = Just (Encode.object []) } savedDecoder


{-| The company's sites as suggestions for the location: the name, with the address and the
city as description.
-}
sites : (Result Failure (List (Select.Option String)) -> msg) -> Cmd msg
sites =
    Api.call { method = "GET", path = "api/sites", key = Nothing, body = Nothing }
        (Decode.field "items"
            (Decode.list
                (Decode.map3 (\name address city -> Select.option name name |> Select.withDescription (address ++ ", " ++ city))
                    (Decode.field "name" Decode.string)
                    (Decode.field "address" Decode.string)
                    (Decode.field "city" Decode.string)
                )
            )
        )


{-| The sites as the choices of a filter: their ids and names.
-}
siteChoices : (Result Failure (List { value : String, label : String }) -> msg) -> Cmd msg
siteChoices =
    Api.call { method = "GET", path = "api/sites", key = Nothing, body = Nothing }
        (Decode.field "items"
            (Decode.list (Decode.map2 (\id name -> { value = id, label = name }) (Decode.field "id" Decode.string) (Decode.field "name" Decode.string)))
        )


{-| The zones the server knows, by name.
-}
zones : (Result Failure (List String) -> msg) -> Cmd msg
zones =
    Api.call { method = "GET", path = "api/zones", key = Nothing, body = Nothing }
        (Decode.field "items" (Decode.list (Decode.field "name" Decode.string)))


{-| The guest picker's hits for a search text: people by name or address, then the teams and
departments that match (`team:<name>`, `department:<name>`), as options of the picker.
-}
people : String -> (Result Failure (List (Select.Option String)) -> msg) -> Cmd msg
people text =
    Api.call { method = "GET", path = "api/people?groups=1&q=" ++ Url.percentEncode text, key = Nothing, body = Nothing }
        (Decode.map2 (++)
            (Decode.field "groups" (Decode.list groupDecoder))
            (Decode.field "items" (Decode.list personDecoder))
        )


{-| People only, for a field that takes one person.
-}
colleagues : String -> (Result Failure (List (Select.Option String)) -> msg) -> Cmd msg
colleagues text =
    Api.call { method = "GET", path = "api/people?groups=1&q=" ++ Url.percentEncode text, key = Nothing, body = Nothing }
        (Decode.field "items" (Decode.list personDecoder))


personDecoder : Decoder (Select.Option String)
personDecoder =
    Decode.map2 person
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)


{-| A person in a guest field, by address and name.
-}
person : String -> String -> Select.Option String
person email name =
    Select.option email
        (if name == "" || name == email then
            email

         else
            name ++ " (" ++ email ++ ")"
        )


groupDecoder : Decoder (Select.Option String)
groupDecoder =
    Decode.map3 (\id name members -> Select.option id (name ++ " (" ++ String.fromInt members ++ ")"))
        (Decode.field "id" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "members" Decode.int)
