module Page.TermCalendarSpec exposing (Fields, Values, audienceName, audiences, encode, fields, fill, form, kindName, kinds)

{-| The declaration of the calendar event form (screen 38). A constant; `Page.TermCalendar` keeps the
`Form.State` and draws it.
-}

import Api.SchoolCalendar exposing (Event)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.TimePicker as TimePicker
import Klar.Validate as Validate


type alias Fields =
    { title : Form.Field String
    , kind : Form.Field (Maybe String)
    , period : Form.Field (Maybe ( Date, Date ))
    , noSchool : Form.Field Bool
    , starts : Form.Field (Maybe TimePicker.Time)
    , ends : Form.Field (Maybe TimePicker.Time)
    , audience : Form.Field (Maybe String)
    , description : Form.Field String
    }


type alias Values =
    { title : String
    , kind : String
    , period : ( Date, Date )
    , noSchool : Bool
    , starts : Maybe TimePicker.Time
    , ends : Maybe TimePicker.Time
    , audience : String
    , description : Maybe String
    }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


kinds : List String
kinds =
    [ "holiday", "exam", "event", "parents", "deadline" ]


audiences : List String
audiences =
    [ "all", "staff" ]


kindName : Locale -> String -> String
kindName locale kind =
    case kind of
        "holiday" ->
            say "Ferie" "Holiday" locale

        "exam" ->
            say "Eksamen" "Exams" locale

        "event" ->
            say "Hendelse" "Event" locale

        "parents" ->
            say "Foreldremøte" "Parents' evening" locale

        "deadline" ->
            say "Frist" "Deadline" locale

        other ->
            other


audienceName : Locale -> String -> String
audienceName locale audience =
    if audience == "staff" then
        say "Bare ansatte" "Staff only" locale

    else
        say "Alle" "Everyone" locale


form : Form.Form () Fields Values
form =
    let
        timed f state =
            not (Form.get f.noSchool state)
    in
    Spec.define "event" Fields Values
        |> Spec.with (Spec.text "title" |> Spec.label (say "Tittel" "Title") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.string "kind" |> Spec.label (say "Type" "Kind") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.dateRange "period" |> Spec.label (say "Dager" "Days") |> Spec.required |> Spec.serverKey "toDate")
        |> Spec.with (Spec.toggle "noSchool" |> Spec.label (say "Skolefri: timene disse dagene avlyses" "No school: the lessons on these days are cancelled") |> Spec.serverKey "noSchool")
        |> Spec.with (Spec.time "starts" |> Spec.label (say "Starter" "Starts") |> Spec.serverKey "startsMin")
        |> Spec.with (Spec.time "ends" |> Spec.label (say "Slutter" "Ends") |> Spec.serverKey "endsMin")
        |> Spec.with (Spec.choice Ids.string "audience" |> Spec.label (say "Gjelder" "For") |> Spec.required |> Spec.serverKey "audience")
        |> Spec.with (Spec.text "description" |> Spec.label (say "Beskrivelse" "Description") |> Spec.rules [ Validate.maxLength 1000 ] |> Spec.serverKey "description")
        |> Spec.shownWhen timed .starts
        |> Spec.shownWhen timed .ends
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : Event -> Form.State ()
fill e =
    Form.init form
        |> Form.set fields.title e.title
        |> Form.set fields.kind (Just e.kind)
        |> Form.set fields.period (Just ( e.from, e.to ))
        |> Form.set fields.noSchool e.noSchool
        |> Form.set fields.starts (Maybe.map TimePicker.fromMinutes e.startsMin)
        |> Form.set fields.ends (Maybe.map TimePicker.fromMinutes e.endsMin)
        |> Form.set fields.audience (Just e.audience)
        |> Form.set fields.description e.description
        |> Form.markClean


{-| The body of a preview, a POST and a PUT. Without an id and a version it is a new event.
-}
encode : Maybe Event -> Values -> Encode.Value
encode editing v =
    let
        minutes time =
            time |> Maybe.map (TimePicker.toMinutes >> Encode.int) |> Maybe.withDefault Encode.null
    in
    Encode.object
        [ ( "id", Encode.int (editing |> Maybe.map .id |> Maybe.withDefault 0) )
        , ( "version", Encode.int (editing |> Maybe.map .version |> Maybe.withDefault 0) )
        , ( "title", Encode.string v.title )
        , ( "kind", Encode.string v.kind )
        , ( "fromDate", Encode.string (Date.toIso (Tuple.first v.period)) )
        , ( "toDate", Encode.string (Date.toIso (Tuple.second v.period)) )
        , ( "noSchool", Encode.bool v.noSchool )
        , ( "startsMin", minutes v.starts )
        , ( "endsMin", minutes v.ends )
        , ( "audience", Encode.string v.audience )
        , ( "description", Encode.string (Maybe.withDefault "" v.description) )
        ]
