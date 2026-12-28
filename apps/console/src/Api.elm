module Api exposing
    ( changedMeanwhile
    , fieldMessage
    , fieldUnder
    , listUrl
    , message
    , secretLost
    , toSubmission
    )

{-| What the pages share at the HTTP boundary besides `Klar.Api` and `Transport`: how a problem is told
outside a form, the record of a 409, the secret that is answered once, and the address of a list. The
types and decoders of each area live in `Api.<Area>`; no domain types here.
-}

import Dict exposing (Dict)
import Json.Decode exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Form.Submission as Submission
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Url.Builder


{-| The sentence for a problem that is shown on its own, outside a form: the server's words, or what
happened when there were none. The code never reaches the screen.
-}
message : Locale -> Remote.Problem -> String
message locale problem =
    Remote.detail locale problem |> Maybe.withDefault (Remote.title locale problem)


{-| The record as it is now, when the server refused a save because someone else saved the record first.
-}
changedMeanwhile : Decoder a -> Remote.Problem -> Maybe a
changedMeanwhile decoder problem =
    if KlarApi.code problem == "conflict" then
        Remote.extension "current" decoder problem

    else
        Nothing


fieldMessage : String -> Remote.Problem -> Maybe String
fieldMessage name problem =
    Dict.get name (KlarApi.fields problem)


{-| What the server says about a field, or about the first of its parts that is wrong: a field with several values
is refused as `variations.2.key`, and stands in the form as one box.
-}
fieldUnder : String -> Dict String String -> Maybe String
fieldUnder name fields =
    case Dict.get name fields of
        Just text ->
            Just text

        Nothing ->
            Dict.filter (\key _ -> String.startsWith (name ++ ".") key) fields |> Dict.values |> List.head


{-| A list of plain values is one field in a form (the addresses of a key), and the server names the value that is wrong:
`ipAllowlist.0` is the field `ipAllowlist`. The fields of a row (`invitations.0.email`) keep their names.
-}
fieldOfValue : String -> String
fieldOfValue field =
    case String.split "." field of
        [ name, index ] ->
            if String.toInt index == Nothing then
                field

            else
                name

        _ ->
            field


{-| `KlarApi.submissionError`, with the parts of a list of plain values on its one field.
-}
toSubmission : Remote.Problem -> Submission.Error
toSubmission problem =
    case KlarApi.submissionError problem of
        Submission.Rejected errors ->
            errors
                |> List.foldr (\error -> Dict.insert (fieldOfValue error.field) error.message) Dict.empty
                |> Dict.toList
                |> List.map (\( field, text ) -> { field = field, message = text })
                |> Submission.Rejected

        failed ->
            failed


{-| The answer of a write whose answer holds a secret, with these words for the 409 `alreadyDone`: an
earlier press did the work, but its answer (the only one with the secret) never arrived.
-}
secretLost : String -> Result Remote.Problem a -> Result Remote.Problem a
secretLost words =
    Result.mapError
        (\problem ->
            if KlarApi.code problem == "alreadyDone" then
                Remote.withDetail words problem

            else
                problem
        )


{-| The address of one page of a server list, from the list's own request and the page's
own filters (name and value; an empty value is left out). Column ids are the server's sort keys.
The list's own parameters (`ServerList.setParams`) are not added: a page gives those the server reads
among the filters, so a parameter of the page alone, as the range of a chart, does not reach the server.
-}
listUrl : String -> List ( String, String ) -> ServerList.Request -> String
listUrl path filters request =
    Url.Builder.absolute [ "api", path ]
        (KlarApi.listParams
            (\_ ->
                filters
                    |> List.filter (\( _, value ) -> value /= "")
                    |> List.map (\( name, value ) -> Url.Builder.string name value)
            )
            { request | params = [] }
        )
