module Page.CourseSpec exposing
    ( Fields
    , PrerequisiteFields
    , PrerequisiteValues
    , Values
    , encode
    , fields
    , fill
    , fillPrerequisite
    , form
    , fromCourse
    , kinds
    , prerequisiteRowFields
    , roomTypes
    )

{-| The declaration of the course form (screen 8): fields, labels in both languages, the client
rules, how a course is loaded into it and how its values are sent. A constant; `Page.CourseForm`
keeps the `Form.State` and draws it, `tests/FormTest.elm` checks it.
-}

import Api.Catalogue exposing (Course, Prerequisite)
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Validate as Validate


type alias PrerequisiteFields =
    { course : Form.Field (Maybe Int)
    , minMark : Form.Field (Maybe Int)
    , concurrent : Form.Field Bool
    }


type alias PrerequisiteValues =
    { courseId : Int
    , minMark : Int
    , allowConcurrent : Bool
    }


type alias Fields =
    { code : Form.Field String
    , title : Form.Field String
    , department : Form.Field (Maybe Int)
    , yearLevel : Form.Field (Maybe Int)
    , kind : Form.Field (Maybe String)
    , credits : Form.Field (Maybe Int)
    , weeklyLessons : Form.Field (Maybe Int)
    , doubleLesson : Form.Field Bool
    , roomType : Form.Field (Maybe String)
    , description : Form.Field String
    , active : Form.Field Bool
    , prerequisites : Form.Field (Form.Rows PrerequisiteFields)
    }


type alias Values =
    { code : String
    , title : String
    , departmentId : Int
    , yearLevel : Int
    , kind : String
    , credits : Int
    , weeklyLessons : Int
    , doubleLesson : Bool
    , requiresRoomType : Maybe String
    , description : Maybe String
    , active : Bool
    , prerequisites : List PrerequisiteValues
    }


kinds : List String
kinds =
    [ "core", "elective" ]


roomTypes : List String
roomTypes =
    [ "classroom", "lab", "gym", "music", "art", "hall" ]


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


prerequisiteForm : Form.Form () PrerequisiteFields PrerequisiteValues
prerequisiteForm =
    Spec.define "prerequisite" PrerequisiteFields PrerequisiteValues
        |> Spec.with (Spec.choice Ids.int "course" |> Spec.label (say "Fag som kreves" "Required course") |> Spec.required |> Spec.serverKey "courseId")
        |> Spec.with (Spec.choice Ids.int "minMark" |> Spec.label (say "Minstekarakter (1-6)" "Minimum mark (1-6)") |> Spec.required |> Spec.serverKey "minMark")
        |> Spec.with (Spec.toggle "concurrent" |> Spec.label (say "Kan tas samtidig" "May be taken at the same time") |> Spec.serverKey "allowConcurrent")
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "course" Fields Values
        |> Spec.with (Spec.text "code" |> Spec.label (say "Kode" "Code") |> Spec.required |> Spec.rules [ Validate.maxLength 12 ] |> Spec.serverKey "code")
        |> Spec.with (Spec.text "title" |> Spec.label (say "Tittel" "Title") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.int "department" |> Spec.label (say "Avdeling" "Department") |> Spec.required |> Spec.serverKey "departmentId")
        |> Spec.with (Spec.choice Ids.int "yearLevel" |> Spec.label (say "Årstrinn" "Year") |> Spec.required |> Spec.serverKey "yearLevel")
        |> Spec.with (Spec.choice Ids.string "kind" |> Spec.label (say "Type" "Kind") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.choice Ids.int "credits" |> Spec.label (say "Poeng" "Credits") |> Spec.required |> Spec.serverKey "credits")
        |> Spec.with (Spec.choice Ids.int "weeklyLessons" |> Spec.label (say "Timer per uke" "Lessons per week") |> Spec.required |> Spec.serverKey "weeklyLessons")
        |> Spec.with (Spec.toggle "doubleLesson" |> Spec.label (say "Dobbelttime" "Double lesson") |> Spec.serverKey "doubleLesson")
        |> Spec.with (Spec.choice Ids.string "roomType" |> Spec.label (say "Krever romtype" "Needs room type") |> Spec.serverKey "requiresRoomType")
        |> Spec.with (Spec.text "description" |> Spec.label (say "Beskrivelse" "Description") |> Spec.rules [ Validate.maxLength 2000 ] |> Spec.serverKey "description")
        |> Spec.with (Spec.toggle "active" |> Spec.label (say "Aktiv" "Active") |> Spec.serverKey "active")
        |> Spec.with
            (Spec.rows { label = "prerequisites", item = say "Forkunnskap" "Prerequisite" } prerequisiteForm
                |> Spec.label (say "Forkunnskaper" "Prerequisites")
                |> Spec.atMost 8
                |> Spec.rule noDuplicates (say "Samme fag er oppført to ganger." "A course is listed twice.")
                |> Spec.serverKey "prerequisites"
            )
        |> Spec.build


noDuplicates : List PrerequisiteValues -> Bool
noDuplicates rows =
    let
        ids =
            List.map .courseId rows
    in
    List.length ids
        == List.length
            (List.foldl
                (\id seen ->
                    if List.member id seen then
                        seen

                    else
                        id :: seen
                )
                []
                ids
            )


fields : Fields
fields =
    Form.fields form


prerequisiteRowFields : Form.State () -> List PrerequisiteFields
prerequisiteRowFields =
    Form.rowFields fields.prerequisites


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.code v.code
        |> Form.set fields.title v.title
        |> Form.set fields.department (Just v.departmentId)
        |> Form.set fields.yearLevel (Just v.yearLevel)
        |> Form.set fields.kind (Just v.kind)
        |> Form.set fields.credits (Just v.credits)
        |> Form.set fields.weeklyLessons (Just v.weeklyLessons)
        |> Form.set fields.doubleLesson v.doubleLesson
        |> Form.set fields.roomType v.requiresRoomType
        |> Form.set fields.description (Maybe.withDefault "" v.description)
        |> Form.set fields.active v.active
        |> Form.fillRows fields.prerequisites fillPrerequisite v.prerequisites


fillPrerequisite : PrerequisiteValues -> PrerequisiteFields -> Form.State () -> Form.State ()
fillPrerequisite p row state =
    state
        |> Form.set row.course (Just p.courseId)
        |> Form.set row.minMark (Just p.minMark)
        |> Form.set row.concurrent p.allowConcurrent


fromCourse : Course -> Values
fromCourse c =
    { code = c.code
    , title = c.title
    , departmentId = c.departmentId
    , yearLevel = c.yearLevel
    , kind = c.kind
    , credits = c.credits
    , weeklyLessons = c.weeklyLessons
    , doubleLesson = c.doubleLesson
    , requiresRoomType = c.requiresRoomType
    , description =
        if String.isEmpty c.description then
            Nothing

        else
            Just c.description
    , active = c.active
    , prerequisites = List.map fromPrerequisite c.prerequisites
    }


fromPrerequisite : Prerequisite -> PrerequisiteValues
fromPrerequisite p =
    { courseId = p.courseId, minMark = p.minMark, allowConcurrent = p.allowConcurrent }


{-| The body of POST and PUT `/api/courses`; `version` is the one the form was loaded at (0 on create).
-}
encode : Int -> Values -> Encode.Value
encode version v =
    Encode.object
        [ ( "version", Encode.int version )
        , ( "code", Encode.string v.code )
        , ( "title", Encode.string v.title )
        , ( "departmentId", Encode.int v.departmentId )
        , ( "yearLevel", Encode.int v.yearLevel )
        , ( "kind", Encode.string v.kind )
        , ( "credits", Encode.int v.credits )
        , ( "weeklyLessons", Encode.int v.weeklyLessons )
        , ( "doubleLesson", Encode.bool v.doubleLesson )
        , ( "requiresRoomType", Encode.string (Maybe.withDefault "" v.requiresRoomType) )
        , ( "description", Encode.string (Maybe.withDefault "" v.description) )
        , ( "active", Encode.bool v.active )
        , ( "prerequisites", Encode.list encodePrerequisite v.prerequisites )
        ]


encodePrerequisite : PrerequisiteValues -> Encode.Value
encodePrerequisite p =
    Encode.object
        [ ( "courseId", Encode.int p.courseId )
        , ( "minMark", Encode.int p.minMark )
        , ( "allowConcurrent", Encode.bool p.allowConcurrent )
        ]
