module Page.StaffSpec exposing
    ( Fields
    , Values
    , encode
    , fields
    , fill
    , form
    , fromStaff
    )

{-| The declaration of the staff form (the drawer of screen 7): fields, labels in both languages,
the client rules, how a person is loaded into it and how its values are sent.
-}

import Api.Catalogue exposing (Staff)
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Validate as Validate


type alias Fields =
    { number : Form.Field String
    , firstName : Form.Field String
    , lastName : Form.Field String
    , kind : Form.Field (Maybe String)
    , department : Form.Field (Maybe Int)
    , email : Form.Field String
    , phone : Form.Field String
    , maxWeeklyLessons : Form.Field (Maybe Int)
    , active : Form.Field Bool
    }


type alias Values =
    { number : String
    , firstName : String
    , lastName : String
    , kind : String
    , departmentId : Maybe Int
    , email : Maybe String
    , phone : Maybe String
    , maxWeeklyLessons : Int
    , active : Bool
    }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "staff" Fields Values
        |> Spec.with (Spec.text "number" |> Spec.label (say "Ansattnummer" "Staff number") |> Spec.required |> Spec.serverKey "number")
        |> Spec.with (Spec.text "firstName" |> Spec.label (say "Fornavn" "First name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "firstName")
        |> Spec.with (Spec.text "lastName" |> Spec.label (say "Etternavn" "Last name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "lastName")
        |> Spec.with (Spec.choice Ids.string "kind" |> Spec.label (say "Rolle" "Role") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.choice Ids.int "department" |> Spec.label (say "Avdeling" "Department") |> Spec.serverKey "departmentId")
        |> Spec.with (Spec.text "email" |> Spec.label (say "E-post" "Email") |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.text "phone" |> Spec.label (say "Telefon" "Phone") |> Spec.serverKey "phone")
        |> Spec.with (Spec.choice Ids.int "maxWeeklyLessons" |> Spec.label (say "Maks timer per uke (1-35)" "Max lessons per week (1-35)") |> Spec.required |> Spec.serverKey "maxWeeklyLessons")
        |> Spec.with (Spec.toggle "active" |> Spec.label (say "Aktiv" "Active") |> Spec.serverKey "active")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : Staff -> Form.State () -> Form.State ()
fill s state =
    state
        |> Form.set fields.number s.number
        |> Form.set fields.firstName s.firstName
        |> Form.set fields.lastName s.lastName
        |> Form.set fields.kind (Just s.kind)
        |> Form.set fields.department s.departmentId
        |> Form.set fields.email s.email
        |> Form.set fields.phone s.phone
        |> Form.set fields.maxWeeklyLessons (Just s.maxWeeklyLessons)
        |> Form.set fields.active s.active


fromStaff : Staff -> Values
fromStaff s =
    { number = s.number
    , firstName = s.firstName
    , lastName = s.lastName
    , kind = s.kind
    , departmentId = s.departmentId
    , email = nonEmpty s.email
    , phone = nonEmpty s.phone
    , maxWeeklyLessons = s.maxWeeklyLessons
    , active = s.active
    }


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty text then
        Nothing

    else
        Just text


{-| The body of PUT `/api/staff/{id}`; `version` is the one the form was loaded at.
-}
encode : Int -> Values -> Encode.Value
encode version v =
    Encode.object
        [ ( "version", Encode.int version )
        , ( "number", Encode.string v.number )
        , ( "firstName", Encode.string v.firstName )
        , ( "lastName", Encode.string v.lastName )
        , ( "kind", Encode.string v.kind )
        , ( "departmentId", Encode.int (Maybe.withDefault 0 v.departmentId) )
        , ( "email", Encode.string (Maybe.withDefault "" v.email) )
        , ( "phone", Encode.string (Maybe.withDefault "" v.phone) )
        , ( "maxWeeklyLessons", Encode.int v.maxWeeklyLessons )
        , ( "active", Encode.bool v.active )
        ]
