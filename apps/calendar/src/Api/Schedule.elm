module Api.Schedule exposing (Answer, Block, Person, Question, Room, Search, Status(..), Suggestion, Suggestions, freeBusy, overlay, statusFrom, suggestions)

{-| Who is taken at a time (N14a): `GET api/freebusy` gives each person one status for the time
asked, and their own clock where the working day ends elsewhere. `GET api/suggestions` (N14b)
ranks the times when everybody required can meet.
-}

import Api exposing (Failure)
import Json.Decode as Decode exposing (Decoder)
import Klar.Date as Date exposing (Date)
import Url


{-| `from` and `to` are a wall clock in `zone` (`2027-03-10T10:00`); `people` are addresses and
groups (`team:Platform`); `exclude` is the event being edited (`calendar/event`).
-}
type alias Question =
    { people : List String
    , rooms : List String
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


{-| A person or a room (`isRoom`, with its seats). `busy` and `working` lie inside the time asked;
a room has no working hours of its own.
-}
type alias Person =
    { id : String
    , name : String
    , me : Bool
    , status : Status
    , zone : String
    , localStart : String
    , localEnd : String
    , isRoom : Bool
    , capacity : Int
    , busy : List Block
    , working : List { startMs : Int, endMs : Int }
    , holiday : Bool
    }


{-| Time that is taken. The title is there only for those who may read the event.
-}
type alias Block =
    { startMs : Int
    , endMs : Int
    , allDay : Bool
    , kind : Status
    , title : Maybe String
    }


{-| `total` counts everybody asked about; the server answers for the first twenty.
-}
type alias Answer =
    { people : List Person
    , total : Int
    , free : Int
    , withCalendar : Int
    }


{-| The hours of one person for the calendar to lay over its own: at most six weeks, `to` not included.
-}
overlay : { person : String, from : Date, to : Date, zone : String } -> (Result Failure Answer -> msg) -> Cmd msg
overlay q =
    Api.call
        { method = "GET"
        , path = "api/freebusy?" ++ String.join "&" [ "overlay=1", param "people" q.person, param "from" (Date.toIso q.from ++ "T00:00"), param "to" (Date.toIso q.to ++ "T00:00"), param "zone" q.zone ]
        , key = Nothing
        , body = Nothing
        }
        answerDecoder


freeBusy : Question -> (Result Failure Answer -> msg) -> Cmd msg
freeBusy q =
    let
        ids =
            if List.isEmpty q.rooms then
                []

            else
                [ param "rooms" (String.join "," q.rooms) ]
    in
    Api.call
        { method = "GET"
        , path =
            "api/freebusy?"
                ++ String.join "&"
                    (ids
                        ++ [ param "people" (String.join "," q.people), param "from" q.from, param "to" q.to, param "zone" q.zone ]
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
        answerDecoder


answerDecoder : Decoder Answer
answerDecoder =
    Decode.map4 Answer
        (Decode.field "items" (Decode.list personDecoder))
        (Decode.field "total" Decode.int)
        (Decode.field "free" Decode.int)
        (Decode.field "withCalendar" Decode.int)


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
        (Decode.field "status" (Decode.map statusFrom Decode.string))
        (text "zone")
        (text "localStart")
        (text "localEnd")
        |> Decode.andThen
            (\person ->
                Decode.map5 person
                    (Decode.field "kind" (Decode.map ((==) "room") Decode.string))
                    (Decode.oneOf [ Decode.field "capacity" Decode.int, Decode.succeed 0 ])
                    (Decode.field "busy" (Decode.list blockDecoder))
                    (Decode.oneOf
                        [ Decode.field "working"
                            (Decode.list
                                (Decode.map2 (\from to -> { startMs = from, endMs = to })
                                    (Decode.field "startMs" Decode.int)
                                    (Decode.field "endMs" Decode.int)
                                )
                            )
                        , Decode.succeed []
                        ]
                    )
                    (Decode.oneOf [ Decode.field "holiday" Decode.bool, Decode.succeed False ])
            )


blockDecoder : Decoder Block
blockDecoder =
    Decode.map5 Block
        (Decode.field "startMs" Decode.int)
        (Decode.field "endMs" Decode.int)
        (Decode.field "allDay" Decode.bool)
        (Decode.field "kind" (Decode.map statusFrom Decode.string))
        (Decode.maybe (Decode.field "title" Decode.string))


{-| A status this client does not know reads as unknown time, never as free.
-}
statusFrom : String -> Status
statusFrom text =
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


param : String -> String -> String
param name value =
    name ++ "=" ++ Url.percentEncode value



-- SUGGESTIONS


{-| The person who asks is always one of those who must be there. `from` and `to` are dates
(at most fourteen days apart, `to` not included) in `zone`.
-}
type alias Search =
    { people : List String
    , optional : List String
    , minutes : Int
    , from : String
    , to : String
    , zone : String
    , room : Maybe { site : Maybe String, features : List String }
    , exclude : Maybe String
    }


type alias Room =
    { id : String
    , name : String
    , capacity : Int
    }


type alias Suggestion =
    { startMs : Int
    , endMs : Int
    , cannot : List String
    , overFocus : Bool
    , rooms : List Room
    , roomCount : Int
    }


{-| `perDay` counts, by ISO date, the times when everybody can. `blocker` is the person who alone
closes most days, when nothing fits.
-}
type alias Suggestions =
    { items : List Suggestion
    , perDay : List ( String, Int )
    , excluded : List { date : String, holiday : String, site : String }
    , blocker : Maybe { name : String, days : Int }
    }


suggestions : Search -> (Result Failure Suggestions -> msg) -> Cmd msg
suggestions q =
    let
        roomParams =
            case q.room of
                Nothing ->
                    []

                Just room ->
                    [ Just "room=1"
                    , Maybe.map (param "site") room.site
                    , if List.isEmpty room.features then
                        Nothing

                      else
                        Just (param "features" (String.join "," room.features))
                    ]
                        |> List.filterMap identity
    in
    Api.call
        { method = "GET"
        , path =
            "api/suggestions?"
                ++ String.join "&"
                    ([ param "people" (String.join "," q.people)
                     , param "optional" (String.join "," q.optional)
                     , param "minutes" (String.fromInt q.minutes)
                     , param "from" (q.from ++ "T00:00")
                     , param "to" (q.to ++ "T00:00")
                     , param "zone" q.zone
                     ]
                        ++ roomParams
                        ++ (q.exclude |> Maybe.map (\e -> [ param "exclude" e ]) |> Maybe.withDefault [])
                    )
        , key = Nothing
        , body = Nothing
        }
        (Decode.map4 Suggestions
            (Decode.field "items" (Decode.list suggestionDecoder))
            (Decode.field "perDay" (Decode.keyValuePairs Decode.int))
            (Decode.field "excluded"
                (Decode.list
                    (Decode.map3 (\date holiday site -> { date = date, holiday = holiday, site = site })
                        (Decode.field "date" Decode.string)
                        (Decode.field "holiday" Decode.string)
                        (Decode.field "site" Decode.string)
                    )
                )
            )
            (Decode.field "blocker"
                (Decode.nullable
                    (Decode.map2 (\name days -> { name = name, days = days })
                        (Decode.field "name" Decode.string)
                        (Decode.field "days" Decode.int)
                    )
                )
            )
        )


suggestionDecoder : Decoder Suggestion
suggestionDecoder =
    Decode.map6 Suggestion
        (Decode.field "startMs" Decode.int)
        (Decode.field "endMs" Decode.int)
        (Decode.field "cannot" (Decode.list (Decode.field "name" Decode.string)))
        (Decode.field "overFocus" Decode.bool)
        (Decode.field "rooms"
            (Decode.list
                (Decode.map3 Room
                    (Decode.field "id" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "capacity" Decode.int)
                )
            )
        )
        (Decode.field "roomCount" Decode.int)
