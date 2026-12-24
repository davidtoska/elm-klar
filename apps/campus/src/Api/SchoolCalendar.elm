module Api.SchoolCalendar exposing (Event, Touched, decoder, eventDecoder, noSchool, touchedDecoder)

{-| The term calendar (S32): the events with everything the form edits, and what a save or a removal
does to the lessons. The dates are `YYYY-MM-DD`, the times of day minutes from midnight.
-}

import Api.Json exposing (maybeInt, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Date as Date exposing (Date)


type alias Event =
    { id : Int
    , version : Int
    , title : String
    , kind : String
    , from : Date
    , to : Date
    , startsMin : Maybe Int
    , endsMin : Maybe Int
    , noSchool : Bool
    , audience : String
    , description : String
    }


{-| Lessons the change cancels, lessons it gives back, and registers that stop it.
-}
type alias Touched =
    { cancels : Int, restores : Int, registers : Int }


decoder : Decoder (List Event)
decoder =
    Decode.field "events" (Decode.list eventDecoder)


eventDecoder : Decoder Event
eventDecoder =
    Decode.succeed Event
        |> req "id" Decode.int
        |> req "version" Decode.int
        |> req "title" Decode.string
        |> req "kind" Decode.string
        |> req "fromDate" date
        |> req "toDate" date
        |> Decode.map2 (|>) (maybeInt "startsMin")
        |> Decode.map2 (|>) (maybeInt "endsMin")
        |> req "noSchool" (Decode.oneOf [ Decode.bool, Decode.map (\n -> n == 1) Decode.int ])
        |> req "audience" Decode.string
        |> req "description" Decode.string


date : Decoder Date
date =
    Decode.string
        |> Decode.andThen
            (\iso ->
                case Date.fromIso iso of
                    Just day ->
                        Decode.succeed day

                    Nothing ->
                        Decode.fail ("Not a date: " ++ iso)
            )


touchedDecoder : Decoder Touched
touchedDecoder =
    Decode.map3 Touched (Decode.field "cancels" Decode.int) (Decode.field "restores" Decode.int) (Decode.field "registers" Decode.int)


{-| Every weekday the no-school events cover.
-}
noSchool : List Event -> List ( Date, String )
noSchool events =
    events
        |> List.filter .noSchool
        |> List.concatMap (\e -> List.range 0 (Date.diffDays e.from e.to) |> List.map (\n -> ( Date.addDays n e.from, e.title )))
        |> List.filter (\( day, _ ) -> Date.weekday day <= 5)
