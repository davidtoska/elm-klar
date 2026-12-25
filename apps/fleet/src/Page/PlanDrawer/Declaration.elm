module Page.PlanDrawer.Declaration exposing
    ( Calendar
    , Fields
    , Values
    , encode
    , fields
    , fill
    , form
    )

{-| The maintenance plan form as one declaration (plan 5.6): name, kind, whether the plan repeats
by time and distance or by fixed dates, the warning time and, for an interval plan, the two
numbers, for a calendar plan its first day. The calendar rule is a `RecurrencePicker` beside the form (it has no binding in `Form`);
its problems come in through `Form.outside`.
-}

import Api.Maintenance exposing (Full)
import Copy.Maintenance as Words
import Json.Encode as E
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Validate as Validate


type alias Fields =
    { title : Form.Field String
    , kind : Form.Field (Maybe String)
    , basis : Form.Field (Maybe String)
    , leadDays : Form.Field (Maybe Float)
    , everyDays : Form.Field (Maybe Float)
    , everyKm : Form.Field (Maybe Float)
    , startOn : Form.Field (Maybe Date)
    }


type alias Values =
    { title : String
    , kind : String
    , basis : String
    , leadDays : Float
    , everyDays : Maybe Float
    , everyKm : Maybe Float
    , startOn : Maybe Date
    }


{-| What a calendar plan sends besides the form: the rule text, the day it starts and the dates
the client computed (the server has no `Recurrence`).
-}
type alias Calendar =
    { rrule : String
    , startOn : String
    , dates : List String
    }


say : String -> Locale -> String
say key locale =
    Words.word locale key


isInterval : Fields -> Form.State () -> Bool
isInterval f state =
    Form.get f.basis state == Just "interval"


isCalendar : Fields -> Form.State () -> Bool
isCalendar f state =
    Form.get f.basis state == Just "calendar"


form : Form.Form () Fields Values
form =
    Spec.define "plan" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (say "planName") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.string "Kind" |> Spec.label (say "planKind") |> Spec.initial (Just "service") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.choice Ids.string "Basis" |> Spec.label (say "basis") |> Spec.initial (Just "interval") |> Spec.required |> Spec.serverKey "basis")
        |> Spec.with (Spec.number "Warn days" |> Spec.label (say "leadDays") |> Spec.range 0 120 |> Spec.whole |> Spec.initial (Just 14) |> Spec.required |> Spec.serverKey "leadDays")
        |> Spec.with (Spec.number "Every days" |> Spec.label (say "everyDays") |> Spec.range 1 3650 |> Spec.whole |> Spec.serverKey "everyDays")
        |> Spec.with (Spec.number "Every km" |> Spec.label (say "everyKm") |> Spec.range 1 1000000 |> Spec.whole |> Spec.serverKey "everyKm")
        |> Spec.with (Spec.date "First day" |> Spec.label (say "startOn") |> Spec.serverKey "startOn")
        |> Spec.shownWhen isInterval .everyDays
        |> Spec.shownWhen isInterval .everyKm
        |> Spec.shownWhen isCalendar .startOn
        |> Spec.requiredWhen isCalendar .startOn
        |> Spec.checkFields
            (\locale f state ->
                if isInterval f state && Form.get f.everyDays state == Nothing && Form.get f.everyKm state == Nothing then
                    [ Form.problem f.everyDays (Words.word locale "everyOne") ]

                else
                    []
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : Full -> Form.State () -> Form.State ()
fill plan state =
    state
        |> Form.set fields.title plan.title
        |> Form.set fields.kind (Just plan.kind)
        |> Form.set fields.basis (Just plan.basis)
        |> Form.set fields.leadDays (Just (toFloat plan.leadDays))
        |> Form.set fields.everyDays (Maybe.map toFloat plan.everyDays)
        |> Form.set fields.everyKm (Maybe.map toFloat plan.everyKm)
        |> Form.set fields.startOn (plan.startOn |> Maybe.andThen Date.fromIso)


{-| The JSON of a save: the vehicle of a new plan or the version of an edited one, the fields and,
for a calendar plan, its rule and dates.
-}
encode : Result Int Int -> Maybe Calendar -> Values -> E.Value
encode target calendar v =
    E.object
        (List.concat
            [ case target of
                Ok vehicle ->
                    [ ( "vehicleId", E.int vehicle ) ]

                Err version ->
                    [ ( "version", E.int version ) ]
            , [ ( "title", E.string (String.trim v.title) )
              , ( "kind", E.string v.kind )
              , ( "basis", E.string v.basis )
              , ( "leadDays", E.int (round v.leadDays) )
              ]
            , case calendar of
                Just c ->
                    [ ( "rrule", E.string c.rrule )
                    , ( "startOn", E.string c.startOn )
                    , ( "dates", E.list E.string c.dates )
                    ]

                Nothing ->
                    [ ( "everyDays", Maybe.map (round >> E.int) v.everyDays |> Maybe.withDefault E.null )
                    , ( "everyKm", Maybe.map (round >> E.int) v.everyKm |> Maybe.withDefault E.null )
                    ]
            ]
        )
