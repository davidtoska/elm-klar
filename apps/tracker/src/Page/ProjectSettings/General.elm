module Page.ProjectSettings.General exposing
    ( Base
    , FieldId
    , Fields
    , Values
    , applyDraft
    , baseOf
    , conflictFields
    , conflictIds
    , draftOf
    , encode
    , fields
    , fill
    , form
    , rebase
    , resolve
    )

{-| The general form of a project's settings: name, description, lead and visibility. Two people can have it
open at once: a save sends the fields that were changed with what they were before (`Base`), and the server
refuses only a field that somebody else has changed too.
-}

import Api exposing (ProjectDetail)
import Copy
import Copy.Project as CopyProject
import Copy.ProjectPages as T
import Json.Decode as D
import Json.Encode as E
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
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


{-| The values the person started from.
-}
type alias Base =
    { name : String
    , description : String
    , lead : Maybe Int
    , visibility : Maybe String
    }


baseOf : ProjectDetail -> Base
baseOf detail =
    { name = detail.project.name, description = detail.project.description, lead = detail.leadId, visibility = Just detail.project.visibility }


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
fill detail =
    set (baseOf detail) >> Form.markClean


set : Base -> Form.State () -> Form.State ()
set v state =
    state
        |> Form.set fields.name v.name
        |> Form.set fields.description v.description
        |> Form.set fields.lead v.lead
        |> Form.set fields.visibility v.visibility


typedIn : Form.State () -> Base
typedIn state =
    { name = Form.get fields.name state
    , description = Form.get fields.description state
    , lead = Form.get fields.lead state
    , visibility = Form.get fields.visibility state
    }


{-| The form with changes in it on a newer copy of the project. A field the person has not touched shows what
the project has now; a field they have changed stays, and stays based on what they saw.
-}
rebase : Base -> ProjectDetail -> Form.State () -> ( Base, Form.State () )
rebase base detail state =
    let
        now =
            baseOf detail

        mine =
            typedIn state

        follow get =
            if get mine == get base || get mine == get now then
                ( get now, get now )

            else
                ( get base, get mine )

        name =
            follow .name

        description =
            follow .description

        lead =
            follow .lead

        visibility =
            follow .visibility
    in
    ( { name = Tuple.first name, description = Tuple.first description, lead = Tuple.first lead, visibility = Tuple.first visibility }
    , fill detail state
        |> set { name = Tuple.second name, description = Tuple.second description, lead = Tuple.second lead, visibility = Tuple.second visibility }
    )


{-| The fields as typed and what they were before, kept across a lost session.
-}
draftOf : Base -> Form.State () -> E.Value
draftOf base state =
    let
        encoded v =
            [ ( "name", E.string v.name )
            , ( "description", E.string v.description )
            , ( "lead", Maybe.map E.int v.lead |> Maybe.withDefault E.null )
            , ( "visibility", Maybe.map E.string v.visibility |> Maybe.withDefault E.null )
            ]
    in
    E.object (( "base", E.object (encoded base) ) :: encoded (typedIn state))


{-| Lay a kept draft over the project as it is now; one that does not decode leaves it.
-}
applyDraft : E.Value -> ProjectDetail -> Form.State () -> ( Base, Form.State () )
applyDraft saved detail state =
    let
        text key =
            D.oneOf [ D.field key D.string, D.succeed "" ]

        choice key inner =
            D.oneOf [ D.field key (D.nullable inner), D.succeed Nothing ]

        decoder =
            D.map4 (\n d l v -> { name = n, description = d, lead = l, visibility = v }) (D.field "name" D.string) (text "description") (choice "lead" D.int) (choice "visibility" D.string)
    in
    case D.decodeValue (D.map2 Tuple.pair (D.field "base" decoder) decoder) saved of
        Ok ( base, kept ) ->
            rebase base detail (set kept state)

        Err _ ->
            ( baseOf detail, fill detail state )


{-| The body of a save: the fields that were changed, and in `base` what they were.
-}
encode : Base -> Form.State () -> Values -> E.Value
encode base state v =
    let
        mine =
            typedIn state

        visibility =
            Maybe.withDefault "workspace" >> E.string

        lead =
            Maybe.map E.int >> Maybe.withDefault E.null

        changed =
            [ ( mine.name /= base.name, "name", ( E.string v.name, E.string base.name ) )
            , ( mine.description /= base.description, "description", ( E.string (Maybe.withDefault "" v.description), E.string base.description ) )
            , ( mine.lead /= base.lead, "leadId", ( lead v.lead, lead base.lead ) )
            , ( mine.visibility /= base.visibility, "visibility", ( visibility v.visibility, visibility base.visibility ) )
            ]
                |> List.filter (\( differs, _, _ ) -> differs)
    in
    E.object
        (( "base", E.object (List.map (\( _, key, ( _, before ) ) -> ( key, before )) changed) )
            :: List.map (\( _, key, ( now, _ ) ) -> ( key, now )) changed
        )



-- TWO PEOPLE, ONE FIELD


type FieldId
    = Name
    | Description
    | Lead
    | Visibility


conflictIds : Ids FieldId
conflictIds =
    Ids.list
        (\id ->
            case id of
                Name ->
                    "name"

                Description ->
                    "description"

                Lead ->
                    "lead"

                Visibility ->
                    "visibility"
        )
        [ Name, Description, Lead, Visibility ]


type alias Versions a =
    { base : Maybe a, yours : Maybe a, theirs : Maybe a }


versions : (Base -> Maybe a) -> Base -> Form.State () -> ProjectDetail -> Versions a
versions get base state theirs =
    { base = get base, yours = get (typedIn state), theirs = get (baseOf theirs) }


personOf : ProjectDetail -> Int -> String
personOf detail id =
    List.filter (\u -> u.id == id) detail.members |> List.head |> Maybe.map .name |> Maybe.withDefault (String.fromInt id)


visibilityName : Locale -> String -> String
visibilityName l value =
    if value == "private" then
        T.visibilityPrivate l

    else
        T.visibilityWorkspace l


{-| The fields the resolver compares; it asks about those that both have changed.
-}
conflictFields : Locale -> Base -> Form.State () -> ProjectDetail -> List (ConflictResolver.Field FieldId)
conflictFields l base state theirs =
    [ ConflictResolver.fieldWith identity Name (Copy.name l) (versions (.name >> Just) base state theirs)
    , ConflictResolver.fieldWith identity Description (Copy.description l) (versions (.description >> Just) base state theirs)
    , ConflictResolver.fieldWith (personOf theirs) Lead (CopyProject.lead l) (versions .lead base state theirs)
    , ConflictResolver.fieldWith (visibilityName l) Visibility (T.visibility l) (versions .visibility base state theirs)
    ]


{-| Write the decided values into the form; what is not decided stays as typed.
-}
resolve : Locale -> Base -> ProjectDetail -> ConflictResolver.State -> Form.State () -> Form.State ()
resolve l base theirs resolver state =
    let
        take show id get write next =
            case ConflictResolver.resolvedValue conflictIds show id (versions get base state theirs) resolver of
                Just winner ->
                    write winner next

                Nothing ->
                    next
    in
    state
        |> take identity Name (.name >> Just) (Maybe.withDefault "" >> Form.set fields.name)
        |> take identity Description (.description >> Just) (Maybe.withDefault "" >> Form.set fields.description)
        |> take (personOf theirs) Lead .lead (Form.set fields.lead)
        |> take (visibilityName l) Visibility .visibility (Form.set fields.visibility)
