module MergeTest exposing (suite)

{-| Two versions of an event after a refused save: every value a save sends is among the fields, a value of
theirs is taken whole, and nothing of the draft goes away by itself.
-}

import Api.EventEdit exposing (Editor)
import Expect
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Select as Select
import Page.EventEdit as EventEdit
import Page.EventEdit.Fields as Fields
import Page.EventEdit.Guests as Guests
import Page.EventEdit.Merge as Merge
import Page.EventEdit.Rooms as Rooms
import Page.EventEdit.Wall as Wall
import Test exposing (Test, describe, test)


stored : Editor
stored =
    { calendarId = "ada@example.com"
    , id = "e1"
    , version = 1
    , title = "Planning"
    , allDay = False
    , start = "2027-03-10T09:30"
    , end = "2027-03-10T10:00"
    , from = ""
    , to = ""
    , zone = "Europe/Oslo"
    , rrule = ""
    , location = ""
    , visibility = "default"
    , description = ""
    , color = ""
    , guests = [ "bob@example.com" ]
    , named = [ Select.option "bob@example.com" "bob@example.com" ]
    , rooms = []
    }


{-| Everything but the title is changed in the other window.
-}
theirs : Editor
theirs =
    { stored
        | version = 2
        , allDay = True
        , start = ""
        , end = ""
        , from = "2027-03-11"
        , to = "2027-03-12"
        , zone = "Europe/London"
        , rrule = "FREQ=WEEKLY;COUNT=3;BYDAY=TH"
        , location = "Bergen"
        , visibility = "private"
        , description = "Agenda"
        , color = "11"
        , guests = [ "bob@example.com", "cleo@example.com" ]
        , rooms = [ "r1" ]
    }


draft : EventEdit.Model
draft =
    let
        init =
            EventEdit.init "seed"
    in
    { init
        | base = Remote.Loaded stored
        , form = Fields.fill stored (Form.init Fields.form) |> Form.set Fields.fields.title "Mine"
        , repeat = Wall.repeatFor stored
        , rooms = Rooms.setChosen stored.rooms init.rooms
    }


merged : Editor -> EventEdit.Model -> Result (List String) EventEdit.Model
merged latest model =
    ConflictResolver.resolved Ids.string (Merge.fields Locale.en model latest) model.conflict
        |> Result.map (\pairs -> Merge.apply Locale.en latest pairs model)


sent : EventEdit.Model -> Editor
sent model =
    let
        get field =
            Form.get field model.form
    in
    { stored
        | version = Remote.toMaybe model.base |> Maybe.map .version |> Maybe.withDefault 0
        , title = get Fields.fields.title
        , allDay = get Fields.fields.allDay
        , zone = get Fields.fields.zone |> Maybe.withDefault ""
        , rrule = Wall.ruleOf model.repeat (Remote.toMaybe model.base)
        , location = get Fields.fields.location
        , visibility = get Fields.fields.visibility |> Maybe.withDefault ""
        , description = get Fields.fields.description
        , color = get Fields.fields.color |> Maybe.withDefault ""
        , guests = get Fields.fields.guests
        , rooms = Rooms.chosen model.rooms
    }


suite : Test
suite =
    describe "Page.EventEdit.Merge"
        [ test "what only they changed is taken, what only I changed is kept" <|
            \_ ->
                merged theirs draft
                    |> Result.map (sent >> (\e -> { e | start = "", end = "", from = theirs.from, to = theirs.to, rrule = String.left 11 e.rrule }))
                    |> Expect.equal (Ok { theirs | title = "Mine", rrule = "FREQ=WEEKLY" })
        , test "their dates are in the form" <|
            \_ ->
                merged theirs draft
                    |> Result.map (\m -> ( Form.get Fields.fields.startDate m.form, Form.get Fields.fields.endDate m.form ))
                    |> Expect.equal (Ok ( Wall.dateOf theirs.from, Wall.dateOf theirs.to ))
        , test "a value both changed asks" <|
            \_ -> merged { stored | title = "Theirs" } draft |> Result.map .repeatEdited |> Expect.equal (Err [ "title" ])
        , test "a rule of mine is not lost to an event that did not change its own" <|
            \_ ->
                merged { stored | title = "Planning", location = "Bergen", version = 2 } { draft | repeat = Wall.repeatFor { stored | rrule = "FREQ=DAILY;COUNT=2" }, repeatEdited = True }
                    |> Result.map (\m -> ( String.left 10 (sent m).rrule, m.repeatEdited, (sent m).location ))
                    |> Expect.equal (Ok ( "FREQ=DAILY", True, "Bergen" ))
        , test "guests are shown by name on both sides, and theirs keep the names in the form" <|
            \_ ->
                let
                    latest =
                        { stored | version = 2, guests = [ "bob@example.com", "maya@example.com" ], named = [ Select.option "bob@example.com" "Bob", Select.option "maya@example.com" "Maya" ] }

                    known =
                        Guests.learn (Ok latest.named) draft
                in
                ( Guests.text known.names latest.guests, merged latest known |> Result.map (sent >> .guests) )
                    |> Expect.equal ( "Bob, Maya", Ok latest.guests )
        ]
