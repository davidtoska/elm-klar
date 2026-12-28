module Klar.RuleBuilder exposing
    ( view
    , State, init, Msg, update
    , rule, setRule, clear
    , showIssues, hideIssues, issues, focusId, focusNode, focusIssue
    , Attribute, fields, settings, maxDepth, noNegation, ariaLabel, emptyText
    , label, hint, error, errorMaybe, required, optionalText
    , matchCount, totalCount, onRetry
    , json, importJson, actions
    )

{-| A visual editor for rules: groups of conditions that the user builds,
rearranges and reads as a sentence, drawn with thin gray connector lines.

Use when: users need the full power of nested "all of" and "any of" groups of conditions.
Do not use when: a row of filter chips above a table is enough (use `Klar.FilterBar`).
Quick path: `init`, `update`, `view`, `rule`

It edits a [Klar.Rule](Klar-Rule) `Rule` and never sees your rows: the
application runs the rule with `Rule.matches` and passes the number of matching
rows with `matchCount`, as a [Klar.Remote](Klar-Remote). Use it when users need the full power of nested "all
of" and "any of" groups. For a row of filter chips above a table,
[Klar.FilterBar](Klar-FilterBar) is the lighter choice; both work on the same
`Rule`.

    import Klar.Remote as Remote
    import Klar.Rule as Rule
    import Klar.RuleBuilder as RuleBuilder

    -- model
    { rules : RuleBuilder.State } -- RuleBuilder.init "order-rules"

    -- update
    RulesMsg m ->
        let
            ( rules, cmd ) =
                RuleBuilder.update m model.rules
        in
        ( { model | rules = rules }, Cmd.map RulesMsg cmd )
        -- compare RuleBuilder.rule rules with RuleBuilder.rule model.rules
        -- to react to a change (save the rule, count the matches ...)

    -- view
    RuleBuilder.view RulesMsg
        [ RuleBuilder.fields orderFields
        , RuleBuilder.matchCount (Remote.Loaded (List.length matching))
        , RuleBuilder.settings model.settings
        , RuleBuilder.json
        ]
        model.rules

    -- the orders that match the rule (today : Date, from Settings.today model.settings)
    matching =
        List.filter (Rule.matches today orderFields (RuleBuilder.rule model.rules)) model.orders

`orderFields` is a `List (Rule.Field Order)` made with `Rule.textField` and
friends. A count that takes time (a server, a large data set) is the `Remote` it
is: `Loading` shows "Counting ...", `Remote.refresh` keeps the old count, dimmed,
while the new one is on its way, and a failed count offers `onRetry`.

**The outcome is yours.** A rule is only the condition: what happens when it
matches (a discount, a tag, a route) is neither in `Rule` nor in the builder. In a
form, declare the pair as a row: `Spec.conditions` and the outcome's own field in
one sub-form, `Spec.rows` around it, and the form adds, removes, saves and checks
the pairs (see [`Klar.Form`](Klar-Form)). Outside a form, keep one record per rule,
with a key that stays with it when others are removed, give each builder an id
made from that key, and ask each rule about the row:

    import Klar.Date exposing (Date)
    import Klar.Rule as Rule
    import Klar.RuleBuilder as RuleBuilder

    type alias Order =
        { category : String, quantity : Int }

    type alias PriceRule =
        { key : Int
        , when : RuleBuilder.State -- RuleBuilder.init ("price-rule-" ++ String.fromInt key)
        , discountPercent : Float
        }

    orderFields : List (Rule.Field Order)
    orderFields =
        [ Rule.textField "category" "Category" .category
        , Rule.numberField "quantity" "Quantity" (.quantity >> toFloat >> Just)
        ]

    discountFor : Date -> List PriceRule -> Order -> Float
    discountFor today priceRules order =
        priceRules
            |> List.filter (\priceRule -> Rule.matches today orderFields (RuleBuilder.rule priceRule.when) order)
            |> List.map .discountPercent
            |> List.maximum
            |> Maybe.withDefault 0

Draw the discount next to `RuleBuilder.view` in the same card; the message of each
builder carries the key of its rule. Focus the first unfinished builder with
`focusIssue`. Rules kept outside a `Klar.Form` report their problems into it with
`Form.outside`.

**Editors**: the field picker is a searchable [Klar.Select](Klar-Select),
grouped by the heading given with `Rule.inGroup`; the operators come from
`Rule.fieldOperators` (the field's `Rule.withOperators`, or every operator that
fits its kind). The value editor follows the field and the operator: a
text input, a number input (read by `Rule.parseNumber`: a decimal comma or
point and separators between the thousands, `10.000` refused as unclear with a
text that says how to write it, two inputs for "between"), a
[Klar.DatePicker](Klar-DatePicker) (the operand is stored as ISO `YYYY-MM-DD`),
a whole number of days for "in the last / next N days" and "more than N days
ago / ahead", a select of periods for "is within" (this month, last quarter
...), a [Klar.Select](Klar-Select) for one choice and a
[Klar.MultiSelect](Klar-MultiSelect) for "is any of" and "is none of". Yes or
no fields and "is empty" take no value.

**Issues** (`Rule.validate`, one per node) are shown on the node that has them: a red line
around the control and a short message. A node shows its issues once the user
has tried to fill it in (typed, picked, or left a value field), so a fresh,
empty condition is not red. `showIssues` shows every issue at once, for example
when the user tries to save. `issues` lists them for the application, and
`focusIssue` (or `focusNode` for one node) moves the focus to the control that
needs attention, so that a Save that finds an incomplete rule never leaves the
user looking at a button. `focusId` is the DOM id of that control, for a
`Form.Problem` that points into the builder: nothing is read from the page.

**Keyboard**: every control is reached with `Tab`. The pickers open with
`Enter`, `Space` or `ArrowDown` and search as you type; "All" and "Any" switch
with the arrow keys; the menu of a group (the three dots) moves, duplicates and
removes it. `Enter` in a value field does nothing destructive, and `Delete` or
`Backspace` never removes a condition or a group: they have buttons of their
own, and a removal, a reset or an import can be undone with the "Undo" button
that appears. Groups can be collapsed to a one-line summary.

**State and text**: the state holds the rule and what the user is doing with
it (collapsed groups, open pickers and menus, the JSON and import panels, the
last change that can be undone). The built-in text (buttons, issue messages,
the summary sentence) follows the language of `settings`, which is English by default; the labels
of fields and choices come from the application. An empty rule reads "No conditions yet. Every row is included."
and "All rows"; `emptyText` names what it lets through when it picks something other than rows.

**Ids and names** (for browser tests; `id` is the string given to `init`,
`<node>` a node's id in the `Rule`, `Rule.idOf`; the root group is 0):

    id                         the builder (role group, named by `label` or `ariaLabel`)
    id-clear                   the "Reset" button
    id-undo                    the "Undo" button
    id-n<node>                 a node (role group): a condition is "Condition 2 of 3",
                               a nested group "Group 2: all of the following",
                               the root group (id-n0) "All of the following"

    a condition's controls:
    id-n<node>-field           the field picker (role combobox)
    id-n<node>-op              the operator picker (role combobox)
    id-n<node>-v0              the value control; -v1 is the second value of "between"
    id-n<node>-up, -down, -dup, -remove    the condition's own buttons

    a group's controls:
    id-n<node>-toggle          the collapse button
    id-n<node>-combinator      the "All" / "Any" switch
    id-n<node>-not             the "Not" checkbox (with `noNegation` only on a negated group)
    id-n<node>-menu            the actions menu (move, duplicate, remove the group)
    id-n<node>-add-rule        the "Add condition" button
    id-n<node>-add-group       the "Add group" button

The field, operator and value controls of a condition are named by their role
and the condition's place among its group's children (conditions and groups
counted together, the same number as in "Condition 2 of 3"): "Field, condition
2", "Operator, condition 2", "Value, condition 2" ("From, ..." and "To, ..."
for "between", "Values, ..." for "is any of"). In Norwegian Bokmål the words
are "Felt", "Operator", "Verdi" ("Fra", "Til", "Verdier") and "betingelse":
"Felt, betingelse 2".

The names are unique only within one group: every nested group has its own
"Field, condition 1". A test therefore finds the group first, by its name
("Group 2: all of the following", or the root's "All of the following"), and
then the control inside it. A name follows the condition's place, so it
changes when the condition is moved up or down or a sibling before it is
removed; the ids do not change (they come from the node id). `focusId` gives
the id of the control a node needs next.


# View

@docs view


# State

@docs State, init, Msg, update


# The rule

@docs rule, setRule, clear


# Issues and focus

@docs showIssues, hideIssues, issues, focusId, focusNode, focusIssue


# Attributes

@docs Attribute, fields, settings, maxDepth, noNegation, ariaLabel, emptyText


# In a form

A builder in a form has a visible label, a hint, a required mark and an error
message, like the other fields; `Form.ruleBuilder` sets them from the declaration.
Without a `label` the builder is named by `ariaLabel` alone.

@docs label, hint, error, errorMaybe, required, optionalText


# Match count

@docs matchCount, totalCount, onRetry


# Toolbar

@docs json, importJson, actions

-}

import Dict exposing (Dict)
import File.Download as Download
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote exposing (Remote(..))
import Klar.Rule as Rule exposing (Combinator(..), Condition, Field, FieldKind, Group, Rule(..))
import Klar.RuleBuilder.DomIds exposing (addRuleDomId, anchorDomId, clearDomId, importButtonDomId, importDomId, menuDomId, nodeDomId, undoDomId)
import Klar.RuleBuilder.Editor as Editor
import Klar.RuleBuilder.Support as Support
import Klar.RuleBuilder.Texts exposing (Texts, texts)
import Klar.RuleBuilder.Tree exposing (childrenOf, findNode, indexOf, parentOf, rootGroup)
import Klar.RuleBuilder.Types exposing (Action(..), Config, ImportProblem(..), Inner, Panel(..), Undo, UndoReason(..))
import Klar.RuleBuilder.ViewFooter exposing (viewFooter)
import Klar.RuleBuilder.ViewGroup exposing (viewGroup)
import Klar.Settings as Settings exposing (Settings)
import Set exposing (Set)



-- STATE


{-| The state of one rule builder: the rule and what the user is doing with it
(collapsed groups, open pickers and menus, the JSON and import panels, the
change that can be undone). Make one with `init`, keep it in your model and pass
it to `view` and `update`. Read the rule with `rule`.
-}
type State
    = State Inner


{-| A rule builder with an empty rule, which matches every row. The `String` is
the DOM id of the builder and must be unique on the page; the ids of its inner
controls start with it.

    RuleBuilder.init "order-rules"

-}
init : String -> State
init id =
    State
        { id = id
        , rule = Rule.emptyGroup
        , collapsed = Set.empty
        , touched = Set.empty
        , revealed = False
        , menus = Dict.empty
        , panel = NoPanel
        , importText = ""
        , importProblem = Nothing
        , undo = Nothing
        , controls = Editor.emptyControls id
        }


{-| The rule being built. The root is always a group, with the id 0. Compare it
before and after `update` to find out whether the user changed the rule.
-}
rule : State -> Rule
rule (State s) =
    s.rule


{-| Replaces the rule, for example with a saved one. A rule that is a lone
condition is put in a group, and the nodes are renumbered from 0 if the root
does not have the id 0 or an id occurs twice. An offer to undo is dropped.

When the new rule says the same as the old one (the same conditions and groups,
ids aside), collapsed groups, open pickers and the issues the user has already
seen are kept. Another rule starts fresh: no node of it counts as touched, so
its issues wait until the user works on it (or `showIssues`), and no group is
collapsed.

-}
setRule : Rule -> State -> State
setRule newRule (State s) =
    let
        next =
            normalize newRule
    in
    if Support.same next s.rule then
        State (keepLive { s | rule = next, undo = Nothing })

    else
        State
            (keepLive
                { s
                    | rule = next
                    , undo = Nothing
                    , touched = Set.empty
                    , collapsed = Set.empty
                    , menus = Dict.empty
                    , controls = Editor.resetControls s.controls
                }
            )


{-| Starts over with an empty rule. Unlike the "Reset" button of the toolbar it
does not offer to undo.
-}
clear : State -> State
clear (State s) =
    State (keepLive { s | rule = Rule.emptyGroup, undo = Nothing })


{-| Shows every issue now, also on nodes the user has not touched yet. Call it
when the user tries to save an incomplete rule.
-}
showIssues : State -> State
showIssues (State s) =
    State { s | revealed = True }


{-| Hides the issues again until the user touches a node, for example after a
successful save.
-}
hideIssues : State -> State
hideIssues (State s) =
    State { s | revealed = False, touched = Set.empty }


{-| Every issue the builder can show, for the fields given: `Rule.validate` of
the rule, at most one for each node, in the order of the tree. Each names the
node it belongs to. It is what a form or a save button asks before it lets the
rule through; the language is the one of the messages.

    RuleBuilder.issues Locale.en orderFields model.rules
    -- [ { nodeId = 2, message = "Enter a valid number" } ]

-}
issues : Locale -> List (Field row) -> State -> List Rule.Problem
issues lang fieldList (State s) =
    Rule.validate lang fieldList s.rule


{-| The DOM id of the control that stands for a node when the focus has to go
there: the first control a user fills in on a condition (the field picker when no
field is chosen, then the operator or the first value), the "add condition"
button of a group. Use it as the `field` of a `Form.Problem` that points at the
node, so that the summary of a form moves the focus into the builder. Nothing
needs to be read from the page: the id is made from the id given to `init`.
A node that does not exist leads to the "add condition" button of the whole rule.
-}
focusId : List (Field row) -> State -> Int -> String
focusId fieldList (State s) node =
    case findNode node s.rule of
        Just (ConditionRule condition) ->
            Editor.focusDomId s.id fieldList condition

        Just (GroupRule group) ->
            addRuleDomId s.id group.id

        Nothing ->
            addRuleDomId s.id 0


{-| Moves the focus to a node of the rule (see `focusId`). Map the command with
the constructor you wrap the builder's messages in.

    RuleBuilder.focusNode orderFields model.rules 2 |> Cmd.map RulesMsg

Nothing happens while the builder is not on screen.

-}
focusNode : List (Field row) -> State -> Int -> Cmd Msg
focusNode fieldList state node =
    Internal.focus (focusId fieldList state node) (Msg NoOp)


{-| Moves the focus to the first node that has an issue (see `issues`), or to
the "add condition" button of the whole rule when there is none, for example
when the user presses Save on an empty rule. Use it with `showIssues`:

    ( RuleBuilder.showIssues rules, RuleBuilder.focusIssue orderFields rules |> Cmd.map RulesMsg )

-}
focusIssue : List (Field row) -> State -> Cmd Msg
focusIssue fieldList state =
    case issues Locale.default fieldList state of
        first :: _ ->
            focusNode fieldList state first.nodeId

        [] ->
            focusNode fieldList state 0


normalize : Rule -> Rule
normalize =
    Support.normalize


allIds : Rule -> List Int
allIds node =
    case node of
        ConditionRule condition ->
            [ condition.id ]

        GroupRule group ->
            group.id :: List.concatMap allIds group.children


{-| Forget UI state that belongs to nodes that are gone.
-}
keepLive : Inner -> Inner
keepLive s =
    let
        live =
            Support.nodeIds s.rule

        isLive id =
            Set.member id live
    in
    { s
        | collapsed = Set.filter isLive s.collapsed
        , touched = Set.filter isLive s.touched
        , menus = Dict.filter (\id _ -> isLive id) s.menus
        , controls = Editor.prune live s.controls
    }


{-| A change made by the user. Any change ends the offer to undo the last
removal.
-}
edit : Rule -> Inner -> Inner
edit newRule s =
    if newRule == s.rule then
        s

    else
        keepLive { s | rule = newRule, undo = Nothing }



-- UPDATE


{-| A message from the builder. Wrap it in one of your own messages and pass it
to `update`.
-}
type Msg
    = Msg Action


{-| Applies a message from the builder. The command moves keyboard focus (to a
new condition, to a neighbour after a removal ...), so map it with `Cmd.map`.
Compare `rule` before and after to react to a change.
-}
update : Msg -> State -> ( State, Cmd Msg )
update (Msg action) state =
    step action state
        |> Tuple.mapSecond (Cmd.map Msg)


step : Action -> State -> ( State, Cmd Action )
step action (State s) =
    case action of
        EditorMsg inner ->
            let
                outcome =
                    Editor.update inner s.rule s.controls

                touched =
                    case outcome.touched of
                        Just node ->
                            Set.insert node s.touched

                        Nothing ->
                            s.touched
            in
            ( State (edit outcome.rule { s | controls = outcome.controls, touched = touched })
            , Cmd.map EditorMsg outcome.cmd
            )

        CombinatorPicked id combinator ->
            ( State (edit (Rule.setCombinator id combinator s.rule) s), Cmd.none )

        NegationToggled id focusAfter ->
            ( State (edit (Rule.toggleNegated id s.rule) s)
            , case focusAfter of
                Just target ->
                    Internal.focus target NoOp

                Nothing ->
                    Cmd.none
            )

        CollapseToggled id ->
            ( State
                { s
                    | collapsed =
                        if Set.member id s.collapsed then
                            Set.remove id s.collapsed

                        else
                            Set.insert id s.collapsed
                }
            , Cmd.none
            )

        ConditionAdded groupId first ->
            let
                newId =
                    Rule.nextId s.rule
            in
            ( State (edit (Rule.addCondition (stubs first) groupId s.rule) { s | collapsed = Set.remove groupId s.collapsed })
            , Internal.focus (Editor.fieldDomId s.id newId) NoOp
            )

        GroupAdded parentId first ->
            let
                groupId =
                    Rule.nextId s.rule

                withGroup =
                    Rule.addGroup parentId s.rule

                conditionId =
                    Rule.nextId withGroup
            in
            ( State (edit (Rule.addCondition (stubs first) groupId withGroup) { s | collapsed = Set.remove parentId s.collapsed })
            , Internal.focus (Editor.fieldDomId s.id conditionId) NoOp
            )

        Removed id ->
            remove id s

        Duplicated id ->
            let
                copied =
                    Rule.duplicate id s.rule

                -- the copy is numbered from the first free id, so its anchor is known
                copyFocus =
                    findNode (Rule.nextId s.rule) copied
                        |> Maybe.map (anchorDomId s.id)

                edited =
                    edit copied s
            in
            -- From a group's menu the same click (or Enter) reaches the menu's layer
            -- next, and its close would focus the original group's button after the
            -- copy. The menu is closed here, without that command.
            ( State { edited | menus = Dict.update id (Maybe.map (Menu.close >> Tuple.first)) edited.menus }
            , case copyFocus of
                Just target ->
                    Internal.focus target NoOp

                Nothing ->
                    Cmd.none
            )

        Moved id delta ->
            let
                newRule =
                    Rule.move id delta s.rule

                isCondition =
                    Support.findCondition id s.rule /= Nothing

                target =
                    case parentOf id newRule of
                        Just group ->
                            let
                                index =
                                    indexOf id group.children

                                count =
                                    List.length group.children
                            in
                            if delta < 0 then
                                if index == 0 then
                                    "-down"

                                else
                                    "-up"

                            else if index == count - 1 then
                                "-up"

                            else
                                "-down"

                        Nothing ->
                            "-up"
            in
            ( State (edit newRule s)
            , if isCondition then
                Internal.focus (nodeDomId s.id id ++ target) NoOp

              else
                Cmd.none
            )

        MenuMsg groupId inner ->
            let
                menu =
                    Dict.get groupId s.menus |> Maybe.withDefault (Menu.init (menuDomId s.id groupId))

                ( newMenu, cmd ) =
                    Menu.update inner menu
            in
            ( State
                { s
                    | menus =
                        if Set.member groupId (Support.nodeIds s.rule) then
                            Dict.insert groupId newMenu s.menus

                        else
                            Dict.remove groupId s.menus
                }
            , Cmd.map (MenuMsg groupId) cmd
            )

        ClearClicked ->
            if Rule.isEmpty s.rule && List.isEmpty (childrenOf s.rule) then
                ( State s, Cmd.none )

            else
                let
                    cleared =
                        keepLive { s | rule = Rule.emptyGroup }
                in
                ( State { cleared | undo = Just { reason = ClearedAll, rule = s.rule, focus = clearDomId s.id } }
                , Internal.focus (undoDomId s.id) NoOp
                )

        UndoClicked ->
            case s.undo of
                Just undo ->
                    ( State (keepLive { s | rule = undo.rule, undo = Nothing })
                    , Internal.focus undo.focus NoOp
                    )

                Nothing ->
                    ( State s, Cmd.none )

        PanelToggled panel ->
            if s.panel == panel then
                ( State { s | panel = NoPanel, importProblem = Nothing }, Cmd.none )

            else
                ( State { s | panel = panel, importProblem = Nothing }
                , if panel == ImportPanel then
                    Internal.focus (importDomId s.id) NoOp

                  else
                    Cmd.none
                )

        ImportTyped text ->
            ( State { s | importText = text, importProblem = Nothing }, Cmd.none )

        ImportApplied limits ->
            case Decode.decodeString Rule.decoder s.importText of
                Ok decoded ->
                    let
                        depth =
                            Rule.depth decoded
                    in
                    if depth > limits.maxDepth then
                        -- Not trimmed: cutting groups off would change what the
                        -- rule means. The text stays, so it can be simplified.
                        ( State { s | importProblem = Just (TooDeep depth limits.maxDepth) }
                        , Internal.focus (importDomId s.id) NoOp
                        )

                    else if not limits.negation && hasNegated decoded then
                        -- refused like a rule that is too deep: the application has no "not"
                        ( State { s | importProblem = Just Negated }
                        , Internal.focus (importDomId s.id) NoOp
                        )

                    else
                        let
                            imported =
                                keepLive
                                    { s
                                        | rule = normalize decoded
                                        , panel = NoPanel
                                        , importText = ""
                                        , importProblem = Nothing
                                        , revealed = True
                                        , collapsed = Set.empty
                                        , menus = Dict.empty
                                        , controls = Editor.resetControls s.controls
                                    }
                        in
                        ( State { imported | undo = Just { reason = ImportedRule, rule = s.rule, focus = importButtonDomId s.id } }
                        , Internal.focus (importButtonDomId s.id) NoOp
                        )

                Err _ ->
                    ( State
                        { s
                            | importProblem =
                                case Decode.decodeString Decode.value s.importText of
                                    Ok _ ->
                                        Just NotARule

                                    Err _ ->
                                        Just NotJson
                        }
                    , Internal.focus (importDomId s.id) NoOp
                    )

        DownloadClicked fileName ->
            ( State s, Download.string fileName "application/json" (Encode.encode 2 (Rule.encode s.rule)) )

        NoOp ->
            ( State s, Cmd.none )


hasNegated : Rule -> Bool
hasNegated node =
    case node of
        ConditionRule _ ->
            False

        GroupRule group ->
            group.negated || List.any hasNegated group.children


stubs : Maybe ( String, Support.Info ) -> List (Field ())
stubs first =
    case first of
        Just ( id, info ) ->
            [ Support.stub id info ]

        Nothing ->
            []


{-| Removes a node, offers to undo it, and moves focus to the neighbour (or
to the group's "add" button when the group is now empty).
-}
remove : Int -> Inner -> ( State, Cmd Action )
remove id s =
    case ( findNode id s.rule, parentOf id s.rule ) of
        ( Just node, Just parent ) ->
            let
                index =
                    indexOf id parent.children

                siblings =
                    List.filter (\child -> Rule.idOf child /= id) parent.children

                neighbour =
                    case List.head (List.drop index siblings) of
                        Just next ->
                            Just next

                        Nothing ->
                            List.head (List.drop (index - 1) siblings)

                focusTarget =
                    case neighbour of
                        Just sibling ->
                            anchorDomId s.id sibling

                        Nothing ->
                            addRuleDomId s.id parent.id

                edited =
                    edit (Rule.remove id s.rule) s
            in
            ( State
                { edited
                    | undo =
                        Just
                            { reason =
                                case node of
                                    GroupRule _ ->
                                        RemovedGroup

                                    ConditionRule _ ->
                                        RemovedCondition
                            , rule = s.rule
                            , focus = anchorDomId s.id node
                            }
                    , touched =
                        if List.isEmpty siblings then
                            Set.insert parent.id edited.touched

                        else
                            edited.touched
                }
            , Internal.focus focusTarget NoOp
            )

        _ ->
            ( State s, Cmd.none )



-- ATTRIBUTES


{-| A setting of the builder. Make them with the functions below and pass a
list to `view`; later attributes win over earlier ones. The type parameters are
the row type of your fields and your message type.
-}
type Attribute row msg
    = Attribute (Config row msg -> Config row msg)


configure : List (Attribute row msg) -> Config row msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { fields = []
        , locale = Locale.default
        , matchCount = NotAsked
        , totalCount = Nothing
        , onRetry = Nothing
        , settings = Settings.default
        , json = False
        , importJson = False
        , maxDepth = 4
        , ariaLabel = Nothing
        , field = Field.empty
        , actions = []
        , emptyText = Nothing
        , negation = True
        }
        attributes


{-| What the rules can talk about: the fields the user can pick for a
condition, made with `Rule.textField` and the other field functions. The first
field is the one a new condition starts with. The default is no fields.

    RuleBuilder.fields
        [ Rule.textField "country" "Country" .country
        , Rule.numberField "total" "Total" (.total >> Just)
        ]

-}
fields : List (Field row) -> Attribute row msg
fields value =
    Attribute (\config -> { config | fields = value })


{-| How many rows the rule matches, shown next to the summary as "1,482
matches". Give `Remote.Loaded n` for a count you have (`Rule.matches`), or the
`Remote` of a count that takes time:

  - `Loading`: a spinner and "Counting ...".
  - `Failed`: "The count failed", with a retry button when there is `onRetry`.
  - Refreshing (`Remote.refresh` of a count): the old count stays, dimmed, with
    a spinner.
  - Old (`Remote.Kept` after a failed refresh): the old count, marked old, with
    the retry; while that retry runs the button stays, busy, and keeps focus.

`NotAsked`, the default, shows no count. The count is in a polite live region, so
a screen reader hears the new number.

    RuleBuilder.matchCount (Remote.Loaded (List.length matching))

-}
matchCount : Remote Int -> Attribute row msg
matchCount value =
    Attribute (\config -> { config | matchCount = value })


{-| The number of rows before filtering. With a `matchCount` the count reads
"1,482 of 3,000 matches". Without a `matchCount` nothing is shown.
-}
totalCount : Int -> Attribute row msg
totalCount value =
    Attribute (\config -> { config | totalCount = Just value })


{-| The message of the retry button that a failed or old `matchCount` shows.
Without it there is no retry button.
-}
onRetry : msg -> Attribute row msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The settings of the application (`Klar.Settings`): the language of the builder's
own text (buttons, issue messages, the summary sentence; English by default, field
labels and choices come from the application), and the date pickers of date fields
mark the day today from them (`Settings.today`, the day of `Settings.withNow` in
`Settings.withZone`), power their "Today" button and complete short input. Until the
application has given the time, no day is marked as today. It does not change what a
rule matches; give `Rule.matches` the same day, `Settings.today`.

    RuleBuilder.settings model.settings

-}
settings : Settings -> Attribute row msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })


{-| Adds a "Show JSON" button to the toolbar. It opens the rule as JSON
(`Rule.encode`, indented) with a "Download" button that saves it as `rule.json`
(`regel.json` in Norwegian) through `File.Download`, so `update` returns the
command that does it.
-}
json : Attribute row msg
json =
    Attribute (\config -> { config | json = True })


{-| Adds an "Import JSON" button to the toolbar: the user pastes a rule as JSON
(the format of `Rule.decoder`) and applies it. Text that is not valid JSON, or
not a rule, gives a message. So does a rule with more levels of groups than
`maxDepth` allows: it is refused, never trimmed, because cutting groups off would
change what the rule means. A valid rule replaces the current one, and the
replacement can be undone.
-}
importJson : Attribute row msg
importJson =
    Attribute (\config -> { config | importJson = True })


{-| How many levels of groups a rule may have, counting the outermost group. The
default is 4, and values below 1 count as 1. Groups on the deepest level get no
"Add group" button, and an imported rule that is deeper is refused. A rule that
the application gives with `setRule` is shown as it is.
-}
maxDepth : Int -> Attribute row msg
maxDepth value =
    Attribute (\config -> { config | maxDepth = max 1 value })


{-| Leaves out the "Not" checkbox of the groups, for an application whose rules
cannot be negated (its storage or its server has no "not"). By default every group
has one. Everything else stays: "All" and "Any", nested groups, and the negative
operators of a condition ("is not", "is none of").

The "Import JSON" panel (`importJson`) refuses a rule with a negated group, with a
message, as it refuses one deeper than `maxDepth`. A negated rule that the application
gives with `setRule` is shown as it is: each negated group keeps its box, checked, so
the user sees it and can uncheck it; the box then goes away and the focus moves to
the group's "All" / "Any" switch.

    RuleBuilder.view RulesMsg
        [ RuleBuilder.fields orderFields
        , RuleBuilder.noNegation
        ]
        model.rules

-}
noNegation : Attribute row msg
noNegation =
    Attribute (\config -> { config | negation = False })


{-| The name of the builder for screen readers, when it has no visible `label`.
The default is "Rule builder".
-}
ariaLabel : String -> Attribute row msg
ariaLabel value =
    Attribute (\config -> { config | ariaLabel = Just value })


{-| The text of the empty state: what a rule with no conditions lets through, in
the words of your domain. It replaces the whole line of an empty builder, and "All
rows" in the summary sentence until there is a condition to describe, so choose
words that read well in both places, in the language of your `settings`. A
condition still being filled in is not described; a filled in one that the `fields`
do not know is, marked as not applied (see [`Rule.describe`](Klar-Rule#describe)).
The default is "No conditions yet. Every row is included." in the builder and "All
rows" in the summary.

    RuleBuilder.view RulesMsg
        [ RuleBuilder.fields serviceFields
        , RuleBuilder.emptyText "Every service is watched"
        ]
        model.scope

-}
emptyText : String -> Attribute row msg
emptyText value =
    Attribute (\config -> { config | emptyText = Just value })


updateField : (Field.Config -> Field.Config) -> Attribute row msg
updateField change =
    Attribute (\config -> { config | field = change config.field })


{-| A visible label above the builder, as a form field has; it also names the
builder for screen readers. The default is no label.
-}
label : String -> Attribute row msg
label value =
    updateField (Field.setLabel value)


{-| A line of help under the builder (after its footer, where a form field puts
its hint), read with the builder by screen readers.
-}
hint : String -> Attribute row msg
hint value =
    updateField (Field.setHint value)


{-| A problem with the rule as a whole, in red under the builder, such as "Add a
condition" for a required rule. The problems of single conditions are the
builder's own (see `issues`).
-}
error : String -> Attribute row msg
error value =
    updateField (Field.setError (Just value))


{-| Like `error`, with `Nothing` for no problem.
-}
errorMaybe : Maybe String -> Attribute row msg
errorMaybe value =
    updateField (Field.setError value)


{-| Marks the rule as required: a `*` after the label. The builder checks
nothing itself.
-}
required : Attribute row msg
required =
    updateField (Field.setRequired True)


{-| A text after the label of a rule that is not required, such as "(optional)".
-}
optionalText : String -> Attribute row msg
optionalText value =
    updateField (Field.setOptionalText value)


{-| Extra buttons at the end of the builder's toolbar, such as a "Save rule"
button. They are your own `Html`, and their messages are yours.

    RuleBuilder.actions
        [ Button.view [ Button.primary, Button.onClick SaveRule ] "Save rule" ]

-}
actions : List (Html msg) -> Attribute row msg
actions value =
    Attribute (\config -> { config | actions = value })



-- VIEW


{-| The builder: the tree of groups and conditions, then the summary sentence
(`Rule.describe`) with the match count, and the toolbar ("Reset", the JSON and
import buttons if asked for, and your `actions`). The first argument turns the
builder's messages into yours.

    RuleBuilder.view RulesMsg [ RuleBuilder.fields orderFields ] model.rules

-}
view : (Msg -> msg) -> List (Attribute row msg) -> State -> Html msg
view toMsg attributes (State s) =
    let
        config =
            configure attributes

        t =
            withEmptyText config.emptyText (texts config.locale)

        ctx =
            { toMsg = toMsg << Msg
            , config = config
            , state = s
            , issues = visibleIssues config s
            , texts = t
            }

        field =
            Field.setId s.id config.field

        name =
            case FieldConfig.label field of
                Just _ ->
                    Attr.attribute "aria-labelledby" (Field.labelId field)

                Nothing ->
                    Attr.attribute "aria-label" (Maybe.withDefault t.builder config.ariaLabel)

        builder =
            Html.div
                ([ Internal.cls [ "klar-rules" ]
                 , Attr.id s.id
                 , Attr.attribute "role" "group"
                 , name
                 , Attr.tabindex -1
                 ]
                    ++ Field.describedByAttributes field
                )
                [ viewGroup ctx 0 Nothing (rootGroup s.rule)
                , viewFooter ctx
                ]
    in
    -- the label stands above the builder, as it does above any other field
    Field.viewGroup field
        (case FieldConfig.label field of
            Just _ ->
                Html.div []
                    [ Html.div [ Internal.cls [ "klar-field__label" ], Attr.id (Field.labelId field) ]
                        (FieldConfig.viewLabel field
                            ++ [ if FieldConfig.isRequired field then
                                    Html.span [ Internal.cls [ "klar-field__required" ], Attr.attribute "aria-hidden" "true" ] [ Html.text "*" ]

                                 else
                                    case FieldConfig.optionalText field of
                                        Just optional ->
                                            Html.span [ Internal.cls [ "klar-field__optional" ] ] [ Html.text optional ]

                                        Nothing ->
                                            Html.text ""
                               ]
                        )
                    , builder
                    ]

            Nothing ->
                builder
        )


withEmptyText : Maybe String -> Texts -> Texts
withEmptyText given t =
    case given of
        Just text ->
            { t | rootEmpty = text }

        Nothing ->
            t


visibleIssues : Config row msg -> Inner -> Dict Int String
visibleIssues config s =
    Rule.validate config.locale config.fields s.rule
        |> List.filter (\issue -> s.revealed || Set.member issue.nodeId s.touched)
        |> List.foldl
            (\issue found ->
                if Dict.member issue.nodeId found then
                    found

                else
                    Dict.insert issue.nodeId issue.message found
            )
            Dict.empty
