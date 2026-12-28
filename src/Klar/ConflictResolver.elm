module Klar.ConflictResolver exposing
    ( view
    , Field, field, fieldWith
    , State, init, Msg, update, resolved, resolvedValue, reset
    , Attribute, onApply, saving, onRetry, showUnchangedFields, settings
    )

{-| A three-way field merge that makes concurrent edits explicit and requires
a decision for every conflicting value before the result can be applied.

Use when: saving a record failed because someone else edited the same version.
Do not use when: a person only needs to inspect changes; use `Klar.Diff` or `Klar.Compare`.
Quick path: `field` (or `fieldWith`), `init`, `update`, `view`, `resolved`

    import Klar.ConflictResolver as ConflictResolver
    import Klar.Locale exposing (Locale)
    import Klar.Money as Money exposing (Money)

    -- model: { conflict : ConflictResolver.State } -- ConflictResolver.init "order-conflict"
    -- update:
    ConflictMsg inner ->
        let
            ( conflict, cmd ) =
                ConflictResolver.update inner model.conflict
        in
        ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd )

    -- view:
    ConflictResolver.view ConflictMsg [ ConflictResolver.onApply ApplyMergedFields ]
        { label = "Resolve order changes", ids = fieldIds, fields = model.conflictingFields }
        model.conflict

`field` receives the common base, your edit and their latest edit. Equal edits
agree automatically. If only one side changed from the base, that change is kept.
When both changed differently, neither wins until the person chooses. Values are
compared exactly, including spaces; `Nothing` and `Just ""` are distinct.

`field` compares text (`Maybe String`). A field of any other type (a `Select`
choice, a time, a `Money`, a switch's `Bool`, a number, a `Date`) is built with
`fieldWith`, which compares the values with `==` and shows them through your own
function. Its value is read back with `resolvedValue` from the same versions, so
nothing is parsed from text. For a `fieldWith` field the `Maybe String` that
`resolved` and `onApply` give is only the shown text: never parse it. Build each
field's versions in one function of the model, used both for the field list and
when reading back, and read every typed field on apply:

    priceVersions : Model -> { base : Maybe Money, yours : Maybe Money, theirs : Maybe Money }
    priceVersions page =
        { base = page.loaded.price, yours = Form.get formFields.price page.form, theirs = page.latest.price }

    cooledVersions : Model -> { base : Maybe Bool, yours : Maybe Bool, theirs : Maybe Bool }
    cooledVersions page =
        { base = Just page.loaded.cooled, yours = Just (Form.get formFields.cooled page.form), theirs = Just page.latest.cooled }

    conflictFields : Locale -> Model -> List (ConflictResolver.Field OrderField)
    conflictFields locale page =
        [ ConflictResolver.field Note "Dispatch note" (noteVersions page)
        , ConflictResolver.fieldWith (Money.toString locale) Price "Price" (priceVersions page)
        , ConflictResolver.fieldWith yesNo Cooled "Cooled" (cooledVersions page)
        ]

    -- update, after the apply click (the payload's text is not used). The merge starts from
    -- their record: `loadInto` puts a record into every field of the form and ends in
    -- `Form.markClean`, so only what differs from the server counts as unsaved
    ApplyMergedFields _ ->
        let
            locale =
                Settings.locale model.settings

            take toText id versions set form =
                case ConflictResolver.resolvedValue fieldIds toText id versions model.conflict of
                    Just winner ->
                        -- Just (Just value), or Just Nothing: the winning version is absent
                        set winner form

                    Nothing ->
                        -- unresolved, or the versions changed since the choice
                        form
        in
        ( { model
            | loaded = model.latest -- the next save sends their version
            , conflict = ConflictResolver.reset model.conflict
            , form =
                loadInto model.form model.latest
                    |> take identity Note (noteVersions model) (Maybe.withDefault "" >> Form.set formFields.note)
                    |> take (Money.toString locale) Price (priceVersions model) (Form.set formFields.price)
                    -- absent (Nothing) cannot happen here: every version is Just
                    |> take yesNo Cooled (cooledVersions model) (Maybe.withDefault False >> Form.set formFields.cooled)
          }
          -- the resolver goes away with the button that was pressed
        , Cmd.map FormMsg (Form.focus formFields.note)
        )

For a whole edit form with a 409, see recipe 2 in `website/RECIPES.md` (the 409
path alone, without the full form, is recipe 14).

Decisions remember all three versions they were made against. If refreshed data
changes any version, the decision no longer resolves that field. Reset the state
when beginning a different record, even when it has the same field ids. Applying
is disabled during refresh, with stale data, while saving, and until every field
is resolved. The application saves the result with its server revision token;
the component performs no writes. A failed save belongs beside this component
as an `Alert` or a form error. Unique field ids are required.

Only the fields that differ are shown: a field whose base, yours and theirs are
all equal is left out of the view. Hidden fields are not counted among the fields
shown; the status says how many were left out, and says when no field differs.
Hidden fields still belong to the merge: `resolved` and `onApply` return every
field in input order, the unchanged ones with their common value. Hidden fields
hold no controls. A field that becomes unchanged on a refresh leaves the view; the
root (the `init` id) is the focus target to return to. `showUnchangedFields` lists
every field.


## Repeating rows

A `Field` is one exact value; the resolver does not merge lists of rows
(contacts, order lines, addresses). It never matches, reorders or merges rows
itself. Two sound ways to resolve them with this API:

  - **The group as one field.** Give the rows one field whose value is a stable,
    canonical summary (the same rows give the same text, for example one line per
    row in a fixed order). On apply, compare the resolved summary with each side's
    summary and take that side's rows (yours: the draft's rows, theirs: the latest
    rows); never parse the summary.
    Use this when rows have no stable ids or their order matters.
  - **One field per row**, when rows have stable ids: an id such as
    `"contact-" ++ rowId`, the row's summary as the value and `Nothing` where the
    row does not exist in that version. When one side adds or removes a row, the
    addition or the removal is kept automatically; only rows both sides changed
    need a choice. The
    application rebuilds the list from the resolved values in its own order.

**A `Klar.Form` with rows after a 409.** Use one `fieldWith` per stored row, its
value the row's own record (compared with `==`, so nothing is parsed back) and
its id built from the row's stored id (not its position, which differs between
the versions). The stored id is a field of the row the view does not draw (see
`Spec.rows` in `Klar.Form.Spec`); rows the draft added have no id yet and are
kept as they are. The other fields of the form are `field` or `fieldWith` as
above. The draft is read with `Form.get`, so a draft with problems still compares.
Here a `Site` is `{ id : Maybe String, street : String, postalCode : String }`, and
`model.loaded.sites` and `model.latest.sites` are the stored rows (all with an id):


    draftSites : Model -> List Site
    draftSites model =
        Form.rowFields fields.addresses model.form
            |> List.map
                (\row ->
                    { id = storedId (Form.get row.id model.form)
                    , street = Form.get row.street model.form
                    , postalCode = Form.get row.postalCode model.form
                    }
                )

    storedId : String -> Maybe String
    storedId text =
        if text == "" then
            Nothing

        else
            Just text

    storedIds : Model -> List String
    storedIds model =
        (model.latest.sites ++ draftSites model ++ model.loaded.sites)
            |> List.filterMap .id
            |> List.foldl
                (\id seen ->
                    if List.member id seen then
                        seen

                    else
                        seen ++ [ id ]
                )
                []

    siteVersions : Model -> String -> { base : Maybe Site, yours : Maybe Site, theirs : Maybe Site }
    siteVersions model id =
        let
            find =
                List.filter (\s -> s.id == Just id) >> List.head
        in
        { base = find model.loaded.sites, yours = find (draftSites model), theirs = find model.latest.sites }

    siteText : Site -> String
    siteText s =
        s.street ++ ", " ++ s.postalCode

    siteFields : Model -> List (ConflictResolver.Field String)
    siteFields model =
        storedIds model
            |> List.map (\id -> ConflictResolver.fieldWith siteText ("addresses." ++ id) "Address" (siteVersions model id))

    -- on apply, from `loadInto model.form model.latest` too (ids = Ids.string; apply is enabled only when every row is resolved):
    -- the winning row, or none where the winning side removed it
    mergedSites : Model -> List Site
    mergedSites model =
        List.filterMap
            (\id ->
                ConflictResolver.resolvedValue Ids.string siteText ("addresses." ++ id) (siteVersions model id) model.conflict
                    |> Maybe.withDefault Nothing
            )
            (storedIds model)
            ++ List.filter (\s -> s.id == Nothing) (draftSites model)

    -- then: Form.fillRows fields.addresses fillSite (mergedSites model) model.form

A change to one part of a row is still the whole row here (both sides edited the
same address: one choice). For a choice per part, give each part its own
`fieldWith` (`"addresses." ++ id ++ ".street"`) and rebuild the row from the
parts, deciding yourself what a row removed on one side and edited on the other
becomes. Anything finer (reordering) is resolved in the application before the
remaining fields reach the resolver.

@docs view


# Fields

@docs Field, field, fieldWith


# State

@docs State, init, Msg, update, resolved, resolvedValue, reset


# Attributes

@docs Attribute, onApply, saving, onRetry, showUnchangedFields, settings

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Klar.Button as Button
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Collection as Collection
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)


type alias Versions =
    { base : Maybe String, yours : Maybe String, theirs : Maybe String }


{-| How the three versions relate, worked out once with `==` on the values the
field was built from (text for `field`, the application's own type for
`fieldWith`). `auto` is the side that wins without a choice.
-}
type alias Agreement =
    { auto : Maybe Side, unchanged : Bool }


{-| One field with an application id, a label, the three versions as the text
people see, and how the versions compare. Build it with `field` (text values) or
`fieldWith` (values of any type, shown as text).
-}
type Field id
    = Field id String Versions Agreement


{-| Creates a three-way comparison of text. `Nothing` means absent, `Just ""` means empty.
-}
field : id -> String -> { base : Maybe String, yours : Maybe String, theirs : Maybe String } -> Field id
field id label versions =
    Field id label versions (agreement versions)


{-| Creates a three-way comparison of values of the application's own type (a
`Select` choice, a time, a `Money`, a `Bool`, a `Date`), so nothing is turned
into text and parsed back. The function shows a value to people (format it in
the language of your `Settings`; `Nothing` is shown as "Not provided"). The
versions are compared with `==`, never by their text, so values must not hold
functions or JSON values (`Json.Encode.Value`, which `==` cannot compare either).

The text must not lose detail (round an amount, drop the time of a date): a
choice is tied to the shown text of the three versions, so two values with the
same text look alike to the person, and a choice survives a refresh that changes
a value but not its text. For the same reason a choice is asked again after a
language switch changes the text.

The `Maybe String` of this field in `resolved` and `onApply` is the shown text,
never to be parsed; read the typed value with `resolvedValue` (the module
documentation shows the wiring for several typed fields):

    ConflictResolver.fieldWith (Money.toString locale) Price "Price" (priceVersions model)

-}
fieldWith : (value -> String) -> id -> String -> { base : Maybe value, yours : Maybe value, theirs : Maybe value } -> Field id
fieldWith toText id label versions =
    Field id label (texts toText versions) (agreement versions)


texts : (value -> String) -> { base : Maybe value, yours : Maybe value, theirs : Maybe value } -> Versions
texts toText versions =
    { base = Maybe.map toText versions.base, yours = Maybe.map toText versions.yours, theirs = Maybe.map toText versions.theirs }


agreement : { base : a, yours : a, theirs : a } -> Agreement
agreement versions =
    { auto =
        if versions.yours == versions.theirs then
            Just Yours

        else if versions.yours == versions.base then
            Just Theirs

        else if versions.theirs == versions.base then
            Just Yours

        else
            Nothing
    , unchanged = versions.base == versions.yours && versions.yours == versions.theirs
    }


type Side
    = Yours
    | Theirs


{-| Decisions tied to the exact versions reviewed; contains no functions.
-}
type State
    = State { id : String, decisions : Dict String ( Versions, Side ) }


{-| Creates an empty resolver. The string is a DOM id unique on the page.
-}
init : String -> State
init id =
    State { id = id, decisions = Dict.empty }


{-| Internal choice messages, handled by `update`.
-}
type Msg
    = Choose String Versions Side
    | ChooseAll (List ( String, Versions )) Side


{-| Records an individual or explicit bulk choice. No commands are needed.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    let
        save pairs side =
            State { state | decisions = List.foldl (\( key, versions ) acc -> Dict.insert key ( versions, side ) acc) state.decisions pairs }
    in
    ( case msg of
        Choose key versions side ->
            save [ ( key, versions ) ] side

        ChooseAll pairs side ->
            save pairs side
    , Cmd.none
    )


{-| Clears all choices, keeping the DOM id. Use when starting a different record.
-}
reset : State -> State
reset (State state) =
    State { state | decisions = Dict.empty }


pickSide : { a | yours : v, theirs : v } -> Side -> v
pickSide versions side =
    case side of
        Yours ->
            versions.yours

        Theirs ->
            versions.theirs


{-| The side that resolves the field: the automatic one, or a choice made
against exactly these versions.
-}
sideOf : String -> Versions -> Agreement -> State -> Maybe Side
sideOf key versions agreed state =
    case agreed.auto of
        Just side ->
            Just side

        Nothing ->
            decision key versions state


decision : String -> Versions -> State -> Maybe Side
decision key versions (State state) =
    Dict.get key state.decisions
        |> Maybe.andThen
            (\( reviewed, side ) ->
                if reviewed == versions then
                    Just side

                else
                    Nothing
            )


value : String -> Versions -> Agreement -> State -> Maybe (Maybe String)
value key versions agreed state =
    sideOf key versions agreed state |> Maybe.map (pickSide versions)


{-| Returns all field ids and resolved values in input order, or every unresolved
id. Choices against old versions are rejected. This pure function does not inspect
remote freshness; save only from current, authoritative server data. For a
`fieldWith` field the value is only its shown text, never to be parsed: read the
typed value with `resolvedValue`.
-}
resolved : Ids id -> List (Field id) -> State -> Result (List id) (List ( id, Maybe String ))
resolved ids fields state =
    let
        results =
            List.map (\(Field id _ versions agreed) -> ( id, value (Ids.toKey ids id) versions agreed state )) fields

        missing =
            List.filterMap
                (\( id, result ) ->
                    if result == Nothing then
                        Just id

                    else
                        Nothing
                )
                results
    in
    if List.isEmpty missing then
        Ok (List.filterMap (\( id, result ) -> Maybe.map (Tuple.pair id) result) results)

    else
        Err missing


{-| The resolved value of one field, in its own type. Takes what `fieldWith`
took (the display function, the field id and the three versions; for a `field`
of text, `identity`) and merges those versions again: `Just` the winning version
(`Just Nothing` when the winner is absent), `Nothing` while the field is
unresolved. A choice counts only for the same id and the same shown text it was
made against, so a wrong id, other versions or another display function give
`Nothing` rather than a wrong value. Like `resolved`, it does not look at remote
freshness.

    ConflictResolver.resolvedValue fieldIds yesNo Cooled (cooledVersions model) model.conflict
    -- Just (Just True): the field resolves to "cooled"

-}
resolvedValue : Ids id -> (value -> String) -> id -> { base : Maybe value, yours : Maybe value, theirs : Maybe value } -> State -> Maybe (Maybe value)
resolvedValue ids toText id versions state =
    sideOf (Ids.toKey ids id) (texts toText versions) (agreement versions) state |> Maybe.map (pickSide versions)


{-| Optional resolver behaviour. By default there is no apply action.
-}
type Attribute id msg
    = Attribute (Config id msg -> Config id msg)


type alias Config id msg =
    { onApply : Maybe (List ( id, Maybe String ) -> msg), saving : Bool, onRetry : Maybe msg, showUnchangedFields : Bool, locale : Locale, settings : Settings }


{-| Adds an apply button. Receives the complete resolved field list only after
an explicit click. Disabled for stale, refreshing, empty or unresolved data. For a
`fieldWith` field the value is only its shown text, never to be parsed: on this
message read each typed value with `resolvedValue` (see the module documentation).
-}
onApply : (List ( id, Maybe String ) -> msg) -> Attribute id msg
onApply toMsg =
    Attribute (\c -> { c | onApply = Just toMsg })


{-| Disables choices and shows the apply button busy while a save is pending.
Defaults to `False`.
-}
saving : Bool -> Attribute id msg
saving value_ =
    Attribute (\c -> { c | saving = value_ })


{-| Retry for initial failures and failed refreshes. Absent by default.
-}
onRetry : msg -> Attribute id msg
onRetry msg =
    Attribute (\c -> { c | onRetry = Just msg })


{-| Lists every field, also those equal in all three versions. By default only the
fields that differ are shown; unchanged fields are merged with their common value
either way.
-}
showUnchangedFields : Attribute id msg
showUnchangedFields =
    Attribute (\c -> { c | showUnchangedFields = True })


{-| The language of the built-in text (`Settings.withLocale`; English without it) and the
formatting of retained-data timestamps. Defaults to `Settings.default`.
-}
settings : Settings -> Attribute id msg
settings value_ =
    Attribute (\c -> { c | settings = value_, locale = Settings.locale value_ })


{-| The three versions and per-field choices, for the fields that differ (all
fields with `showUnchangedFields`). Radio groups are named by the
resolver id and field id; two resolvers on a page must have distinct `init` ids.

`label` is the accessible name of the region and is not shown: give the panel a heading,
such as a `Card.title`. The root (the `init` id) can take focus, for a retry handler and
for the moment the resolver appears: after a 409 focus is still on Save, which may be far
from it, so send `Klar.focus "order-conflict" NoOp` in the branch that shows it.

"Use all yours" and "Use all theirs" answer the fields that need a choice, the ones both
sides changed. A field only one side changed keeps that change whichever is pressed, so
after "Use all theirs" an edit of yours that nobody else touched is still in the result.

-}
view : (Msg -> msg) -> List (Attribute id msg) -> { label : String, ids : Ids id, fields : Remote (List (Field id)) } -> State -> Html msg
view toMsg attributes data state =
    let
        (State local) =
            state

        c =
            List.foldl (\(Attribute change) acc -> change acc)
                { onApply = Nothing, saving = False, onRetry = Nothing, showUnchangedFields = False, locale = Locale.default, settings = Settings.default }
                attributes

        pick en nb =
            Locale.pick c.locale { en = en, nb = nb }

        yours =
            pick "Yours" "Din"

        theirs =
            pick "Theirs" "Deres"

        show maybeText =
            Html.div [ Internal.cls [ "klar-conflict-resolver__value" ] ]
                [ case maybeText of
                    Nothing ->
                        Html.em [] [ Html.text (pick "Not provided" "Ikke oppgitt") ]

                    Just "" ->
                        Html.em [] [ Html.text (pick "Empty text" "Tom tekst") ]

                    Just text ->
                        Html.text text
                ]

        render fields =
            let
                outcome =
                    resolved data.ids fields state

                remaining =
                    case outcome of
                        Ok _ ->
                            0

                        Err missing ->
                            List.length missing

                conflicts =
                    List.filterMap
                        (\(Field id _ versions agreed) ->
                            if agreed.auto == Nothing then
                                Just ( Ids.toKey data.ids id, versions )

                            else
                                Nothing
                        )
                        fields

                shown =
                    if c.showUnchangedFields then
                        fields

                    else
                        List.filter (\(Field _ _ _ agreed) -> not agreed.unchanged) fields

                hidden =
                    List.length fields - List.length shown

                safe =
                    not (Remote.isRefreshing data.fields) && not (Remote.isStale data.fields)

                row (Field id label versions agreed) =
                    let
                        key =
                            Ids.toKey data.ids id

                        auto =
                            agreed.auto

                        chosen =
                            decision key versions state

                        choice side title content =
                            Html.label [ Internal.classes [ ( "klar-conflict-resolver__choice", True ), ( "klar-conflict-resolver__choice--selected", chosen == Just side ) ] ]
                                [ Html.span [ Internal.cls [ "klar-workbench__check" ] ]
                                    [ Html.input [ Attr.type_ "radio", Attr.name (local.id ++ "-field-" ++ Internal.percentEncode key), Attr.checked (chosen == Just side), Attr.disabled c.saving, Events.onCheck (\_ -> toMsg (Choose key versions side)) ] []
                                    , Html.strong [] [ Html.text title ]
                                    ]
                                , show content
                                ]
                    in
                    ( key
                    , Html.fieldset [ Internal.cls [ "klar-conflict-resolver__field" ], Attr.disabled c.saving ]
                        [ Html.legend [] [ Html.text label ]
                        , Html.div [ Internal.cls [ "klar-conflict-resolver__versions" ] ]
                            [ Html.div [ Internal.cls [ "klar-conflict-resolver__base" ] ] [ Html.strong [] [ Html.text (pick "Common base" "Felles utgangspunkt") ], show versions.base ]
                            , if auto == Nothing then
                                choice Yours yours versions.yours

                              else
                                Html.div [ Internal.cls [ "klar-conflict-resolver__base" ] ] [ Html.strong [] [ Html.text yours ], show versions.yours ]
                            , if auto == Nothing then
                                choice Theirs theirs versions.theirs

                              else
                                Html.div [ Internal.cls [ "klar-conflict-resolver__base" ] ] [ Html.strong [] [ Html.text theirs ], show versions.theirs ]
                            ]
                        , case value key versions agreed state of
                            Just merged ->
                                Html.div [ Internal.cls [ "klar-conflict-resolver__result" ] ]
                                    [ Html.strong []
                                        [ Html.text
                                            (if auto /= Nothing then
                                                pick "Automatic result" "Automatisk resultat"

                                             else
                                                pick "Chosen result" "Valgt resultat"
                                            )
                                        ]
                                    , show merged
                                    ]

                            Nothing ->
                                Html.p [ Internal.cls [ "klar-conflict-resolver__pending" ] ] [ Html.text (pick "Choose a version to resolve this field" "Velg en versjon for å løse dette feltet") ]
                        ]
                    )
            in
            Html.div []
                [ Html.div [ Internal.cls [ "klar-workbench__bar" ] ]
                    [ Html.span [ Attr.attribute "role" "status" ]
                        [ Html.text
                            (if List.isEmpty shown then
                                pick "No differences: every field is the same in all three versions." "Ingen forskjeller: alle feltene er like i alle tre versjonene."

                             else
                                Format.int c.locale remaining
                                    ++ " "
                                    ++ Format.plural c.locale remaining { one = pick "unresolved of" "uløst av", other = pick "unresolved of" "uløste av" }
                                    ++ " "
                                    ++ Format.int c.locale (List.length shown)
                                    ++ (if hidden > 0 then
                                            ", "
                                                ++ Format.int c.locale hidden
                                                ++ " "
                                                ++ Format.plural c.locale hidden { one = pick "unchanged field hidden" "uendret felt skjult", other = pick "unchanged fields hidden" "uendrede felt skjult" }

                                        else
                                            ""
                                       )
                            )
                        ]
                    , if List.isEmpty conflicts then
                        Html.text ""

                      else
                        Html.div [ Internal.cls [ "klar-workbench__actions" ] ]
                            [ Button.view [ Button.small, Button.disabled c.saving, Button.onClick (toMsg (ChooseAll conflicts Yours)) ] (pick "Use all yours" "Bruk alle dine")
                            , Button.view [ Button.small, Button.disabled c.saving, Button.onClick (toMsg (ChooseAll conflicts Theirs)) ] (pick "Use all theirs" "Bruk alle deres")
                            ]
                    ]
                , if List.isEmpty shown then
                    -- "No differences" is said by the status above.
                    Html.text ""

                  else
                    Keyed.node "div" [ Internal.cls [ "klar-conflict-resolver__fields" ] ] (List.map row shown)
                , case c.onApply of
                    Just apply ->
                        Html.div [ Internal.cls [ "klar-workbench__bar" ] ]
                            [ case outcome of
                                Ok merged ->
                                    Button.view [ Button.primary, Button.loading c.saving, Button.disabled (not safe || c.saving), Button.onClick (apply merged) ] (pick "Apply resolved values" "Bruk løste verdier")

                                Err _ ->
                                    Button.view [ Button.primary, Button.disabled True ] (pick "Apply resolved values" "Bruk løste verdier")
                            , if safe then
                                Html.text ""

                              else
                                Html.span [] [ Html.text (pick "Refresh successfully before applying" "Oppdater uten feil før du bruker resultatet") ]
                            ]

                    Nothing ->
                        Html.text ""
                ]
    in
    Html.section [ Attr.id local.id, Attr.tabindex -1, Attr.attribute "aria-label" data.label, Internal.cls [ "klar-conflict-resolver" ] ]
        (Collection.view { locale = c.locale, settings = c.settings, onRetry = c.onRetry, onLoadMore = Nothing } (pick "No fields to resolve" "Ingen felt å løse") data.fields render)
