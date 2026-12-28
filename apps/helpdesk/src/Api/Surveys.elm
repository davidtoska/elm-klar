module Api.Surveys exposing (State(..), Survey, answer, get, link)

{-| The customer's survey (X2): the link an agent makes, and the public page behind it.
-}

import Api
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Url


type State
    = Open
    | Rated Int
    | Expired
    | Reopened


type alias Survey =
    { ticketId : Int, subject : String, name : String, language : Locale, state : State, comment : String }


decoder : Decoder Survey
decoder =
    D.map6 Survey
        (D.field "ticketId" D.int)
        (D.field "subject" D.string)
        (D.field "name" D.string)
        (D.field "language" D.string |> D.map (Locale.fromCode >> Maybe.withDefault Locale.en))
        (D.field "state" D.string |> D.andThen state)
        (D.field "comment" D.string)


state : String -> Decoder State
state word =
    case word of
        "open" ->
            D.succeed Open

        "rated" ->
            D.map Rated (D.field "score" D.int)

        "expired" ->
            D.succeed Expired

        "reopened" ->
            D.succeed Reopened

        _ ->
            D.fail ("unknown survey state " ++ word)


path : String -> String
path token =
    "/api/surveys/" ++ Url.percentEncode token


get : Locale -> String -> (Result Remote.Problem Survey -> msg) -> Cmd msg
get l token =
    Api.get l (path token) decoder


{-| The key is used only when a signed-in person answers; a stranger's is not replayed.
-}
answer : Locale -> String -> { score : Int, comment : String } -> (KlarApi.Reply Survey -> msg) -> { state | keys : KlarApi.Keys } -> ( { state | keys : KlarApi.Keys }, Cmd msg )
answer l token given =
    Api.write l
        { method = "POST", url = path token, body = Just (E.object [ ( "score", E.int given.score ), ( "comment", E.string given.comment ) ]) }
        decoder


{-| The address of the ticket's survey page: made the first time, the same one after that.
-}
link : Locale -> Int -> (KlarApi.Reply String -> msg) -> { state | keys : KlarApi.Keys } -> ( { state | keys : KlarApi.Keys }, Cmd msg )
link l ticketId =
    Api.writeAnew l
        { method = "POST", url = "/api/tickets/" ++ String.fromInt ticketId ++ "/survey", body = Nothing }
        (D.field "url" D.string)
