module Page.StudentSpec exposing
    ( Fields
    , GuardianFields
    , GuardianValues
    , Values
    , age
    , encode
    , fields
    , fill
    , fillGuardian
    , form
    , fromStudent
    , guardianForm
    , guardianRowFields
    , statusesFor
    )

{-| The declaration of the student form (screen 5): fields, labels in both languages, the client
rules, how a student is loaded into it and how its values are sent. A constant; the page keeps
the `Form.State`. `Page.StudentForm` draws it and `tests/FormTest.elm` checks it.
-}

import Api.People exposing (Student)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.MaskedInput as MaskedInput
import Klar.Validate as Validate


type alias GuardianFields =
    { existing : Form.Field (Maybe Int)
    , firstName : Form.Field String
    , lastName : Form.Field String
    , email : Form.Field String
    , phone : Form.Field String
    , relation : Form.Field (Maybe String)
    , primary : Form.Field Bool
    , billing : Form.Field Bool
    , messages : Form.Field Bool
    , portal : Form.Field Bool
    }


type alias GuardianValues =
    { guardianId : Maybe Int
    , firstName : Maybe String
    , lastName : Maybe String
    , email : Maybe String
    , phone : Maybe String
    , relation : String
    , isPrimary : Bool
    , isBilling : Bool
    , receivesMessages : Bool
    , portalAccess : Bool
    }


type alias Fields =
    { number : Form.Field String
    , firstName : Form.Field String
    , lastName : Form.Field String
    , dateOfBirth : Form.Field (Maybe Date)
    , yearLevel : Form.Field (Maybe Int)
    , group : Form.Field (Maybe Int)
    , status : Form.Field (Maybe String)
    , enrolledOn : Form.Field (Maybe Date)
    , leftOn : Form.Field (Maybe Date)
    , email : Form.Field String
    , phone : Form.Field String
    , address : Form.Field String
    , postalCode : Form.Field (Maybe String)
    , city : Form.Field String
    , notes : Form.Field String
    , medicalNote : Form.Field String
    , guardians : Form.Field (Form.Rows GuardianFields)
    }


type alias Values =
    { number : Maybe String
    , firstName : String
    , lastName : String
    , dateOfBirth : Date
    , yearLevel : Int
    , groupId : Maybe Int
    , status : String
    , enrolledOn : Date
    , leftOn : Maybe Date
    , email : Maybe String
    , phone : Maybe String
    , address : Maybe String
    , postalCode : Maybe String
    , city : Maybe String
    , notes : Maybe String
    , medicalNote : Maybe String
    , guardians : List GuardianValues
    }


{-| The statuses to choose from. Only admissions makes a student admitted, so it is offered only to one
who already is.
-}
statusesFor : Maybe String -> List String
statusesFor current =
    [ "active", "leave", "graduated", "withdrawn" ]
        ++ (if current == Just "admitted" then
                [ "admitted" ]

            else
                []
           )


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


noExisting : GuardianFields -> Form.State () -> Bool
noExisting f state =
    Form.get f.existing state == Nothing


guardianForm : Form.Form () GuardianFields GuardianValues
guardianForm =
    Spec.define "guardian" GuardianFields GuardianValues
        |> Spec.with (Spec.choice Ids.int "existing" |> Spec.label (say "Eksisterende foresatt" "Existing guardian") |> Spec.serverKey "guardianId")
        |> Spec.with (Spec.text "firstName" |> Spec.label (say "Fornavn" "First name") |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "firstName")
        |> Spec.with (Spec.text "lastName" |> Spec.label (say "Etternavn" "Last name") |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "lastName")
        |> Spec.with (Spec.text "email" |> Spec.label (say "E-post" "Email") |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.text "phone" |> Spec.label (say "Telefon" "Phone") |> Spec.serverKey "phone")
        |> Spec.with (Spec.choice Ids.string "relation" |> Spec.required |> Spec.label (say "Relasjon" "Relation") |> Spec.serverKey "relation")
        |> Spec.with (Spec.toggle "primary" |> Spec.label (say "Hovedkontakt" "Primary contact") |> Spec.serverKey "isPrimary")
        |> Spec.with (Spec.toggle "billing" |> Spec.label (say "Faktura" "Billing") |> Spec.serverKey "isBilling")
        |> Spec.with (Spec.toggle "messages" |> Spec.label (say "Får meldinger" "Receives messages") |> Spec.serverKey "receivesMessages")
        |> Spec.with (Spec.toggle "portal" |> Spec.label (say "Portaltilgang" "Portal access") |> Spec.serverKey "portalAccess")
        |> Spec.shownWhen noExisting .firstName
        |> Spec.shownWhen noExisting .lastName
        |> Spec.shownWhen noExisting .email
        |> Spec.shownWhen noExisting .phone
        |> Spec.requiredWhen noExisting .firstName
        |> Spec.requiredWhen noExisting .lastName
        |> Spec.build


guardianRowFields : Form.State () -> List GuardianFields
guardianRowFields =
    Form.rowFields fields.guardians


validNumber : Maybe String -> Bool
validNumber value =
    case value of
        Nothing ->
            True

        Just text ->
            String.startsWith "S-" text
                && String.length text
                >= 6
                && String.length text
                <= 8
                && String.all Char.isDigit (String.dropLeft 2 text)


{-| Whole years between the date of birth and the day, from the ISO texts (YYYY-MM-DD compare as text).
-}
age : Date -> Date -> Int
age birth day =
    let
        b =
            Date.toIso birth

        d =
            Date.toIso day

        year text =
            String.toInt (String.left 4 text) |> Maybe.withDefault 0
    in
    year d
        - year b
        - (if String.dropLeft 5 d < String.dropLeft 5 b then
            1

           else
            0
          )


form : Form.Form () Fields Values
form =
    Spec.define "student" Fields Values
        |> Spec.with
            (Spec.text "number"
                |> Spec.label (say "Elevnummer" "Student number")
                |> Spec.rule validNumber (say "Bruk formen S-20417." "Use the form S-20417.")
                |> Spec.serverKey "number"
            )
        |> Spec.with (Spec.text "firstName" |> Spec.label (say "Fornavn" "First name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "firstName")
        |> Spec.with (Spec.text "lastName" |> Spec.label (say "Etternavn" "Last name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "lastName")
        |> Spec.with (Spec.date "dateOfBirth" |> Spec.label (say "Fødselsdato" "Date of birth") |> Spec.required |> Spec.serverKey "dateOfBirth")
        |> Spec.with (Spec.choice Ids.int "yearLevel" |> Spec.label (say "Årstrinn" "Year") |> Spec.required |> Spec.serverKey "yearLevel")
        |> Spec.with (Spec.choice Ids.int "group" |> Spec.label (say "Klasse" "Group") |> Spec.serverKey "groupId")
        -- KLAR GAP: a field named "status" has the id of the form's save status region (student-status); see FINDINGS.md
        |> Spec.with (Spec.choice Ids.string "schoolStatus" |> Spec.label (say "Status" "Status") |> Spec.required |> Spec.serverKey "status")
        |> Spec.with (Spec.date "enrolledOn" |> Spec.label (say "Innskrevet" "Enrolled on") |> Spec.required |> Spec.serverKey "enrolledOn")
        |> Spec.with (Spec.date "leftOn" |> Spec.label (say "Sluttet" "Left on") |> Spec.serverKey "leftOn")
        |> Spec.with (Spec.text "email" |> Spec.label (say "E-post" "Email") |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.text "phone" |> Spec.label (say "Telefon" "Phone") |> Spec.serverKey "phone")
        |> Spec.with (Spec.text "address" |> Spec.label (say "Adresse" "Address") |> Spec.serverKey "address")
        |> Spec.with (Spec.masked MaskedInput.norwegianPostalCode "postalCode" |> Spec.label (say "Postnummer" "Postal code") |> Spec.serverKey "postalCode")
        |> Spec.with (Spec.text "city" |> Spec.label (say "Sted" "City") |> Spec.serverKey "city")
        |> Spec.with (Spec.text "notes" |> Spec.label (say "Merknader" "Notes") |> Spec.rules [ Validate.maxLength 4000 ] |> Spec.serverKey "notes")
        |> Spec.with (Spec.text "medicalNote" |> Spec.label (say "Medisinsk merknad" "Medical note") |> Spec.rules [ Validate.maxLength 4000 ] |> Spec.serverKey "medicalNote")
        |> Spec.with
            (Spec.rows { label = "guardians", item = \_ -> "Guardian" } guardianForm
                |> Spec.label (say "Foresatte" "Guardians")
                |> Spec.atMost 6
                |> Spec.rule exactlyOneEach (say "Merk nøyaktig én hovedkontakt og én for faktura." "Mark exactly one primary and one billing guardian.")
                |> Spec.serverKey "guardians"
            )
        |> Spec.checkFields ageRule
        |> Spec.checkFields leftRule
        |> Spec.build


exactlyOneEach : List GuardianValues -> Bool
exactlyOneEach rows =
    List.isEmpty rows
        || (List.length (List.filter .isPrimary rows) == 1 && List.length (List.filter .isBilling rows) == 1)


ageRule : Locale -> Fields -> Form.State () -> List (Form.Problem ())
ageRule locale f state =
    case ( Form.get f.dateOfBirth state, Form.get f.enrolledOn state ) of
        ( Just birth, Just enrolled ) ->
            if age birth enrolled < 11 || age birth enrolled > 21 then
                [ Form.problem f.dateOfBirth (say "Eleven må være 11 til 21 år på innskrivingsdatoen." "The student must be 11 to 21 years old on the enrolment date." locale) ]

            else
                []

        _ ->
            []


leftRule : Locale -> Fields -> Form.State () -> List (Form.Problem ())
leftRule locale f state =
    case ( Form.get f.leftOn state, Form.get f.enrolledOn state ) of
        ( Just left, Just enrolled ) ->
            if Date.toIso left < Date.toIso enrolled then
                [ Form.problem f.leftOn (say "Kan ikke være før innskrivingsdatoen." "Cannot be before the enrolment date." locale) ]

            else
                []

        _ ->
            []


fields : Fields
fields =
    Form.fields form


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.number (Maybe.withDefault "" v.number)
        |> Form.set fields.firstName v.firstName
        |> Form.set fields.lastName v.lastName
        |> Form.set fields.dateOfBirth (Just v.dateOfBirth)
        |> Form.set fields.yearLevel (Just v.yearLevel)
        |> Form.set fields.group v.groupId
        |> Form.set fields.status (Just v.status)
        |> Form.set fields.enrolledOn (Just v.enrolledOn)
        |> Form.set fields.leftOn v.leftOn
        |> Form.set fields.email (Maybe.withDefault "" v.email)
        |> Form.set fields.phone (Maybe.withDefault "" v.phone)
        |> Form.set fields.address (Maybe.withDefault "" v.address)
        |> Form.set fields.postalCode v.postalCode
        |> Form.set fields.city (Maybe.withDefault "" v.city)
        |> Form.set fields.notes (Maybe.withDefault "" v.notes)
        |> Form.set fields.medicalNote (Maybe.withDefault "" v.medicalNote)
        |> Form.fillRows fields.guardians fillGuardian v.guardians


fillGuardian : GuardianValues -> GuardianFields -> Form.State () -> Form.State ()
fillGuardian g row state =
    state
        |> Form.set row.existing g.guardianId
        |> Form.set row.firstName (Maybe.withDefault "" g.firstName)
        |> Form.set row.lastName (Maybe.withDefault "" g.lastName)
        |> Form.set row.email (Maybe.withDefault "" g.email)
        |> Form.set row.phone (Maybe.withDefault "" g.phone)
        |> Form.set row.relation (Just g.relation)
        |> Form.set row.primary g.isPrimary
        |> Form.set row.billing g.isBilling
        |> Form.set row.messages g.receivesMessages
        |> Form.set row.portal g.portalAccess


{-| A student the server sent, as form values; `Nothing` for a limited view or a date that does not read.
-}
fromStudent : Student -> Maybe Values
fromStudent s =
    s.detail
        |> Maybe.andThen
            (\d ->
                Maybe.map2
                    (\birth enrolled ->
                        { number = Just s.number
                        , firstName = s.firstName
                        , lastName = s.lastName
                        , dateOfBirth = birth
                        , yearLevel = s.yearLevel
                        , groupId = s.groupId
                        , status = s.status
                        , enrolledOn = enrolled
                        , leftOn = d.leftOn |> Maybe.andThen Date.fromIso
                        , email = nonEmpty d.email
                        , phone = nonEmpty d.phone
                        , address = nonEmpty d.address
                        , postalCode = nonEmpty d.postalCode
                        , city = nonEmpty d.city
                        , notes = nonEmpty d.notes
                        , medicalNote = d.medicalNote |> Maybe.andThen nonEmpty
                        , guardians = List.map linked d.guardians
                        }
                    )
                    (Date.fromIso d.dateOfBirth)
                    (Date.fromIso d.enrolledOn)
            )


linked : Api.People.GuardianRef -> GuardianValues
linked g =
    { guardianId = Just g.id
    , firstName = Nothing
    , lastName = Nothing
    , email = Nothing
    , phone = Nothing
    , relation = g.relation
    , isPrimary = g.isPrimary
    , isBilling = g.isBilling
    , receivesMessages = g.receivesMessages
    , portalAccess = g.portalAccess
    }


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty text then
        Nothing

    else
        Just text


{-| The body of POST and PUT `/api/students`. `version` is the one the form was loaded at (0 on create);
`currency` is kept as the server sent it, because the form does not edit it.
-}
encode : Int -> String -> Values -> Encode.Value
encode version currency v =
    let
        text name value =
            ( name, Encode.string (Maybe.withDefault "" value) )
    in
    Encode.object
        [ ( "version", Encode.int version )
        , text "number" v.number
        , ( "firstName", Encode.string v.firstName )
        , ( "lastName", Encode.string v.lastName )
        , ( "dateOfBirth", Encode.string (Date.toIso v.dateOfBirth) )
        , ( "yearLevel", Encode.int v.yearLevel )
        , ( "groupId", Maybe.map Encode.int v.groupId |> Maybe.withDefault Encode.null )
        , ( "status", Encode.string v.status )
        , ( "enrolledOn", Encode.string (Date.toIso v.enrolledOn) )
        , ( "leftOn", Maybe.map (Date.toIso >> Encode.string) v.leftOn |> Maybe.withDefault Encode.null )
        , text "email" v.email
        , text "phone" v.phone
        , text "address" v.address
        , text "postalCode" v.postalCode
        , text "city" v.city
        , text "notes" v.notes
        , text "medicalNote" v.medicalNote
        , ( "billingCurrency", Encode.string currency )
        , ( "guardians", Encode.list encodeGuardian v.guardians )
        ]


encodeGuardian : GuardianValues -> Encode.Value
encodeGuardian g =
    Encode.object
        [ ( "guardianId", Maybe.map Encode.int g.guardianId |> Maybe.withDefault Encode.null )
        , ( "firstName", Encode.string (Maybe.withDefault "" g.firstName) )
        , ( "lastName", Encode.string (Maybe.withDefault "" g.lastName) )
        , ( "email", Encode.string (Maybe.withDefault "" g.email) )
        , ( "phone", Encode.string (Maybe.withDefault "" g.phone) )
        , ( "relation", Encode.string g.relation )
        , ( "isPrimary", Encode.bool g.isPrimary )
        , ( "isBilling", Encode.bool g.isBilling )
        , ( "receivesMessages", Encode.bool g.receivesMessages )
        , ( "portalAccess", Encode.bool g.portalAccess )
        ]
