module Api.Surveys exposing (State(..), Survey, answer, get, link)

{-| The customer's survey (X2): the link an agent makes, and the public page behind it.
-}

import Api
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Locale as Locale exposing (Locale)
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


get : Locale -> String -> (Result Api.Failure Survey -> msg) -> Cmd msg
get l token receive =
    Api.get l (path token) decoder receive


{-| The key is used only when a signed-in person answers; a stranger's is not replayed.
-}
answer : Locale -> String -> String -> { score : Int, comment : String } -> (Result Api.Failure Survey -> msg) -> Cmd msg
answer l key token given receive =
    Api.write l "POST" key (path token) (E.object [ ( "score", E.int given.score ), ( "comment", E.string given.comment ) ]) decoder receive


{-| The address of the ticket's survey page: made the first time, the same one after that.
-}
link : Locale -> String -> Int -> (Result Api.Failure String -> msg) -> Cmd msg
link l key ticketId receive =
    Api.write l "POST" key ("/api/tickets/" ++ String.fromInt ticketId ++ "/survey") (E.object []) (D.field "url" D.string) receive
