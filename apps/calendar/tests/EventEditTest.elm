module EventEditTest exposing (suite)

{-| The event editor's form (N9): every value survives the form, the body the server gets
is the wall clock of the form, and the editor's addresses read back.
-}

import Api.EventEdit as EventEdit
import Expect
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Check as Check
import Page.EventEdit as EventEdit
import Route
import Test exposing (Test, describe, test)
import Url


day : Int -> Date
day d =
    Date.fromParts 2027 3 d |> Maybe.withDefault (Date.fromEpochDay 0)


sample : EventEdit.Values
sample =
    { title = "Planning"
    , startDate = day 10
    , startTime = { hour = 9, minute = 30 }
    , endDate = day 11
    , endTime = { hour = 10, minute = 15 }
    , zone = "America/New_York"
    , guests = [ "bob@example.com", "team:Platform" ]
    , location = Just "Galdhøpiggen"
    , visibility = "private"
    , description = Just "The **agenda**"
    }


fill : EventEdit.Values -> Form.State () -> Form.State ()
fill v state =
    let
        f =
            EventEdit.fields
    in
    state
        |> Form.set f.title v.title
        |> Form.set f.startDate (Just v.startDate)
        |> Form.set f.startTime (Just v.startTime)
        |> Form.set f.endDate (Just v.endDate)
        |> Form.set f.endTime (Just v.endTime)
        |> Form.set f.zone (Just v.zone)
        |> Form.set f.guests v.guests
        |> Form.set f.location (Maybe.withDefault "" v.location)
        |> Form.set f.visibility (Just v.visibility)
        |> Form.set f.description (Maybe.withDefault "" v.description)


route : String -> Route.Route
route fragment =
    Url.fromString ("http://localhost/#" ++ fragment)
        |> Maybe.map Route.parse
        |> Maybe.withDefault Route.NotFound


suite : Test
suite =
    describe "the event editor"
        [ test "a record survives the form" <|
            \_ -> Check.roundTrip EventEdit.form fill sample |> Expect.equal (Ok sample)
        , test "the body is the wall clock in its zone, with groups apart from addresses" <|
            \_ ->
                EventEdit.toBody Nothing "ada@example.com" sample
                    |> EventEdit.encode
                    |> Encode.encode 0
                    |> Expect.equal
                        ("{\"calendarId\":\"ada@example.com\",\"title\":\"Planning\",\"start\":\"2027-03-10T09:30\",\"end\":\"2027-03-11T10:15\",\"zone\":\"America/New_York\",\"rrule\":\"\""
                            ++ ",\"guests\":[{\"email\":\"bob@example.com\"},{\"group\":\"team:Platform\"}],\"location\":\"Galdhøpiggen\",\"visibility\":\"private\",\"description\":\"The **agenda**\"}"
                        )
        , test "the new and the edit address read back" <|
            \_ ->
                [ route "/event/new", route "/event/ada%40example.com/e1/edit" ]
                    |> Expect.equal [ Route.EventEdit Nothing, Route.EventEdit (Just { calendarId = "ada@example.com", eventId = "e1" }) ]
        , test "the edit address is written as it is read" <|
            \_ ->
                Route.href (Route.EventEdit (Just { calendarId = "ada@example.com", eventId = "e1" }))
                    |> Expect.equal "#/event/ada%40example.com/e1/edit"
        ]
