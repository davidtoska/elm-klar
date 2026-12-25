module Page.SetupSpec exposing
    ( AssessmentFields
    , AssessmentValues
    , CategoryFields
    , CategoryValues
    , Fields
    , Values
    , assessmentRowFields
    , categoryRowFields
    , encode
    , fields
    , fill
    , fillValues
    , form
    , weightSum
    )

{-| The declaration of the categories and assessments form (screen 20): two repeating groups, the client
rules, how a gradebook is loaded into it and how it is sent. A constant; `Page.GradebookSetup` keeps
the `Form.State` and draws it, `tests/FormTest.elm` checks it. An assessment names its category by the
position of the category's row (`category`), which is what the server reads.
-}

import Api.Gradebook exposing (Gradebook)
import Json.Encode as Encode
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Validate as Validate


type alias CategoryFields =
    { id : Form.Field (Maybe Float)
    , version : Form.Field (Maybe Float)
    , name : Form.Field String
    , weight : Form.Field (Maybe Float)
    , dropLowest : Form.Field (Maybe Float)
    }


type alias CategoryValues =
    { id : Maybe Float
    , version : Maybe Float
    , name : String
    , weight : Float
    , dropLowest : Float
    }


type alias AssessmentFields =
    { id : Form.Field (Maybe Float)
    , version : Form.Field (Maybe Float)
    , title : Form.Field String
    , category : Form.Field (Maybe Int)
    , maxPoints : Form.Field (Maybe Float)
    , dueOn : Form.Field (Maybe Date.Date)
    , counts : Form.Field Bool
    , published : Form.Field Bool
    }


type alias AssessmentValues =
    { id : Maybe Float
    , version : Maybe Float
    , title : String
    , category : Int
    , maxPoints : Float
    , dueOn : Maybe Date.Date
    , counts : Bool
    , published : Bool
    }


type alias Fields =
    { categories : Form.Field (Form.Rows CategoryFields)
    , assessments : Form.Field (Form.Rows AssessmentFields)
    }


type alias Values =
    { categories : List CategoryValues
    , assessments : List AssessmentValues
    }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


categoryForm : Form.Form () CategoryFields CategoryValues
categoryForm =
    Spec.define "category" CategoryFields CategoryValues
        |> Spec.with (Spec.number "id" |> Spec.label (say "Id" "Id") |> Spec.serverKey "id")
        |> Spec.with (Spec.number "version" |> Spec.label (say "Versjon" "Version") |> Spec.serverKey "version")
        |> Spec.with (Spec.text "name" |> Spec.label (say "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.number "weight" |> Spec.label (say "Vekt (%)" "Weight (%)") |> Spec.required |> Spec.whole |> Spec.range 0 100 |> Spec.serverKey "weight")
        |> Spec.with (Spec.number "dropLowest" |> Spec.label (say "Fjern laveste" "Drop lowest") |> Spec.required |> Spec.whole |> Spec.range 0 9 |> Spec.initial (Just 0) |> Spec.serverKey "dropLowest")
        |> Spec.build


assessmentForm : Form.Form () AssessmentFields AssessmentValues
assessmentForm =
    Spec.define "assessment" AssessmentFields AssessmentValues
        |> Spec.with (Spec.number "id" |> Spec.label (say "Id" "Id") |> Spec.serverKey "id")
        |> Spec.with (Spec.number "version" |> Spec.label (say "Versjon" "Version") |> Spec.serverKey "version")
        |> Spec.with (Spec.text "title" |> Spec.label (say "Tittel" "Title") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.int "category" |> Spec.label (say "Kategori" "Category") |> Spec.required |> Spec.serverKey "category")
        |> Spec.with (Spec.number "maxPoints" |> Spec.label (say "Maks poeng (1-200)" "Max points (1-200)") |> Spec.required |> Spec.range 1 200 |> Spec.serverKey "maxPointsX10")
        |> Spec.with (Spec.date "dueOn" |> Spec.label (say "Frist" "Due") |> Spec.serverKey "dueOn")
        |> Spec.with (Spec.toggle "counts" |> Spec.label (say "Teller med" "Counts") |> Spec.initial True |> Spec.serverKey "counts")
        |> Spec.with (Spec.toggle "published" |> Spec.label (say "Publisert" "Published") |> Spec.initial True |> Spec.serverKey "published")
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "setup" Fields Values
        |> Spec.with
            (Spec.rows { label = "categories", item = say "Kategori" "Category" } categoryForm
                |> Spec.label (say "Kategorier" "Categories")
                |> Spec.atMost 12
                |> Spec.rule (\rows -> List.isEmpty rows || weightSum rows == 100)
                    (say "Vektene må bli til sammen 100 prosent." "The weights must add up to 100 percent.")
                |> Spec.serverKey "categories"
            )
        |> Spec.with
            (Spec.rows { label = "assessments", item = say "Vurdering" "Assessment" } assessmentForm
                |> Spec.label (say "Vurderinger" "Assessments")
                |> Spec.atMost 200
                |> Spec.serverKey "assessments"
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


categoryRowFields : Form.State () -> List CategoryFields
categoryRowFields =
    Form.rowFields fields.categories


assessmentRowFields : Form.State () -> List AssessmentFields
assessmentRowFields =
    Form.rowFields fields.assessments


weightSum : List CategoryValues -> Int
weightSum rows =
    rows |> List.map (.weight >> round) |> List.sum


{-| Load a gradebook's categories and assessments into the form.
-}
fill : Gradebook -> Form.State () -> Form.State ()
fill gb =
    fillValues (valuesOf gb)


valuesOf : Gradebook -> Values
valuesOf gb =
    let
        position id =
            gb.categories
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, c ) -> c.id == id)
                |> List.head
                |> Maybe.map Tuple.first
                |> Maybe.withDefault 0
    in
    { categories =
        List.map
            (\c ->
                { id = Just (toFloat c.id), version = Just (toFloat c.version), name = c.name, weight = toFloat c.weight, dropLowest = toFloat c.dropLowest }
            )
            gb.categories
    , assessments =
        List.map
            (\a ->
                { id = Just (toFloat a.id)
                , version = Just (toFloat a.version)
                , title = a.title
                , category = position a.categoryId
                , maxPoints = toFloat a.maxPointsX10 / 10
                , dueOn = a.dueOn |> Maybe.andThen Date.fromIso
                , counts = a.counts
                , published = a.published
                }
            )
            gb.assessments
    }


{-| Put values into the form, one row for each.
-}
fillValues : Values -> Form.State () -> Form.State ()
fillValues v state =
    state
        |> Form.fillRows fields.categories
            (\c row s ->
                s
                    |> Form.set row.id c.id
                    |> Form.set row.version c.version
                    |> Form.set row.name c.name
                    |> Form.set row.weight (Just c.weight)
                    |> Form.set row.dropLowest (Just c.dropLowest)
            )
            v.categories
        |> Form.fillRows fields.assessments
            (\a row s ->
                s
                    |> Form.set row.id a.id
                    |> Form.set row.version a.version
                    |> Form.set row.title a.title
                    |> Form.set row.category (Just a.category)
                    |> Form.set row.maxPoints (Just a.maxPoints)
                    |> Form.set row.dueOn a.dueOn
                    |> Form.set row.counts a.counts
                    |> Form.set row.published a.published
            )
            v.assessments


{-| The body of PUT `/api/sections/{id}/gradebook/setup`.
-}
encode : Bool -> Values -> Encode.Value
encode confirm v =
    Encode.object
        [ ( "categories", Encode.list encodeCategory v.categories )
        , ( "assessments", Encode.list encodeAssessment v.assessments )
        , ( "confirmDelete", Encode.bool confirm )
        ]


whole : Maybe Float -> Int
whole =
    Maybe.map round >> Maybe.withDefault 0


encodeCategory : CategoryValues -> Encode.Value
encodeCategory c =
    Encode.object
        [ ( "id", Encode.int (whole c.id) )
        , ( "version", Encode.int (whole c.version) )
        , ( "name", Encode.string c.name )
        , ( "weight", Encode.int (round c.weight) )
        , ( "dropLowest", Encode.int (round c.dropLowest) )
        ]


encodeAssessment : AssessmentValues -> Encode.Value
encodeAssessment a =
    Encode.object
        [ ( "id", Encode.int (whole a.id) )
        , ( "version", Encode.int (whole a.version) )
        , ( "title", Encode.string a.title )
        , ( "category", Encode.int a.category )
        , ( "maxPointsX10", Encode.int (round (a.maxPoints * 10)) )
        , ( "dueOn", Encode.string (a.dueOn |> Maybe.map Date.toIso |> Maybe.withDefault "") )
        , ( "counts", Encode.bool a.counts )
        , ( "published", Encode.bool a.published )
        ]
