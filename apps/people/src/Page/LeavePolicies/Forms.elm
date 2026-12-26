module Page.LeavePolicies.Forms exposing (HolidayFields, HolidayValues, PolicyFields, PolicyValues, holidayBody, holidayFields, holidayForm, policyBody, policyConflict, policyFields, policyForm, policyState)

{-| The two forms of the leave policies page: a policy's numbers (in days; the server counts
centidays) and a company day off.
-}

import Api.LeaveAdmin exposing (Policy)
import Json.Encode as E
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Validate as Validate
import Ui.Conflict as Conflict


type alias PolicyFields =
    { annual : Form.Field (Maybe Float)
    , extraAge : Form.Field (Maybe Float)
    , extra : Form.Field (Maybe Float)
    , carryCap : Form.Field (Maybe Float)
    , expiry : Form.Field String
    , half : Form.Field Bool
    , notice : Form.Field (Maybe Float)
    , maxDays : Form.Field (Maybe Float)
    , negative : Form.Field (Maybe Float)
    }


type alias PolicyValues =
    { annual : Float
    , extraAge : Float
    , extra : Float
    , carryCap : Float
    , expiry : Maybe String
    , half : Bool
    , notice : Float
    , maxDays : Float
    , negative : Float
    }


words : String -> String -> Locale.Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


days : String -> (Locale.Locale -> String) -> String -> Spec.Spec (Maybe Float) Float
days name label key =
    Spec.number name |> Spec.label label |> Spec.required |> Spec.range 0 1000 |> Spec.serverKey key


policyForm : Form.Form () PolicyFields PolicyValues
policyForm =
    Spec.define "policy" PolicyFields PolicyValues
        |> Spec.with (days "Annual" (words "Dager i året" "Days a year") "annualC")
        |> Spec.with (days "Extra from age" (words "Ekstra fra alder" "Extra from age") "extraFromAge" |> Spec.whole)
        |> Spec.with (days "Extra days" (words "Ekstra dager" "Extra days") "extraC")
        |> Spec.with (days "Carry cap" (words "Største overføring (dager)" "Largest carry-over (days)") "carryCapC")
        |> Spec.with (Spec.text "Carry expiry" |> Spec.label (words "Overførte dager utløper (MM-DD)" "Carried days expire (MM-DD)") |> Spec.rules [ Validate.maxLength 5 ] |> Spec.serverKey "carryExpiry")
        |> Spec.with (Spec.toggle "Half days" |> Spec.label (words "Halve dager tillatt" "Half days allowed") |> Spec.serverKey "halfDays")
        |> Spec.with (days "Notice" (words "Varsel (dager)" "Notice (days)") "minNoticeDays" |> Spec.whole)
        |> Spec.with (days "Longest" (words "Lengste søknad (dager, 0 = ingen grense)" "Longest request (days, 0 = no limit)") "maxDays" |> Spec.whole)
        |> Spec.with (days "Negative" (words "Tillatt minus (dager)" "Allowed overdraft (days)") "negativeLimitC")
        |> Spec.build


policyFields : PolicyFields
policyFields =
    Form.fields policyForm


{-| The form as the policy stands on the server: nothing typed.
-}
policyState : Policy -> Form.State () -> Form.State ()
policyState p state =
    let
        d c =
            Just (toFloat c / 100)
    in
    state
        |> Form.set policyFields.annual (d p.annualC)
        |> Form.set policyFields.extraAge (Just (toFloat p.extraFromAge))
        |> Form.set policyFields.extra (d p.extraC)
        |> Form.set policyFields.carryCap (d p.carryCapC)
        |> Form.set policyFields.expiry p.carryExpiry
        |> Form.set policyFields.half p.halfDays
        |> Form.set policyFields.notice (Just (toFloat p.minNoticeDays))
        |> Form.set policyFields.maxDays (Just (toFloat p.maxDays))
        |> Form.set policyFields.negative (d p.negativeLimitC)
        |> Form.markClean


{-| The fields of a save that met a newer policy.
-}
policyConflict : Locale.Locale -> List (Conflict.Field (Form.State ()))
policyConflict locale =
    let
        entry nb en control text =
            Conflict.field (words nb en locale) { get = Form.get control, set = Form.set control, text = text }

        number nb en control =
            entry nb en control (Maybe.map (Format.decimalUpTo locale 2) >> Maybe.withDefault "")
    in
    [ number "Dager i året" "Days a year" policyFields.annual
    , number "Ekstra fra alder" "Extra from age" policyFields.extraAge
    , number "Ekstra dager" "Extra days" policyFields.extra
    , number "Største overføring (dager)" "Largest carry-over (days)" policyFields.carryCap
    , entry "Overførte dager utløper (MM-DD)" "Carried days expire (MM-DD)" policyFields.expiry identity
    , entry "Halve dager tillatt" "Half days allowed" policyFields.half (yesNo locale)
    , number "Varsel (dager)" "Notice (days)" policyFields.notice
    , number "Lengste søknad (dager, 0 = ingen grense)" "Longest request (days, 0 = no limit)" policyFields.maxDays
    , number "Tillatt minus (dager)" "Allowed overdraft (days)" policyFields.negative
    ]


yesNo : Locale.Locale -> Bool -> String
yesNo locale on =
    if on then
        words "ja" "yes" locale

    else
        words "nei" "no" locale


centi : Float -> E.Value
centi n =
    E.int (round (n * 100))


policyBody : Policy -> PolicyValues -> E.Value
policyBody p v =
    E.object
        [ ( "annualC", centi v.annual )
        , ( "extraFromAge", E.int (round v.extraAge) )
        , ( "extraC", centi v.extra )
        , ( "carryCapC", centi v.carryCap )
        , ( "carryExpiry", E.string (String.trim (Maybe.withDefault "" v.expiry)) )
        , ( "halfDays", E.bool v.half )
        , ( "minNoticeDays", E.int (round v.notice) )
        , ( "maxDays", E.int (round v.maxDays) )
        , ( "negativeLimitC", centi v.negative )
        , ( "version", E.int p.version )
        ]


type alias HolidayFields =
    { country : Form.Field (Maybe String)
    , day : Form.Field (Maybe Date.Date)
    , name : Form.Field String
    }


type alias HolidayValues =
    { country : String
    , day : Date.Date
    , name : String
    }


holidayForm : Form.Form () HolidayFields HolidayValues
holidayForm =
    Spec.define "holiday" HolidayFields HolidayValues
        |> Spec.with (Spec.choice Ids.string "Country" |> Spec.label (words "Land" "Country") |> Spec.required |> Spec.serverKey "country")
        |> Spec.with (Spec.date "Day" |> Spec.label (words "Dag" "Day") |> Spec.required |> Spec.serverKey "day")
        |> Spec.with (Spec.text "Name" |> Spec.label (words "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "nameEn")
        |> Spec.build


holidayFields : HolidayFields
holidayFields =
    Form.fields holidayForm


holidayBody : HolidayValues -> E.Value
holidayBody v =
    E.object
        [ ( "country", E.string v.country )
        , ( "day", E.string (Date.toIso v.day) )
        , ( "nameEn", E.string v.name )
        , ( "nameNb", E.string v.name )
        ]
