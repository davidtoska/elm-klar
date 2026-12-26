module Page.IssueForm.Spec exposing
    ( Base
    , Fields
    , Values
    , baseOf
    , decodeDraft
    , draftOf
    , encode
    , fields
    , fill
    , form
    , fresh
    , fromValues
    , isQuick
    , keep
    , quickDraft
    , restore
    , withRecordOptions
    )

{-| The issue form, declared once. Labels are given per language with `Spec.label`, so one
declaration serves English and Norwegian and the error summary names the fields in the
language of the person (FINDINGS entry 7). `fill` loads a record, `fromValues` loads form
values (the round-trip test uses it), the draft is what survives a lost session.
-}

import Api exposing (IssueDetail)
import Copy
import Copy.IssueForm as CopyForm
import Copy.Releases as CopyReleases
import Json.Decode as D
import Json.Encode as E
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Select as Select
import Klar.Validate as Validate


type alias Fields =
    { project : Form.Field (Maybe Int)
    , issueType : Form.Field (Maybe String)
    , title : Form.Field String
    , description : Form.Field String
    , status : Form.Field (Maybe String)
    , priority : Form.Field (Maybe String)
    , estimate : Form.Field (Maybe Float)
    , assignee : Form.Field (Maybe Int)
    , sprint : Form.Field (Maybe Int)
    , release : Form.Field (Maybe Int)
    , parent : Form.Field (Maybe Int)
    , startDate : Form.Field (Maybe Date)
    , dueDate : Form.Field (Maybe Date)
    , labels : Form.Field (List String)
    }


type alias Values =
    { project : Int
    , issueType : String
    , title : String
    , description : Maybe String
    , status : Maybe String
    , priority : String
    , estimate : Maybe Float
    , assignee : Maybe Int
    , sprint : Maybe Int
    , release : Maybe Int
    , parent : Maybe Int
    , startDate : Maybe Date
    , dueDate : Maybe Date
    , labels : List String
    }


form : Form.Form () Fields Values
form =
    Spec.define "issue" Fields Values
        |> Spec.with (Spec.choice Ids.int "Project" |> Spec.label Copy.project |> Spec.required |> Spec.serverKey "projectId")
        |> Spec.with (Spec.choice Ids.string "Type" |> Spec.label CopyForm.typeLabel |> Spec.required |> Spec.serverKey "type")
        |> Spec.with (Spec.text "Title" |> Spec.label Copy.title |> Spec.required |> Spec.rules [ Validate.maxLength 200 ])
        |> Spec.with (Spec.text "Description" |> Spec.label Copy.description |> Spec.rules [ Validate.maxLength 20000 ])
        |> Spec.with (Spec.choice Ids.string "Status" |> Spec.label Copy.status)
        |> Spec.with (Spec.choice Ids.string "Priority" |> Spec.label Copy.priority |> Spec.required)
        |> Spec.with (Spec.number "Estimate" |> Spec.label Copy.estimate |> Spec.whole |> Spec.range 0 100)
        |> Spec.with (Spec.choice Ids.int "Assignee" |> Spec.label Copy.assignee |> Spec.serverKey "assigneeId")
        |> Spec.with (Spec.choice Ids.int "Sprint" |> Spec.label Copy.sprint |> Spec.serverKey "sprintId")
        |> Spec.with (Spec.choice Ids.int "Release" |> Spec.label CopyReleases.release |> Spec.serverKey "releaseId")
        |> Spec.with (Spec.choice Ids.int "Parent epic" |> Spec.label Copy.parent |> Spec.serverKey "parentId")
        |> Spec.with (Spec.date "Start date" |> Spec.label Copy.startDate |> Spec.serverKey "startDate")
        |> Spec.with (Spec.date "Due date" |> Spec.label Copy.dueDate |> Spec.serverKey "dueDate")
        |> Spec.with (Spec.choices Ids.string "Labels" |> Spec.label Copy.labelsLabel |> Spec.serverKey "labels")
        |> Spec.checkFields
            (\locale f state ->
                case ( Form.get f.startDate state, Form.get f.dueDate state ) of
                    ( Just start, Just due ) ->
                        if Date.compare due start == LT then
                            [ Form.problem f.dueDate (Copy.dueBeforeStart locale) ]

                        else
                            []

                    _ ->
                        []
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| What the form starts as: a new issue is a task of medium priority.
-}
fresh : Form.State ()
fresh =
    Form.init form
        |> Form.set fields.issueType (Just "task")
        |> Form.set fields.priority (Just "medium")
        |> Form.markClean


{-| Load a record into a form (edit).
-}
fill : IssueDetail -> Form.State () -> Form.State ()
fill detail state =
    let
        issue =
            detail.issue
    in
    state
        |> Form.set fields.project (Just issue.projectId)
        |> Form.set fields.issueType (Just issue.issueType)
        |> Form.set fields.title issue.title
        |> Form.set fields.description detail.description
        |> Form.set fields.status (Just issue.status)
        |> Form.set fields.priority (Just issue.priority)
        |> Form.set fields.estimate (Api.pointsOf issue |> Maybe.map toFloat)
        |> Form.set fields.assignee issue.assigneeId
        |> Form.set fields.sprint issue.sprintId
        |> Form.set fields.release detail.releaseId
        |> Form.set fields.parent issue.parentId
        |> Form.set fields.startDate (Date.fromIso detail.startDate)
        |> Form.set fields.dueDate (Date.fromIso issue.dueDate)
        |> Form.set fields.labels issue.labels
        |> Form.markClean


{-| The record's own choices as options, so a select shows its label before the lists arrive.
-}
withRecordOptions : IssueDetail -> Form.State () -> Form.State ()
withRecordOptions detail state =
    let
        issue =
            detail.issue

        option field id name =
            case id of
                Just value ->
                    if name == "" then
                        identity

                    else
                        Form.setOption field (Select.option value name)

                Nothing ->
                    identity
    in
    state
        |> option fields.assignee issue.assigneeId issue.assigneeName
        |> option fields.sprint issue.sprintId issue.sprintName
        |> option fields.release detail.releaseId detail.releaseName
        |> option fields.parent issue.parentId issue.parentKey


{-| Load form values into a form: what `Form.toValues` gives back is what went in.
-}
fromValues : Values -> Form.State () -> Form.State ()
fromValues v state =
    state
        |> Form.set fields.project (Just v.project)
        |> Form.set fields.issueType (Just v.issueType)
        |> Form.set fields.title v.title
        |> Form.set fields.description (Maybe.withDefault "" v.description)
        |> Form.set fields.status v.status
        |> Form.set fields.priority (Just v.priority)
        |> Form.set fields.estimate v.estimate
        |> Form.set fields.assignee v.assignee
        |> Form.set fields.sprint v.sprint
        |> Form.set fields.release v.release
        |> Form.set fields.parent v.parent
        |> Form.set fields.startDate v.startDate
        |> Form.set fields.dueDate v.dueDate
        |> Form.set fields.labels v.labels


{-| The body of a POST or PUT.
-}
encode : { full : Bool, version : Maybe Int } -> Values -> E.Value
encode { full, version } v =
    let
        nullable encoder value =
            Maybe.map encoder value |> Maybe.withDefault E.null

        day value =
            Maybe.map Date.toIso value |> Maybe.withDefault ""

        common =
            [ ( "type", E.string v.issueType )
            , ( "title", E.string v.title )
            , ( "description", E.string (Maybe.withDefault "" v.description) )
            , ( "priority", E.string v.priority )
            , ( "estimate", nullable (round >> E.int) v.estimate )
            , ( "assigneeId", nullable E.int v.assignee )
            , ( "sprintId", nullable E.int v.sprint )
            , ( "releaseId", nullable E.int v.release )
            , ( "parentId", nullable E.int v.parent )
            , ( "startDate", E.string (day v.startDate) )
            , ( "dueDate", E.string (day v.dueDate) )
            , ( "labels", E.list E.string v.labels )
            ]

        status =
            case v.status of
                Just s ->
                    [ ( "status", E.string s ) ]

                Nothing ->
                    []
    in
    if full then
        E.object
            (case version of
                Nothing ->
                    ( "projectId", E.int v.project ) :: status ++ common

                Just current ->
                    ( "version", E.int current ) :: status ++ common
            )

    else
        -- A customer's request: the team plans it (the server refuses the rest).
        E.object
            [ ( "projectId", E.int v.project )
            , ( "type", E.string v.issueType )
            , ( "title", E.string v.title )
            , ( "description", E.string (Maybe.withDefault "" v.description) )
            ]



-- THE DRAFT: what a lost session keeps


{-| What an edit started from: the version it is saved on top of, and the values it had.
-}
type alias Base =
    { version : Int, form : Form.State () }


baseOf : IssueDetail -> Base
baseOf detail =
    { version = detail.issue.version, form = fill detail (Form.init form) }


{-| The draft of an edit, with what it started from. Without that, a draft that comes back would be saved over
what other people have changed meanwhile.
-}
keep : Maybe Base -> Form.State () -> E.Value
keep base state =
    case base of
        Just started ->
            E.object (( "base", E.object (( "version", E.int started.version ) :: values started.form) ) :: values state)

        Nothing ->
            draftOf state


{-| Put a kept edit back on the record as it is now. The values and the version it started from come with it.
-}
restore : E.Value -> IssueDetail -> Form.State () -> ( Base, Form.State () )
restore draft detail loaded =
    let
        kept decoder =
            D.decodeValue (D.field "base" decoder) draft
    in
    case ( kept D.value, kept (D.field "version" D.int) ) of
        ( Ok base, Ok version ) ->
            let
                started =
                    decodeDraft base loaded |> Form.markClean
            in
            ( { version = version, form = started }, decodeDraft draft started )

        _ ->
            ( baseOf detail, decodeDraft draft loaded )


{-| The text of every field as typed, also when the form is not valid yet.
-}
draftOf : Form.State () -> E.Value
draftOf state =
    E.object (values state)


values : Form.State () -> List ( String, E.Value )
values state =
    let
        maybe encoder value =
            Maybe.map encoder value |> Maybe.withDefault E.null
    in
    [ ( "project", maybe E.int (Form.get fields.project state) )
    , ( "type", maybe E.string (Form.get fields.issueType state) )
    , ( "title", E.string (Form.get fields.title state) )
    , ( "description", E.string (Form.get fields.description state) )
    , ( "status", maybe E.string (Form.get fields.status state) )
    , ( "priority", maybe E.string (Form.get fields.priority state) )
    , ( "estimate", maybe E.float (Form.get fields.estimate state) )
    , ( "assignee", maybe E.int (Form.get fields.assignee state) )
    , ( "sprint", maybe E.int (Form.get fields.sprint state) )
    , ( "release", maybe E.int (Form.get fields.release state) )
    , ( "parent", maybe E.int (Form.get fields.parent state) )
    , ( "start", maybe (Date.toIso >> E.string) (Form.get fields.startDate state) )
    , ( "due", maybe (Date.toIso >> E.string) (Form.get fields.dueDate state) )
    , ( "labels", E.list E.string (Form.get fields.labels state) )
    ]


{-| What quick create hands to the full form. It is not a draft that came back, and says so.
-}
quickDraft : { project : Maybe Int, title : String } -> E.Value
quickDraft { project, title } =
    E.object
        [ ( "quick", E.bool True )
        , ( "project", Maybe.map E.int project |> Maybe.withDefault E.null )
        , ( "title", E.string title )
        ]


isQuick : E.Value -> Bool
isQuick draft =
    D.decodeValue (D.field "quick" D.bool) draft == Ok True


type alias Draft =
    { project : Maybe Int
    , issueType : Maybe String
    , title : String
    , description : String
    , status : Maybe String
    , priority : Maybe String
    , estimate : Maybe Float
    , assignee : Maybe Int
    , sprint : Maybe Int
    , release : Maybe Int
    , parent : Maybe Int
    , startDate : Maybe Date
    , dueDate : Maybe Date
    , labels : List String
    }


{-| Put a draft back; a draft that does not decode leaves the form as it is.
-}
decodeDraft : E.Value -> Form.State () -> Form.State ()
decodeDraft draft state =
    let
        optional name inner =
            D.oneOf [ D.field name (D.nullable inner), D.succeed Nothing ]

        day name =
            D.map (Maybe.andThen Date.fromIso) (optional name D.string)

        decoder =
            D.succeed Draft
                |> andMap (optional "project" D.int)
                |> andMap (optional "type" D.string)
                |> andMap (D.oneOf [ D.field "title" D.string, D.succeed "" ])
                |> andMap (D.oneOf [ D.field "description" D.string, D.succeed "" ])
                |> andMap (optional "status" D.string)
                |> andMap (optional "priority" D.string)
                |> andMap (optional "estimate" D.float)
                |> andMap (optional "assignee" D.int)
                |> andMap (optional "sprint" D.int)
                |> andMap (optional "release" D.int)
                |> andMap (optional "parent" D.int)
                |> andMap (day "start")
                |> andMap (day "due")
                |> andMap (D.oneOf [ D.field "labels" (D.list D.string), D.succeed [] ])
    in
    case D.decodeValue decoder draft of
        Ok d ->
            let
                -- Neither can be emptied in the form: a draft without one says nothing about it.
                kept field value =
                    if value == Nothing then
                        Form.get field state

                    else
                        value
            in
            state
                |> Form.set fields.project d.project
                |> Form.set fields.issueType (kept fields.issueType d.issueType)
                |> Form.set fields.title d.title
                |> Form.set fields.description d.description
                |> Form.set fields.status d.status
                |> Form.set fields.priority (kept fields.priority d.priority)
                |> Form.set fields.estimate d.estimate
                |> Form.set fields.assignee d.assignee
                |> Form.set fields.sprint d.sprint
                |> Form.set fields.release d.release
                |> Form.set fields.parent d.parent
                |> Form.set fields.startDate d.startDate
                |> Form.set fields.dueDate d.dueDate
                |> Form.set fields.labels d.labels

        Err _ ->
            state


andMap : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
andMap next previous =
    D.map2 (\f x -> f x) previous next
