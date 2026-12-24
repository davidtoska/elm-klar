module Page.AdmissionsSpec exposing
    ( ApplicationFields
    , ApplicationValues
    , StageFields
    , StageValues
    , application
    , applicationFields
    , encodeApplication
    , encodeStage
    , fillApplication
    , fillStage
    , fromApplication
    , sources
    , stage
    , stageFields
    )

{-| The two forms of admissions, as constants: the application itself, and what a stage needs before an
application may move there (the drawer of the board). The stage form asks only for the fields of its
target stage: the target is a field that is set, not drawn.
-}

import Api.Admissions exposing (Application)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.DateTimePicker as DateTimePicker exposing (DateTime)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Select as Select
import Klar.Validate as Validate


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


sources : List String
sources =
    [ "web", "referral", "fair", "sibling" ]



-- THE APPLICATION


type alias ApplicationFields =
    { intake : Form.Field (Maybe Int)
    , yearLevel : Form.Field (Maybe Int)
    , firstName : Form.Field String
    , lastName : Form.Field String
    , dateOfBirth : Form.Field (Maybe Date)
    , currentSchool : Form.Field String
    , source : Form.Field (Maybe String)
    , siblingOf : Form.Field (Maybe Int)
    , guardianName : Form.Field String
    , guardianEmail : Form.Field String
    , guardianPhone : Form.Field String
    }


type alias ApplicationValues =
    { intake : Int
    , yearLevel : Int
    , firstName : String
    , lastName : String
    , dateOfBirth : Maybe Date
    , currentSchool : Maybe String
    , source : String
    , siblingOf : Maybe Int
    , guardianName : Maybe String
    , guardianEmail : Maybe String
    , guardianPhone : Maybe String
    }


application : Form.Form () ApplicationFields ApplicationValues
application =
    let
        isSibling f state =
            Form.get f.source state == Just "sibling"
    in
    Spec.define "application" ApplicationFields ApplicationValues
        |> Spec.with (Spec.choice Ids.int "intake" |> Spec.label (say "Opptak" "Intake") |> Spec.required |> Spec.serverKey "intakeYearId")
        |> Spec.with (Spec.choice Ids.int "yearLevel" |> Spec.label (say "Trinn" "Year level") |> Spec.required |> Spec.serverKey "yearLevel")
        |> Spec.with (Spec.text "firstName" |> Spec.label (say "Fornavn" "First name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "firstName")
        |> Spec.with (Spec.text "lastName" |> Spec.label (say "Etternavn" "Last name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "lastName")
        |> Spec.with (Spec.date "dateOfBirth" |> Spec.label (say "Fødselsdato" "Date of birth") |> Spec.serverKey "dateOfBirth")
        |> Spec.with (Spec.text "currentSchool" |> Spec.label (say "Nåværende skole" "Current school") |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "currentSchool")
        |> Spec.with (Spec.choice Ids.string "source" |> Spec.label (say "Kom fra" "Came from") |> Spec.required |> Spec.serverKey "source")
        |> Spec.with (Spec.choice Ids.int "siblingOf" |> Spec.label (say "Søsken på skolen" "Sibling at the school") |> Spec.serverKey "siblingOf")
        |> Spec.with (Spec.text "guardianName" |> Spec.label (say "Foresattes navn" "Guardian's name") |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "guardianName")
        |> Spec.with (Spec.text "guardianEmail" |> Spec.label (say "Foresattes e-post" "Guardian's email") |> Spec.rules [ Validate.email ] |> Spec.serverKey "guardianEmail")
        |> Spec.with (Spec.text "guardianPhone" |> Spec.label (say "Foresattes telefon" "Guardian's phone") |> Spec.rules [ Validate.maxLength 40 ] |> Spec.serverKey "guardianPhone")
        |> Spec.shownWhen isSibling .siblingOf
        |> Spec.requiredWhen isSibling .siblingOf
        |> Spec.build


applicationFields : ApplicationFields
applicationFields =
    Form.fields application


fromApplication : Application -> ApplicationValues
fromApplication a =
    let
        filled s =
            if s == "" then
                Nothing

            else
                Just s
    in
    { intake = a.intakeYearId
    , yearLevel = a.yearLevel
    , firstName = a.firstName
    , lastName = a.lastName
    , dateOfBirth = a.dateOfBirth |> Maybe.andThen Date.fromIso
    , currentSchool = filled a.currentSchool
    , source = a.source
    , siblingOf = a.siblingOf
    , guardianName = filled a.guardianName
    , guardianEmail = filled a.guardianEmail
    , guardianPhone = filled a.guardianPhone
    }


fillApplication : Application -> Form.State () -> Form.State ()
fillApplication a state =
    let
        f =
            applicationFields
    in
    state
        |> Form.set f.intake (Just a.intakeYearId)
        |> Form.set f.yearLevel (Just a.yearLevel)
        |> Form.set f.firstName a.firstName
        |> Form.set f.lastName a.lastName
        |> Form.set f.dateOfBirth (a.dateOfBirth |> Maybe.andThen Date.fromIso)
        |> Form.set f.currentSchool a.currentSchool
        |> Form.set f.source (Just a.source)
        |> (case a.siblingOf of
                Just id ->
                    Form.setOption f.siblingOf (Select.option id a.sibling) >> Form.set f.siblingOf (Just id)

                Nothing ->
                    identity
           )
        |> Form.set f.guardianName a.guardianName
        |> Form.set f.guardianEmail a.guardianEmail
        |> Form.set f.guardianPhone a.guardianPhone


encodeApplication : Int -> ApplicationValues -> Encode.Value
encodeApplication version v =
    Encode.object
        [ ( "version", Encode.int version )
        , ( "intakeYearId", Encode.int v.intake )
        , ( "yearLevel", Encode.int v.yearLevel )
        , ( "firstName", Encode.string v.firstName )
        , ( "lastName", Encode.string v.lastName )
        , ( "dateOfBirth", maybe (Date.toIso >> Encode.string) v.dateOfBirth )
        , ( "currentSchool", Encode.string (Maybe.withDefault "" v.currentSchool) )
        , ( "source", Encode.string v.source )
        , ( "siblingOf", maybe Encode.int v.siblingOf )
        , ( "guardianName", Encode.string (Maybe.withDefault "" v.guardianName) )
        , ( "guardianEmail", Encode.string (Maybe.withDefault "" v.guardianEmail) )
        , ( "guardianPhone", Encode.string (Maybe.withDefault "" v.guardianPhone) )
        ]


maybe : (a -> Encode.Value) -> Maybe a -> Encode.Value
maybe encode value =
    value |> Maybe.map encode |> Maybe.withDefault Encode.null



-- WHAT A STAGE NEEDS


type alias StageFields =
    { target : Form.Field String
    , dateOfBirth : Form.Field (Maybe Date)
    , guardianName : Form.Field String
    , guardianEmail : Form.Field String
    , guardianPhone : Form.Field String
    , interviewAt : Form.Field (Maybe DateTime)
    , score : Form.Field (Maybe Float)
    , decisionNote : Form.Field String
    , offerExpires : Form.Field (Maybe Date)
    }


type alias StageValues =
    { target : Maybe String
    , dateOfBirth : Maybe Date
    , guardianName : Maybe String
    , guardianEmail : Maybe String
    , guardianPhone : Maybe String
    , interviewAt : Maybe DateTime
    , score : Maybe Float
    , decisionNote : Maybe String
    , offerExpires : Maybe Date
    }


stage : Form.Form () StageFields StageValues
stage =
    let
        on names f state =
            List.member (Form.get f.target state) names

        contact =
            on [ "applied" ]

        interview =
            on [ "interview" ]

        offer =
            on [ "offered" ]
    in
    Spec.define "stage" StageFields StageValues
        |> Spec.with (Spec.text "target")
        |> Spec.with (Spec.date "dateOfBirth" |> Spec.label (say "Fødselsdato" "Date of birth") |> Spec.serverKey "dateOfBirth")
        |> Spec.with (Spec.text "guardianName" |> Spec.label (say "Foresattes navn" "Guardian's name") |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "guardianName")
        |> Spec.with (Spec.text "guardianEmail" |> Spec.label (say "Foresattes e-post" "Guardian's email") |> Spec.rules [ Validate.email ] |> Spec.serverKey "guardianEmail")
        |> Spec.with (Spec.text "guardianPhone" |> Spec.label (say "Foresattes telefon" "Guardian's phone") |> Spec.rules [ Validate.maxLength 40 ] |> Spec.serverKey "guardianPhone")
        |> Spec.with (Spec.dateTime "interviewAt" |> Spec.label (say "Tidspunkt for intervju" "Interview time") |> Spec.serverKey "interviewAt")
        |> Spec.with (Spec.number "score" |> Spec.label (say "Poengsum (0–100)" "Score (0–100)") |> Spec.whole |> Spec.range 0 100 |> Spec.serverKey "score")
        |> Spec.with (Spec.text "decisionNote" |> Spec.label (say "Begrunnelse" "Reason for the offer") |> Spec.rules [ Validate.maxLength 1000 ] |> Spec.serverKey "decisionNote")
        |> Spec.with (Spec.date "offerExpires" |> Spec.label (say "Svarfrist" "Answer by") |> Spec.serverKey "offerExpiresOn")
        |> Spec.shownWhen contact .dateOfBirth
        |> Spec.requiredWhen contact .dateOfBirth
        |> Spec.shownWhen contact .guardianName
        |> Spec.requiredWhen contact .guardianName
        |> Spec.shownWhen contact .guardianEmail
        |> Spec.shownWhen contact .guardianPhone
        |> Spec.shownWhen interview .interviewAt
        |> Spec.requiredWhen interview .interviewAt
        |> Spec.shownWhen offer .score
        |> Spec.requiredWhen offer .score
        |> Spec.shownWhen offer .decisionNote
        |> Spec.requiredWhen offer .decisionNote
        |> Spec.shownWhen offer .offerExpires
        |> Spec.build


stageFields : StageFields
stageFields =
    Form.fields stage


fillStage : String -> Application -> Form.State ()
fillStage target a =
    let
        f =
            stageFields
    in
    Form.init stage
        |> Form.set f.target target
        |> Form.set f.dateOfBirth (a.dateOfBirth |> Maybe.andThen Date.fromIso)
        |> Form.set f.guardianName a.guardianName
        |> Form.set f.guardianEmail a.guardianEmail
        |> Form.set f.guardianPhone a.guardianPhone
        |> Form.set f.interviewAt (a.interviewAt |> Maybe.andThen DateTimePicker.fromIso)
        |> Form.set f.score (Maybe.map toFloat a.score)
        |> Form.set f.decisionNote a.decisionNote
        |> Form.markClean


{-| The body of a move: the stage, the place in it, and only the fields the stage asked for.
-}
encodeStage : { version : Int, stage : String, position : Int } -> Maybe StageValues -> Encode.Value
encodeStage move values =
    let
        given key encode value =
            value |> Maybe.map (\v -> [ ( key, encode v ) ]) |> Maybe.withDefault []
    in
    Encode.object
        ([ ( "version", Encode.int move.version ), ( "stage", Encode.string move.stage ), ( "position", Encode.int move.position ) ]
            ++ (case values of
                    Nothing ->
                        []

                    Just v ->
                        given "dateOfBirth" (Date.toIso >> Encode.string) v.dateOfBirth
                            ++ given "guardianName" Encode.string v.guardianName
                            ++ given "guardianEmail" Encode.string v.guardianEmail
                            ++ given "guardianPhone" Encode.string v.guardianPhone
                            ++ given "interviewAt" (DateTimePicker.toIso >> String.left 16 >> Encode.string) v.interviewAt
                            ++ given "score" (round >> Encode.int) v.score
                            ++ given "decisionNote" Encode.string v.decisionNote
                            ++ given "offerExpiresOn" (Date.toIso >> Encode.string) v.offerExpires
               )
        )
