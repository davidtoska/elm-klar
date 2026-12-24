module Api.Schedule exposing (Answer, Person, Question, Status(..), freeBusy)

{-| Who is taken at a time (N14a): `GET api/freebusy` gives each person one status for the time
asked, and their own clock where the working day ends elsewhere.
-}

import Api exposing (Failure)
import Json.Decode as Decode exposing (Decoder)
import Url


{-| `from` and `to` are a wall clock in `zone` (`2027-03-10T10:00`); `people` are addresses and
groups (`team:Platform`); `exclude` is the event being edited (`calendar/event`).
-}
type alias Question =
    { people : List String
    , from : String
    , to : String
    , zone : String
    , allDay : Bool
    , exclude : Maybe String
    }


type Status
    = Free
    | Busy
    | Tentative
    | OutOfOffice
    | Focus
    | Holiday
    | OutsideHours
    | NoCalendar


type alias Person =
    { id : String
    , name : String
    , me : Bool
    , status : Status
    , zone : String
    , localStart : String
    , localEnd : String
    }


{-| `total` counts everybody asked about; the server answers for the first twenty.
-}
type alias Answer =
    { people : List Person
    , total : Int
    , free : Int
    , withCalendar : Int
    }


freeBusy : Question -> (Result Failure Answer -> msg) -> Cmd msg
freeBusy q =
    let
        param name value =
            name ++ "=" ++ Url.percentEncode value
    in
    Api.call
        { method = "GET"
        , path =
            "api/freebusy?"
                ++ String.join "&"
                    ([ param "people" (String.join "," q.people), param "from" q.from, param "to" q.to, param "zone" q.zone ]
                        ++ (if q.allDay then
                                [ "allDay=1" ]

                            else
                                []
                           )
                        ++ (q.exclude |> Maybe.map (\e -> [ param "exclude" e ]) |> Maybe.withDefault [])
                    )
        , key = Nothing
        , body = Nothing
        }
        (Decode.map4 Answer
            (Decode.field "items" (Decode.list personDecoder))
            (Decode.field "total" Decode.int)
            (Decode.field "free" Decode.int)
            (Decode.field "withCalendar" Decode.int)
        )


personDecoder : Decoder Person
personDecoder =
    let
        text name =
            Decode.oneOf [ Decode.field name Decode.string, Decode.succeed "" ]
    in
    Decode.map7 Person
        (Decode.field "id" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "me" Decode.bool)
        (Decode.field "status" (Decode.map status Decode.string))
        (text "zone")
        (text "localStart")
        (text "localEnd")


{-| A status this client does not know reads as unknown time, never as free.
-}
status : String -> Status
status text =
    case text of
        "free" ->
            Free

        "busy" ->
            Busy

        "tentative" ->
            Tentative

        "outOfOffice" ->
            OutOfOffice

        "focus" ->
            Focus

        "holiday" ->
            Holiday

        "outsideHours" ->
            OutsideHours

        _ ->
            NoCalendar
