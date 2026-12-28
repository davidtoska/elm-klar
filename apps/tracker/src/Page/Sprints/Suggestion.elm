module Page.Sprints.Suggestion exposing (Suggestion, apply, decoder, get)

{-| What a new sprint starts with (screen 14): the next number, the period after the project's last
sprint and its capacity (`GET /api/projects/<key>/next-sprint`). A field the person has typed in
is never replaced; one that still holds the suggestion of the project chosen before is.
-}

import Api
import Json.Decode as D exposing (Decoder)
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Remote as Remote
import Page.Sprints.Form exposing (fields)


type alias Suggestion =
    { projectId : Int
    , name : String
    , startDate : Maybe Date
    , endDate : Maybe Date
    , capacity : Int
    }


decoder : Decoder Suggestion
decoder =
    D.map5 Suggestion
        (D.field "projectId" D.int)
        (D.field "name" D.string)
        (D.field "startDate" (D.map Date.fromIso D.string))
        (D.field "endDate" (D.map Date.fromIso D.string))
        (D.field "capacity" D.int)


get : Int -> (Result Remote.Problem Suggestion -> msg) -> Cmd msg
get project toMsg =
    Api.get ("projects/" ++ String.fromInt project ++ "/next-sprint") decoder toMsg


{-| Fill the fields nobody has typed in. A form that was untouched stays clean, so closing the
dialog asks nothing.
-}
apply : Maybe Suggestion -> Suggestion -> Form.State () -> Form.State ()
apply before next state =
    if Form.get fields.project state /= Just next.projectId then
        -- An answer about a project that is no longer the chosen one.
        state

    else
        let
            filled =
                state
                    |> replace fields.name "" (Maybe.map .name before) next.name
                    |> replace fields.startDate Nothing (Maybe.map .startDate before) next.startDate
                    |> replace fields.endDate Nothing (Maybe.map .endDate before) next.endDate
                    |> replace fields.capacity Nothing (Maybe.map (.capacity >> toFloat >> Just) before) (Just (toFloat next.capacity))
        in
        if Form.isDirty state then
            filled

        else
            Form.markClean filled


replace : Form.Field a -> a -> Maybe a -> a -> Form.State () -> Form.State ()
replace field empty before next state =
    let
        current =
            Form.get field state
    in
    if current == empty || Just current == before then
        Form.set field next state

    else
        state
