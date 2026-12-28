module EventEditTest exposing (suite)

{-| The event editor's form (N9): every value survives the form, the body the server gets
is the wall clock of the form, and the editor's addresses read back.
-}

import Api.EventEdit as EventEdit
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Check as Check
import Page.EventEdit as EventEdit
import Page.EventEdit.Fields as Fields
import Route
import Test exposing (Test, describe, test)
import Url


day : Int -> Date
day d =
    Date.fromParts 2027 3 d |> Maybe.withDefault (Date.fromEpochDay 0)


sample : Fields.Values
sample =
    { title = "Planning"
    , allDay = False
    , startDate = day 10
    , startTime = Just { hour = 9, minute = 30 }
    , endDate = day 11
    , endTime = Just { hour = 10, minute = 15 }
    , zone = "America/New_York"
    , calendar = "ada@example.com"
    , color = Just "11"
    , guests = [ "bob@example.com", "team:Platform" ]
    , location = Just "Galdhøpiggen"
    , visibility = "private"
    , description = Just "The **agenda**"
    }


allDay : Fields.Values
allDay =
    { sample | allDay = True, startTime = Nothing, endTime = Nothing }


fill : Fields.Values -> Form.State () -> Form.State ()
fill v state =
    let
        f =
            Fields.fields
    in
    state
        |> Form.set f.title v.title
        |> Form.set f.allDay v.allDay
        |> Form.set f.startDate (Just v.startDate)
        |> Form.set f.startTime v.startTime
        |> Form.set f.endDate (Just v.endDate)
        |> Form.set f.endTime v.endTime
        |> Form.set f.zone (Just v.zone)
        |> Form.set f.calendar (Just v.calendar)
        |> Form.set f.color v.color
        |> Form.set f.guests v.guests
        |> Form.set f.location (Maybe.withDefault "" v.location)
        |> Form.set f.visibility (Just v.visibility)
        |> Form.set f.description (Maybe.withDefault "" v.description)


route : String -> Route.Route
route fragment =
    Url.fromString ("http://localhost/#" ++ fragment)
        |> Maybe.map Route.parse
        |> Maybe.withDefault Route.NotFound


{-| A new event saved from the editor, and the key it is sent with.
-}
create : EventEdit.Model -> ( EventEdit.Model, String )
create model =
    KlarApi.write { method = "POST", url = "api/events", body = Just (Encode.string "Planning") } (Decode.succeed ()) model.keys
        |> Tuple.mapBoth (\keys -> { model | keys = keys }) (.headers >> List.filter (\( name, _ ) -> name == "Idempotency-Key") >> List.map Tuple.second >> String.concat)


suite : Test
suite =
    describe "the event editor"
        [ test "a record survives the form" <|
            \_ -> Check.roundTrip Fields.form fill sample |> Expect.equal (Ok sample)
        , test "the body is the wall clock in its zone, with groups apart from addresses" <|
            \_ ->
                EventEdit.toBody Nothing sample
                    |> EventEdit.encode
                    |> Encode.encode 0
                    |> Expect.equal
                        ("{\"calendarId\":\"ada@example.com\",\"title\":\"Planning\",\"allDay\":false,\"start\":\"2027-03-10T09:30\",\"end\":\"2027-03-11T10:15\",\"zone\":\"America/New_York\",\"rrule\":\"\""
                            ++ ",\"guests\":[{\"email\":\"bob@example.com\"},{\"group\":\"team:Platform\"}],\"rooms\":[],\"skipRoomOn\":[],\"location\":\"Galdhøpiggen\",\"visibility\":\"private\",\"colorId\":\"11\",\"description\":\"The **agenda**\"}"
                        )
        , test "an all-day event survives the form without times" <|
            \_ -> Check.roundTrip Fields.form fill allDay |> Expect.equal (Ok allDay)
        , test "an all-day event sends its inclusive dates and no wall clock" <|
            \_ ->
                EventEdit.toBody Nothing allDay
                    |> EventEdit.encode
                    |> Encode.encode 0
                    |> String.left 120
                    |> Expect.equal "{\"calendarId\":\"ada@example.com\",\"title\":\"Planning\",\"allDay\":true,\"from\":\"2027-03-10\",\"to\":\"2027-03-11\",\"zone\":\"America/N"
        , test "a draft given up is another wish: what is saved after it has a new key, also when it reads the same" <|
            \_ ->
                let
                    before =
                        EventEdit.init "seed"

                    ( first, sent ) =
                        create before

                    ( again, sentAgain ) =
                        create first

                    ( _, afterwards ) =
                        create (EventEdit.giveUp again)
                in
                ( sent == sentAgain, sent == afterwards, String.isEmpty afterwards ) |> Expect.equal ( True, False, False )
        , test "the new and the edit address read back" <|
            \_ ->
                [ route "/event/new", route "/event/ada%40example.com/e1/edit" ]
                    |> Expect.equal [ Route.EventEdit Nothing, Route.EventEdit (Just { calendarId = "ada@example.com", eventId = "e1" }) ]
        , test "the edit address is written as it is read" <|
            \_ ->
                Route.href (Route.EventEdit (Just { calendarId = "ada@example.com", eventId = "e1" }))
                    |> Expect.equal "#/event/ada%40example.com/e1/edit"
        ]
