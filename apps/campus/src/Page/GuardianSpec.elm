module Page.GuardianSpec exposing
    ( Fields
    , Values
    , encode
    , fields
    , fill
    , form
    , fromGuardian
    )

{-| The declaration of the guardian form (the drawer of screen 6): fields, labels in both
languages, the client rules, how a guardian is loaded into it and how its values are sent. A
constant; `Page.Guardian` keeps the `Form.State` and draws it.
-}

import Api.Guardians exposing (Guardian)
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.MaskedInput as MaskedInput
import Klar.Validate as Validate


type alias Fields =
    { firstName : Form.Field String
    , lastName : Form.Field String
    , email : Form.Field String
    , phone : Form.Field String
    , address : Form.Field String
    , postalCode : Form.Field (Maybe String)
    , city : Form.Field String
    , language : Form.Field (Maybe String)
    }


type alias Values =
    { firstName : String
    , lastName : String
    , email : Maybe String
    , phone : Maybe String
    , address : Maybe String
    , postalCode : Maybe String
    , city : Maybe String
    , language : String
    }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "guardian" Fields Values
        |> Spec.with (Spec.text "firstName" |> Spec.label (say "Fornavn" "First name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "firstName")
        |> Spec.with (Spec.text "lastName" |> Spec.label (say "Etternavn" "Last name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "lastName")
        |> Spec.with (Spec.text "email" |> Spec.label (say "E-post" "Email") |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.text "phone" |> Spec.label (say "Telefon" "Phone") |> Spec.serverKey "phone")
        |> Spec.with (Spec.text "address" |> Spec.label (say "Adresse" "Address") |> Spec.serverKey "address")
        |> Spec.with (Spec.masked MaskedInput.norwegianPostalCode "postalCode" |> Spec.label (say "Postnummer" "Postal code") |> Spec.serverKey "postalCode")
        |> Spec.with (Spec.text "city" |> Spec.label (say "Sted" "City") |> Spec.serverKey "city")
        |> Spec.with (Spec.choice Ids.string "language" |> Spec.label (say "Språk" "Language") |> Spec.required |> Spec.serverKey "language")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : Guardian -> Form.State () -> Form.State ()
fill g state =
    state
        |> Form.set fields.firstName g.firstName
        |> Form.set fields.lastName g.lastName
        |> Form.set fields.email g.email
        |> Form.set fields.phone g.phone
        |> Form.set fields.address g.address
        |> Form.set fields.postalCode (nonEmpty g.postalCode)
        |> Form.set fields.city g.city
        |> Form.set fields.language (Just g.language)


fromGuardian : Guardian -> Values
fromGuardian g =
    { firstName = g.firstName
    , lastName = g.lastName
    , email = nonEmpty g.email
    , phone = nonEmpty g.phone
    , address = nonEmpty g.address
    , postalCode = nonEmpty g.postalCode
    , city = nonEmpty g.city
    , language = g.language
    }


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty text then
        Nothing

    else
        Just text


{-| The body of PUT `/api/guardians/{id}`; `version` is the one the form was loaded at.
-}
encode : Int -> Values -> Encode.Value
encode version v =
    let
        text name value =
            ( name, Encode.string (Maybe.withDefault "" value) )
    in
    Encode.object
        [ ( "version", Encode.int version )
        , ( "firstName", Encode.string v.firstName )
        , ( "lastName", Encode.string v.lastName )
        , text "email" v.email
        , text "phone" v.phone
        , text "address" v.address
        , text "postalCode" v.postalCode
        , text "city" v.city
        , ( "language", Encode.string v.language )
        ]
