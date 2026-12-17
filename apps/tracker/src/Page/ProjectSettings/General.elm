module Page.ProjectSettings.General exposing
    ( Fields
    , Values
    , encode
    , fields
    , fill
    , form
    )

{-| The general form of a project's settings: name, description, lead and visibility.
-}

import Api exposing (ProjectDetail)
import Json.Encode as E
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Validate as Validate


type alias Fields =
    { name : Form.Field String
    , description : Form.Field String
    , lead : Form.Field (Maybe Int)
    , visibility : Form.Field (Maybe String)
    }


type alias Values =
    { name : String
    , description : Maybe String
    , lead : Maybe Int
    , visibility : Maybe String
    }


form : Form.Form () Fields Values
form =
    Spec.define "project-settings" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.text "Description" |> Spec.rules [ Validate.maxLength 2000 ])
        |> Spec.with (Spec.choice Ids.int "Lead" |> Spec.serverKey "leadId")
        |> Spec.with (Spec.choice Ids.string "Visibility")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : ProjectDetail -> Form.State () -> Form.State ()
fill detail state =
    state
        |> Form.set fields.name detail.project.name
        |> Form.set fields.description detail.project.description
        |> Form.set fields.lead detail.leadId
        |> Form.set fields.visibility (Just detail.project.visibility)
        |> Form.markClean


encode : Values -> E.Value
encode v =
    E.object
        [ ( "name", E.string v.name )
        , ( "description", E.string (Maybe.withDefault "" v.description) )
        , ( "leadId", Maybe.map E.int v.lead |> Maybe.withDefault E.null )
        , ( "visibility", E.string (Maybe.withDefault "workspace" v.visibility) )
        ]
