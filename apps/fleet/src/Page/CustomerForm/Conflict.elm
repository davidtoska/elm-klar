module Page.CustomerForm.Conflict exposing (conflictFields, draftValues, ids, merge)

{-| The three-way comparison of the customer form after a 409 (plan F21): the facts of the
customer the form was loaded from (base), of the draft (yours) and of the customer as it is now
(theirs). The scalar fields are `fieldWith` on their own text; each stored site address is one
`fieldWith` keyed by its stored id, its value the address row itself (compared with `==`), as the
`Klar.ConflictResolver` recipe "A Klar.Form with rows after a 409" says. `merge` writes every
resolved value back with `Form.set` and `Form.fillRows`.
-}

import Api.Customers exposing (Detail)
import Copy.Customers as Words
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Page.CustomerForm.Declaration as Declaration exposing (SiteValues, Values, fields)


type alias Versions a =
    { base : Maybe a, yours : Maybe a, theirs : Maybe a }


type alias Scalar =
    { key : String
    , label : String
    , read : Values -> String
    , show : Locale -> String -> String
    , write : String -> Form.State () -> Form.State ()
    }


ids : Ids String
ids =
    Ids.string


plain : Locale -> String -> String
plain _ text =
    text


scalars : List Scalar
scalars =
    [ Scalar "name" "name" .name plain (Form.set fields.name)
    , Scalar "orgNo" "orgNo" (.orgNo >> Maybe.withDefault "") plain (\t -> Form.set fields.orgNo (blank t))
    , Scalar "segment" "segment" .segment Words.segmentName (\t -> Form.set fields.segment (Just t))
    , Scalar "serviceClass" "serviceClass" .serviceClass Words.word (\t -> Form.set fields.serviceClass (Just t))
    , Scalar "contact" "contact" (.contact >> Maybe.withDefault "") plain (Form.set fields.contact)
    , Scalar "phone" "phone" (.phone >> Maybe.withDefault "") plain (Form.set fields.phone)
    , Scalar "email" "email" (.email >> Maybe.withDefault "") plain (Form.set fields.email)
    , Scalar "invoiceRef" "invoiceRef" (.invoiceRef >> Maybe.withDefault "") plain (Form.set fields.invoiceRef)
    , Scalar "note" "note" (.note >> Maybe.withDefault "") plain (Form.set fields.note)
    ]


blank : String -> Maybe String
blank text =
    if text == "" then
        Nothing

    else
        Just text


{-| The draft as values, read with `Form.get` so that a draft with problems still compares.
-}
draftValues : Form.State () -> Values
draftValues state =
    let
        get field =
            Form.get field state

        site row =
            { rowId = blank (get row.rowId)
            , label = Just (get row.label)
            , street = get row.street
            , postalCode = get row.postalCode |> Maybe.withDefault ""
            , depot = get row.depot |> Maybe.withDefault 0
            , accessNote = Just (get row.accessNote)
            }
    in
    { name = get fields.name
    , orgNo = get fields.orgNo
    , segment = get fields.segment |> Maybe.withDefault ""
    , serviceClass = get fields.serviceClass |> Maybe.withDefault ""
    , contact = Just (get fields.contact)
    , phone = Just (get fields.phone)
    , email = Just (get fields.email)
    , invoiceRef = Just (get fields.invoiceRef)
    , note = Just (get fields.note)
    , addresses = List.map site (Form.rowFields fields.addresses state)
    }


scalarVersions : Scalar -> Detail -> Values -> Detail -> Versions String
scalarVersions scalar loaded draft latest =
    { base = Just (scalar.read (Declaration.valuesOf loaded))
    , yours = Just (scalar.read draft)
    , theirs = Just (scalar.read (Declaration.valuesOf latest))
    }


storedIds : Detail -> Values -> Detail -> List String
storedIds loaded draft latest =
    (List.map (.id >> String.fromInt) latest.sites ++ List.filterMap .rowId draft.addresses ++ List.map (.id >> String.fromInt) loaded.sites)
        |> List.foldl
            (\id seen ->
                if List.member id seen then
                    seen

                else
                    seen ++ [ id ]
            )
            []


siteVersions : Detail -> Values -> Detail -> String -> Versions SiteValues
siteVersions loaded draft latest id =
    let
        find =
            List.filter (\s -> s.rowId == Just id) >> List.head
    in
    { base = find (Declaration.valuesOf loaded).addresses
    , yours = find draft.addresses
    , theirs = find (Declaration.valuesOf latest).addresses
    }


siteText : Locale -> SiteValues -> String
siteText locale s =
    String.join ", "
        (List.filter (\t -> t /= "")
            [ s.street ++ " " ++ s.postalCode
            , Maybe.withDefault "" s.label
            , Words.word locale "depot" ++ " " ++ String.fromInt s.depot
            , Maybe.withDefault "" s.accessNote
            ]
        )


{-| One field per scalar and one per stored address row; the fields all three versions agree on
are not shown by the resolver.
-}
conflictFields : Locale -> Detail -> Form.State () -> Detail -> List (ConflictResolver.Field String)
conflictFields locale loaded state latest =
    let
        draft =
            draftValues state
    in
    List.map (\scalar -> ConflictResolver.fieldWith (scalar.show locale) scalar.key (Words.word locale scalar.label) (scalarVersions scalar loaded draft latest)) scalars
        ++ List.map
            (\id -> ConflictResolver.fieldWith (siteText locale) ("addresses." ++ id) (Words.word locale "address") (siteVersions loaded draft latest id))
            (storedIds loaded draft latest)


{-| Write every resolved value into the form: the winning scalar, and the winning address rows
(the draft's own order first, then the rows the draft did not hold, then the draft's new rows
stay where they are). Nothing is written for a field that is not resolved.
-}
merge : Locale -> Detail -> Detail -> ConflictResolver.State -> Form.State () -> Form.State ()
merge locale loaded latest conflict state =
    let
        draft =
            draftValues state

        take scalar form =
            case ConflictResolver.resolvedValue ids (scalar.show locale) scalar.key (scalarVersions scalar loaded draft latest) conflict of
                Just (Just chosen) ->
                    scalar.write chosen form

                _ ->
                    form

        winner id =
            ConflictResolver.resolvedValue ids (siteText locale) ("addresses." ++ id) (siteVersions loaded draft latest id) conflict
                |> Maybe.andThen identity

        inDraft =
            List.filterMap .rowId draft.addresses

        ordered =
            List.concatMap
                (\s ->
                    case s.rowId of
                        Just id ->
                            Maybe.map List.singleton (winner id) |> Maybe.withDefault []

                        Nothing ->
                            [ s ]
                )
                draft.addresses
                ++ List.filterMap (\id -> winner id) (List.filter (\id -> not (List.member id inDraft)) (storedIds loaded draft latest))
    in
    List.foldl take state scalars
        |> Form.fillRows fields.addresses Declaration.fillSite ordered
