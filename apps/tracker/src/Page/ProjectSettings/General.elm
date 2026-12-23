module Page.ProjectSettings.General exposing
    ( Fields
    , Values
    , applyDraft
    , draftOf
    , encode
    , fields
    , fill
    , form
    )

{-| The general form of a project's settings: name, description, lead and visibility.
-}

import Api exposing (ProjectDetail)
import Copy
import Copy.Project as CopyProject
import Copy.ProjectPages as T
import Json.Decode as D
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
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.name |> Spec.required |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.text "Description" |> Spec.label Copy.description |> Spec.rules [ Validate.maxLength 2000 ])
        |> Spec.with (Spec.choice Ids.int "Lead" |> Spec.label CopyProject.lead |> Spec.serverKey "leadId")
        |> Spec.with (Spec.choice Ids.string "Visibility" |> Spec.label T.visibility)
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


{-| The fields as typed, kept across a lost session.
-}
draftOf : Form.State () -> E.Value
draftOf state =
    E.object
        [ ( "name", E.string (Form.get fields.name state) )
        , ( "description", E.string (Form.get fields.description state) )
        , ( "lead", Maybe.map E.int (Form.get fields.lead state) |> Maybe.withDefault E.null )
        , ( "visibility", Maybe.map E.string (Form.get fields.visibility state) |> Maybe.withDefault E.null )
        ]


{-| Lay a kept draft over the server's values; one that does not decode leaves them.
-}
applyDraft : E.Value -> Form.State () -> Form.State ()
applyDraft saved state =
    let
        text key =
            D.oneOf [ D.field key D.string, D.succeed "" ]

        choice key inner =
            D.oneOf [ D.field key (D.nullable inner), D.succeed Nothing ]

        decoder =
            D.map4 (\n d l v -> { name = n, description = d, lead = l, visibility = v }) (D.field "name" D.string) (text "description") (choice "lead" D.int) (choice "visibility" D.string)
    in
    case D.decodeValue decoder saved of
        Ok kept ->
            state
                |> Form.set fields.name kept.name
                |> Form.set fields.description kept.description
                |> Form.set fields.lead kept.lead
                |> Form.set fields.visibility kept.visibility

        Err _ ->
            state


encode : Values -> E.Value
encode v =
    E.object
        [ ( "name", E.string v.name )
        , ( "description", E.string (Maybe.withDefault "" v.description) )
        , ( "leadId", Maybe.map E.int v.lead |> Maybe.withDefault E.null )
        , ( "visibility", E.string (Maybe.withDefault "workspace" v.visibility) )
        ]
