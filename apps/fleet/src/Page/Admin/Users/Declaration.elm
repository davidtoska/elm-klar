module Page.Admin.Users.Declaration exposing (Fields, Values, encode, fields, fill, form, passwordFields, passwordForm)

{-| The user form and the new-password form as declarations. A driver account names its driver, a
dispatcher account its depots, and only a new account asks for a password: `isNew` is set by the
page and never drawn, so those three fields follow the form's own state.
-}

import Api.Admin exposing (Account)
import Copy.Admin as Words
import Json.Encode as E
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Validate as Validate


type alias Fields =
    { isNew : Form.Field Bool
    , name : Form.Field String
    , email : Form.Field String
    , role : Form.Field (Maybe String)
    , depots : Form.Field (List Int)
    , driver : Form.Field (Maybe Int)
    , password : Form.Field String
    }


type alias Values =
    { isNew : Bool
    , name : String
    , email : String
    , role : String
    , depots : List Int
    , driver : Maybe Int
    , password : Maybe String
    }


say : String -> Locale -> String
say key locale =
    Words.word locale key


hasRole : String -> Fields -> Form.State () -> Bool
hasRole role f state =
    Form.get f.role state == Just role


form : Form.Form () Fields Values
form =
    Spec.define "user" Fields Values
        |> Spec.with (Spec.toggle "New")
        |> Spec.with (Spec.text "Name" |> Spec.label (say "name") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text "Email" |> Spec.label (say "email") |> Spec.required |> Spec.rules [ Validate.email, Validate.maxLength 120 ] |> Spec.serverKey "email")
        |> Spec.with (Spec.choice Ids.string "Role" |> Spec.label (say "role") |> Spec.required |> Spec.serverKey "role")
        |> Spec.with (Spec.choices Ids.int "Depots" |> Spec.label (say "depots") |> Spec.serverKey "depotIds")
        |> Spec.with (Spec.choice Ids.int "Driver" |> Spec.label (say "driver") |> Spec.serverKey "driverId")
        |> Spec.with (Spec.password "Password" |> Spec.label (say "password") |> Spec.rules [ Validate.minLength 10 ] |> Spec.serverKey "password")
        |> Spec.shownWhen (hasRole "dispatcher") .depots
        |> Spec.shownWhen (hasRole "driver") .driver
        |> Spec.requiredWhen (hasRole "driver") .driver
        |> Spec.shownWhen (\f state -> Form.get f.isNew state) .password
        |> Spec.requiredWhen (\f state -> Form.get f.isNew state) .password
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias PasswordFields =
    { password : Form.Field String }


type alias PasswordValues =
    { password : String }


passwordForm : Form.Form () PasswordFields PasswordValues
passwordForm =
    Spec.define "user-password" PasswordFields PasswordValues
        |> Spec.with (Spec.password "New password" |> Spec.label (say "newPassword") |> Spec.required |> Spec.rules [ Validate.minLength 10 ] |> Spec.serverKey "password")
        |> Spec.build


passwordFields : PasswordFields
passwordFields =
    Form.fields passwordForm


fill : Account -> Form.State () -> Form.State ()
fill account state =
    state
        |> Form.set fields.isNew False
        |> Form.set fields.name account.name
        |> Form.set fields.email account.email
        |> Form.set fields.role (Just account.role)
        |> Form.set fields.depots account.depotIds
        |> Form.set fields.driver account.driverId


encode : Maybe Int -> Values -> E.Value
encode version v =
    E.object
        (List.filterMap identity
            [ Maybe.map (\n -> ( "version", E.int n )) version
            , Just ( "name", E.string (String.trim v.name) )
            , Just ( "email", E.string (String.trim v.email) )
            , Just ( "role", E.string v.role )
            , Just ( "depotIds", E.list E.int v.depots )
            , Just ( "driverId", Maybe.map E.int v.driver |> Maybe.withDefault E.null )
            , Maybe.map (\p -> ( "password", E.string p )) v.password
            ]
        )
