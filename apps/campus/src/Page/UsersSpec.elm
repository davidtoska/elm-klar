module Page.UsersSpec exposing
    ( Fields
    , Values
    , encode
    , fields
    , fill
    , form
    )

{-| The declaration of the user form (the drawer of screen 28): fields, labels in both languages,
the client rules and how the values are sent. The password is required by the server on create only.
-}

import Api.Admin exposing (User)
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Validate as Validate


type alias Fields =
    { name : Form.Field String
    , email : Form.Field String
    , role : Form.Field (Maybe String)
    , password : Form.Field String
    , active : Form.Field Bool
    }


type alias Values =
    { name : String
    , email : String
    , role : String
    , password : Maybe String
    , active : Bool
    }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "user" Fields Values
        |> Spec.with (Spec.text "name" |> Spec.label (say "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text "email" |> Spec.label (say "E-post" "Email") |> Spec.required |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.choice Ids.string "role" |> Spec.label (say "Rolle" "Role") |> Spec.required |> Spec.serverKey "role")
        |> Spec.with (Spec.password "password" |> Spec.label (say "Passord (minst 12 tegn)" "Password (at least 12 characters)") |> Spec.rules [ Validate.minLength 12 ] |> Spec.serverKey "password")
        |> Spec.with (Spec.toggle "active" |> Spec.label (say "Aktiv" "Active") |> Spec.serverKey "active")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : User -> Form.State () -> Form.State ()
fill u state =
    state
        |> Form.set fields.name u.name
        |> Form.set fields.email u.email
        |> Form.set fields.role (Just u.role)
        |> Form.set fields.active u.active


{-| The body of POST (version 0) and PUT `/api/users/{id}`; a blank password on an edit changes nothing.
-}
encode : Int -> Values -> Encode.Value
encode version v =
    Encode.object
        [ ( "version", Encode.int version )
        , ( "name", Encode.string v.name )
        , ( "email", Encode.string v.email )
        , ( "role", Encode.string v.role )
        , ( "password", Encode.string (Maybe.withDefault "" v.password) )
        , ( "active", Encode.bool v.active )
        ]
