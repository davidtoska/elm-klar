module Page.Org.Form exposing (Fields, FormMode(..), Values, Which(..), body, conflictFields, fields, fill, form, nullable)

{-| The department form of the organisation page: its fields, the values it
produces and the JSON body that goes to the server.
-}

import Api.Org exposing (Dept)
import Json.Encode as E
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Validate as Validate
import Ui.Conflict as Conflict


type Which
    = Head
    | Partner


type FormMode
    = Create
    | Edit Dept


type alias Fields =
    { name : Form.Field String
    , costCenter : Form.Field String
    , coverage : Form.Field (Maybe Float)
    , partner : Form.Field (Maybe String)
    , head : Form.Field (Maybe String)
    }


type alias Values =
    { name : String
    , costCenter : Maybe String
    , coverage : Maybe Float
    , partner : String
    , head : Maybe String
    }


words : String -> String -> Locale.Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "department" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (words "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text "Cost center" |> Spec.label (words "Kostnadssted" "Cost center") |> Spec.rules [ Validate.maxLength 20 ] |> Spec.serverKey "costCenter")
        |> Spec.with (Spec.number "Coverage" |> Spec.label (words "Minste dekning (%)" "Minimum coverage (%)") |> Spec.range 0 100 |> Spec.whole |> Spec.serverKey "minCoveragePercent")
        |> Spec.with (Spec.choice Ids.string "HR partner" |> Spec.label (words "HR-partner" "HR partner") |> Spec.required |> Spec.serverKey "hrPartnerId")
        |> Spec.with (Spec.choice Ids.string "Head" |> Spec.label (words "Leder" "Head") |> Spec.serverKey "headId")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| The form as the department stands on the server: nothing typed.
-}
fill : Dept -> Form.State () -> Form.State ()
fill d state =
    state
        |> Form.set fields.name d.name
        |> Form.set fields.costCenter d.costCenter
        |> Form.set fields.coverage (Just (toFloat d.minCoveragePercent))
        |> Form.set fields.partner (nullable d.hrPartnerId |> Maybe.map String.fromInt)
        |> Form.set fields.head (nullable d.headId |> Maybe.map String.fromInt)
        |> Form.markClean


{-| The fields of a save that met a newer department; `person` is the name of an id.
-}
conflictFields : Locale.Locale -> (String -> String) -> List (Conflict.Field (Form.State ()))
conflictFields locale person =
    let
        entry nb en control text =
            Conflict.field (words nb en locale) { get = Form.get control, set = Form.set control, text = text }

        name =
            Maybe.map person >> Maybe.withDefault ""
    in
    [ entry "Navn" "Name" fields.name identity
    , entry "Kostnadssted" "Cost center" fields.costCenter identity
    , entry "Minste dekning (%)" "Minimum coverage (%)" fields.coverage (Maybe.map String.fromFloat >> Maybe.withDefault "")
    , entry "HR-partner" "HR partner" fields.partner name
    , entry "Leder" "Head" fields.head name
    ]


nullable : Int -> Maybe Int
nullable n =
    if n == 0 then
        Nothing

    else
        Just n


{-| The request body for a create (under the selected department) or an edit.
-}
body : FormMode -> Maybe Int -> Values -> E.Value
body mode shown v =
    let
        id s =
            s |> Maybe.andThen String.toInt |> Maybe.withDefault 0

        ( parent, extra ) =
            case mode of
                Create ->
                    ( shown |> Maybe.withDefault 0, [] )

                Edit d ->
                    ( d.parentId, [ ( "version", E.int d.version ) ] )
    in
    E.object
        ([ ( "name", E.string v.name )
         , ( "costCenter", E.string (String.trim (Maybe.withDefault "" v.costCenter)) )
         , ( "parentId", E.int parent )
         , ( "hrPartnerId", E.int (id (Just v.partner)) )
         , ( "headId", E.int (id v.head) )
         , ( "minCoveragePercent", E.int (v.coverage |> Maybe.map round |> Maybe.withDefault 50) )
         ]
            ++ extra
        )
