module Page.IssueForm.Conflict exposing
    ( FieldId
    , Names
    , apply
    , emptyNames
    , fieldList
    , ids
    , names
    )

{-| The three versions of an edit that met a 409: the values the form was opened with (base), what the
person has typed (yours) and what the server holds now (theirs, read from the problem body).
Every field of the form takes part; the resolver shows the ones that differ.
-}

import Api exposing (IssueDetail)
import Api.Releases exposing (Release)
import Copy
import Copy.IssueForm as CopyForm
import Copy.Releases as CopyReleases
import Dict exposing (Dict)
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Page.IssueForm.Spec exposing (fields)


type FieldId
    = FType
    | FTitle
    | FDescription
    | FStatus
    | FPriority
    | FEstimate
    | FAssignee
    | FSprint
    | FRelease
    | FParent
    | FStart
    | FDue
    | FLabels


{-| The names the choices are shown with.
-}
type alias Names =
    { users : Dict Int String
    , sprints : Dict Int String
    , releases : Dict Int String
    , epics : Dict Int String
    , statuses : Dict String String
    }


emptyNames : Names
emptyNames =
    { users = Dict.empty, sprints = Dict.empty, releases = Dict.empty, epics = Dict.empty, statuses = Dict.empty }


{-| The names the form has loaded.
-}
names :
    { a
        | users : Remote (List Api.User)
        , sprints : Remote (List Api.Sprint)
        , releases : Remote (List Release)
        , epics : Remote (List Api.Issue)
        , statuses : List Api.Status
    }
    -> Names
names model =
    let
        loaded toPair remote =
            Remote.toMaybe remote |> Maybe.withDefault [] |> List.map toPair |> Dict.fromList
    in
    { users = loaded (\u -> ( u.id, u.name )) model.users
    , sprints = loaded (\s -> ( s.id, s.name )) model.sprints
    , releases = loaded (\x -> ( x.id, x.name )) model.releases
    , epics = loaded (\e -> ( e.id, e.key ++ " " ++ e.title )) model.epics
    , statuses = model.statuses |> List.map (\s -> ( s.key, s.name )) |> Dict.fromList
    }


ids : Ids FieldId
ids =
    Ids.list key [ FType, FTitle, FDescription, FStatus, FPriority, FEstimate, FAssignee, FSprint, FRelease, FParent, FStart, FDue, FLabels ]


key : FieldId -> String
key id =
    case id of
        FType ->
            "type"

        FTitle ->
            "title"

        FDescription ->
            "description"

        FStatus ->
            "status"

        FPriority ->
            "priority"

        FEstimate ->
            "estimate"

        FAssignee ->
            "assignee"

        FSprint ->
            "sprint"

        FRelease ->
            "release"

        FParent ->
            "parent"

        FStart ->
            "start"

        FDue ->
            "due"

        FLabels ->
            "labels"


type alias Sides =
    { base : Form.State (), yours : Form.State (), theirs : IssueDetail }


type alias Versions a =
    { base : Maybe a, yours : Maybe a, theirs : Maybe a }


versions : (IssueDetail -> Maybe a) -> (Form.State () -> Maybe a) -> Sides -> Versions a
versions ofRecord ofForm sides =
    { base = ofForm sides.base, yours = ofForm sides.yours, theirs = ofRecord sides.theirs }


typeVersions : Sides -> Versions String
typeVersions =
    versions (.issue >> .issueType >> Just) (Form.get fields.issueType)


titleVersions : Sides -> Versions String
titleVersions =
    versions (.issue >> .title >> Just) (Form.get fields.title >> String.trim >> Just)


descriptionVersions : Sides -> Versions String
descriptionVersions =
    versions (.description >> Just) (Form.get fields.description >> Just)


statusVersions : Sides -> Versions String
statusVersions =
    versions (.issue >> .status >> Just) (Form.get fields.status)


priorityVersions : Sides -> Versions String
priorityVersions =
    versions (.issue >> .priority >> Just) (Form.get fields.priority)


estimateVersions : Sides -> Versions Int
estimateVersions =
    versions (.issue >> Api.pointsOf) (Form.get fields.estimate >> Maybe.map round)


assigneeVersions : Sides -> Versions Int
assigneeVersions =
    versions (.issue >> .assigneeId) (Form.get fields.assignee)


sprintVersions : Sides -> Versions Int
sprintVersions =
    versions (.issue >> .sprintId) (Form.get fields.sprint)


releaseVersions : Sides -> Versions Int
releaseVersions =
    versions .releaseId (Form.get fields.release)


parentVersions : Sides -> Versions Int
parentVersions =
    versions (.issue >> .parentId) (Form.get fields.parent)


startVersions : Sides -> Versions Date
startVersions =
    versions (.startDate >> Date.fromIso) (Form.get fields.startDate)


dueVersions : Sides -> Versions Date
dueVersions =
    versions (.issue >> .dueDate >> Date.fromIso) (Form.get fields.dueDate)


labelVersions : Sides -> Versions (List String)
labelVersions =
    versions (.issue >> .labels >> List.sort >> Just) (Form.get fields.labels >> List.sort >> Just)


showText : String -> String
showText text =
    text


{-| The fields the resolver compares, in the order of the form.
-}
fieldList : Locale -> Names -> Form.State () -> Form.State () -> IssueDetail -> List (ConflictResolver.Field FieldId)
fieldList l known base yours theirs =
    let
        sides =
            { base = base, yours = yours, theirs = theirs }

        named dict id =
            Dict.get id dict |> Maybe.withDefault (String.fromInt id)
    in
    [ ConflictResolver.fieldWith (Copy.issueType l) FType (CopyForm.typeLabel l) (typeVersions sides)
    , ConflictResolver.fieldWith showText FTitle (Copy.title l) (titleVersions sides)
    , ConflictResolver.fieldWith showText FDescription (Copy.description l) (descriptionVersions sides)
    , ConflictResolver.fieldWith (\s -> Dict.get s known.statuses |> Maybe.withDefault s) FStatus (Copy.status l) (statusVersions sides)
    , ConflictResolver.fieldWith (Copy.priorityName l) FPriority (Copy.priority l) (priorityVersions sides)
    , ConflictResolver.fieldWith String.fromInt FEstimate (Copy.estimate l) (estimateVersions sides)
    , ConflictResolver.fieldWith (named known.users) FAssignee (Copy.assignee l) (assigneeVersions sides)
    , ConflictResolver.fieldWith (named known.sprints) FSprint (Copy.sprint l) (sprintVersions sides)
    , ConflictResolver.fieldWith (named known.releases) FRelease (CopyReleases.release l) (releaseVersions sides)
    , ConflictResolver.fieldWith (named known.epics) FParent (Copy.parent l) (parentVersions sides)
    , ConflictResolver.fieldWith Date.toIso FStart (Copy.startDate l) (startVersions sides)
    , ConflictResolver.fieldWith Date.toIso FDue (Copy.dueDate l) (dueVersions sides)
    , ConflictResolver.fieldWith (String.join ", ") FLabels (Copy.labelsLabel l) (labelVersions sides)
    ]


{-| Write every decided field into the form. A field that is not decided (or whose versions moved
since the choice) is left as typed.
-}
apply : Locale -> Names -> Form.State () -> IssueDetail -> ConflictResolver.State -> Form.State () -> Form.State ()
apply l known base theirs resolver state =
    let
        sides =
            { base = base, yours = state, theirs = theirs }

        named dict id =
            Dict.get id dict |> Maybe.withDefault (String.fromInt id)

        take show id versionsOf set form =
            case ConflictResolver.resolvedValue ids show id (versionsOf sides) resolver of
                Just winner ->
                    set winner form

                Nothing ->
                    form
    in
    state
        |> take (Copy.issueType l) FType typeVersions (Form.set fields.issueType)
        |> take showText FTitle titleVersions (Maybe.withDefault "" >> Form.set fields.title)
        |> take showText FDescription descriptionVersions (Maybe.withDefault "" >> Form.set fields.description)
        |> take (\s -> Dict.get s known.statuses |> Maybe.withDefault s) FStatus statusVersions (Form.set fields.status)
        |> take (Copy.priorityName l) FPriority priorityVersions (Form.set fields.priority)
        |> take String.fromInt FEstimate estimateVersions (Maybe.map toFloat >> Form.set fields.estimate)
        |> take (named known.users) FAssignee assigneeVersions (Form.set fields.assignee)
        |> take (named known.sprints) FSprint sprintVersions (Form.set fields.sprint)
        |> take (named known.releases) FRelease releaseVersions (Form.set fields.release)
        |> take (named known.epics) FParent parentVersions (Form.set fields.parent)
        |> take Date.toIso FStart startVersions (Form.set fields.startDate)
        |> take Date.toIso FDue dueVersions (Form.set fields.dueDate)
        |> take (String.join ", ") FLabels labelVersions (Maybe.withDefault [] >> Form.set fields.labels)
