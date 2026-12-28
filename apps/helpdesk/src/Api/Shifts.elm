module Api.Shifts exposing (Coverage, Gap, Input, Person, Shift, Week, coverage, remove, save, week)

{-| The shift plan (X3): the week of a queue, the opening hours nobody covers on a day, and
the changes a team lead makes.
-}

import Api
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Date as Date exposing (Date)
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Time


type alias Person =
    { id : Int, name : String }


type alias Shift =
    { id : Int, agentId : Int, agent : String, start : Time.Posix, end : Time.Posix, version : Int }


type alias Week =
    { queueId : Int, from : Date, to : Date, agents : List Person, shifts : List Shift }


type alias Gap =
    { start : Time.Posix, end : Time.Posix }


type alias Coverage =
    { date : Date, agents : Int, open : Bool, gaps : List Gap }


{-| A new shift (`id = Nothing`) or a change of one.
-}
type alias Input =
    { id : Maybe Int, queueId : Int, agentId : Int, start : Time.Posix, end : Time.Posix, version : Int }


date : Decoder Date
date =
    D.string |> D.andThen (Date.fromIso >> Maybe.map D.succeed >> Maybe.withDefault (D.fail "a date"))


moment : Decoder Time.Posix
moment =
    D.map Time.millisToPosix D.int


shift : Decoder Shift
shift =
    D.map6 Shift
        (D.field "id" D.int)
        (D.field "agentId" D.int)
        (D.field "agent" D.string)
        (D.field "startsAt" moment)
        (D.field "endsAt" moment)
        (D.field "version" D.int)


week : Locale -> String -> (Result Remote.Problem Week -> msg) -> Cmd msg
week l query receive =
    Api.get l
        ("/api/shifts" ++ query)
        (D.map5 Week
            (D.field "queueId" D.int)
            (D.field "from" date)
            (D.field "to" date)
            (D.field "agents" (D.list (D.map2 Person (D.field "id" D.int) (D.field "name" D.string))))
            (D.field "shifts" (D.list shift))
        )
        receive


coverage : Locale -> String -> (Result Remote.Problem Coverage -> msg) -> Cmd msg
coverage l query receive =
    Api.get l
        ("/api/shifts/coverage" ++ query)
        (D.map4 Coverage
            (D.field "date" date)
            (D.field "agents" D.int)
            (D.field "open" D.bool)
            (D.field "gaps" (D.list (D.map2 Gap (D.field "startsAt" moment) (D.field "endsAt" moment))))
        )
        receive


save : Locale -> Input -> (KlarApi.Reply Shift -> msg) -> { state | keys : KlarApi.Keys } -> ( { state | keys : KlarApi.Keys }, Cmd msg )
save l input =
    let
        body =
            E.object
                [ ( "queueId", E.int input.queueId )
                , ( "agentId", E.int input.agentId )
                , ( "startsAt", E.int (Time.posixToMillis input.start) )
                , ( "endsAt", E.int (Time.posixToMillis input.end) )
                , ( "version", E.int input.version )
                ]
    in
    case input.id of
        Just id ->
            Api.write l { method = "PUT", url = "/api/shifts/" ++ String.fromInt id, body = Just body } shift

        Nothing ->
            Api.write l { method = "POST", url = "/api/shifts", body = Just body } shift


remove : Locale -> Int -> (KlarApi.Reply () -> msg) -> { state | keys : KlarApi.Keys } -> ( { state | keys : KlarApi.Keys }, Cmd msg )
remove l id =
    Api.write l { method = "DELETE", url = "/api/shifts/" ++ String.fromInt id, body = Nothing } Api.empty
