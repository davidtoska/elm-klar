module Flag.Editor exposing
    ( Burst
    , Event(..)
    , Model
    , Msg(..)
    , builderId
    , draftOf
    , fieldsOf
    , init
    , isDirty
    , needsComment
    , reload
    , update
    )

{-| The targeting editor of one flag environment (S14, F1 and F2): the draft and its update.

The draft is plain data (the off variation, the ordered rules with their names, conditions and what
they serve, the fallthrough) kept in a `History`, so undo and redo work on whole edits and the saved
point is the dirty flag. The rule builders are kept beside it, one per rule, keyed by a local key that
stays with the rule when others move; after an undo the builders are given the rules of the draft
again. Each rule's match count is asked when its settled rule changes, with a ticket so a late answer
never overwrites a newer one; the exposure diff is asked the same way after each change. The master
switch is its own write, as in LaunchDarkly: it never touches the draft.

-}

import Api
import Api.Flags as Flags exposing (Env)
import Context exposing (Context, Out(..))
import Copy.FlagEditor as Texts
import Dict exposing (Dict)
import Flag.Draft exposing (Draft, RuleDraft, Serve(..), Target(..), encodeDraft, mapRule, serveAt, serveOfApi, serveProblem, setServe, settledText, splitsOk)
import Flag.Fields as Fields
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.ConfirmDialog as ConfirmDialog
import Klar.History as History exposing (History)
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.RuleBuilder as RuleBuilder
import Klar.Settings as Settings
import Klar.Sortable as Sortable
import Klar.Theme as Theme
import Split
import Url.Builder


type Burst
    = Naming Int
    | Weighing Target


type alias Model =
    { flagKey : String
    , env : String
    , variations : List Flags.Variation
    , total : Int
    , version : Int
    , enabled : Bool
    , last : Flags.Last
    , history : History Burst Draft
    , builders : Dict Int RuleBuilder.State
    , counts : Dict Int (Remote Int)
    , counted : Dict Int String
    , tickets : Dict Int Int
    , ticket : Int
    , nextKey : Int
    , diff : Remote Flags.ExposureDiff
    , diffTicket : Int
    , sortable : Sortable.State Int
    , comment : String
    , showProblems : Bool
    , saving : Bool
    , failure : Maybe Api.Failure
    , conflict : Maybe Env
    , keys : Api.Keys
    , toggle : ConfirmDialog.State
    , toggleTo : Bool
    , toggleComment : String
    , toggleProblem : Bool
    , tags : List String
    , rollout : Maybe Int
    }


type Msg
    = BuilderMsg Int RuleBuilder.Msg
    | GotCount Int Int (Result Api.Failure Int)
    | RetryCount Int
    | NameChanged Int String
    | ServeChanged Target Serve
    | WeightInput Target String Int
    | WeightCommit
    | OffChanged String
    | AddRule
    | RemoveRule Int
    | SortMsg Sortable.Msg
    | Undo
    | Redo
    | CommentChanged String
    | Save
    | Saved (Result Api.Failure Env)
    | Discard
    | GotDiff Int (Result Api.Failure Flags.ExposureDiff)
    | ToggleAsked Bool
    | ToggleCommentChanged String
    | ToggleConfirm
    | ToggleCancel
    | ToggleMsg ConfirmDialog.Msg
    | Toggled (Result Api.Failure Env)
    | GotTheirs (Result Api.Failure Env)
    | TakeTheirs
    | KeepMine
    | CopyDraft Draft


{-| What the page learns from the editor: a message for the shell, or the environment as stored now.
-}
type Event
    = Tell Out
    | Stored Env


builderId : String -> Int -> String
builderId env key =
    "flag-" ++ env ++ "-rule-" ++ String.fromInt key


fieldsOf : Context -> Model -> List (Rule.Field ())
fieldsOf context model =
    Fields.fieldsWith (Settings.locale context.settings) model.tags


{-| An editor for an environment as the server gave it. The builders normalise each rule once, so
the draft and the saved point hold the same rules the builders give back.
-}
init : { flagKey : String, env : String, variations : List Flags.Variation, tags : List String } -> Env -> Model
init config env =
    load env
        { flagKey = config.flagKey
        , env = config.env
        , variations = config.variations
        , total = env.total
        , version = env.version
        , enabled = env.enabled
        , last = env.last
        , rollout = env.rollout
        , history = History.init { offVariation = "", fallthrough = One "", rules = [] }
        , builders = Dict.empty
        , counts = Dict.empty
        , counted = Dict.empty
        , tickets = Dict.empty
        , ticket = 0
        , nextKey = 1
        , diff = Remote.NotAsked
        , diffTicket = 0
        , sortable = Sortable.init ("flag-" ++ config.env ++ "-rules")
        , comment = ""
        , showProblems = False
        , saving = False
        , failure = Nothing
        , conflict = Nothing
        , keys = Api.initKeys
        , toggle = ConfirmDialog.init ("flag-" ++ config.env ++ "-toggle-dialog")
        , toggleTo = False
        , toggleComment = ""
        , toggleProblem = False
        , tags = config.tags
        }


load : Env -> Model -> Model
load env model =
    let
        keyed =
            List.indexedMap (\i row -> ( model.nextKey + i, row )) env.rules

        builders =
            Dict.fromList (List.map (\( key, row ) -> ( key, RuleBuilder.setRule row.rule (RuleBuilder.init (builderId model.env key)) )) keyed)

        rules =
            List.map
                (\( key, row ) ->
                    { key = key
                    , id = row.id
                    , name = row.name
                    , rule = Dict.get key builders |> Maybe.map RuleBuilder.rule |> Maybe.withDefault row.rule
                    , serve = serveOfApi row.serve
                    }
                )
                keyed

        draft =
            { offVariation = env.offVariation, fallthrough = serveOfApi env.fallthrough, rules = rules }
    in
    { model
        | total = env.total
        , version = env.version
        , enabled = env.enabled
        , last = env.last
        , rollout = env.rollout
        , history = History.reset draft model.history |> History.clear
        , builders = builders
        , counts = Dict.fromList (List.map (\( key, row ) -> ( key, Remote.Loaded row.matchCount )) keyed)
        , counted = Dict.empty
        , nextKey = model.nextKey + List.length keyed
        , diff = Remote.NotAsked
        , comment = ""
        , showProblems = False
        , saving = False
        , failure = Nothing
        , conflict = Nothing
    }


{-| The draft as it stands now.
-}
draftOf : Model -> Draft
draftOf model =
    History.present model.history


{-| Shows an environment as stored now (after a revert elsewhere): the draft is replaced, the keys stay.
-}
reload : Env -> Model -> Model
reload =
    load


isDirty : Model -> Bool
isDirty model =
    not (History.isAtSavedPoint model.history)


needsComment : Model -> Bool
needsComment model =
    model.env == "production"


commentOk : Model -> String -> Bool
commentOk model comment =
    not (needsComment model) || String.length (String.trim comment) >= 5



-- REQUESTS


envPath : Model -> List String -> String
envPath model rest =
    Url.Builder.absolute ([ "api", "flags", model.flagKey, "environments", model.env ] ++ rest) []


post : Context -> String -> String -> Encode.Value -> Decode.Decoder a -> (Result Api.Failure a -> Msg) -> Cmd Msg
post context method path body decoder toMsg =
    Api.request
        { locale = Settings.locale context.settings
        , method = method
        , path = path
        , key = "query"
        , body = Just body
        , decoder = decoder
        , toMsg = toMsg
        }


{-| Asks the match count of a rule when its settled form is not the one last counted.
-}
askCount : Context -> Int -> Model -> ( Model, Cmd Msg )
askCount context key model =
    case List.filter (\r -> r.key == key) (History.present model.history).rules of
        r :: _ ->
            let
                text =
                    settledText (fieldsOf context model) r.rule
            in
            if Dict.get key model.counted == Just text then
                ( model, Cmd.none )

            else
                let
                    ticket =
                        model.ticket + 1
                in
                ( { model
                    | ticket = ticket
                    , tickets = Dict.insert key ticket model.tickets
                    , counted = Dict.insert key text model.counted
                    , counts = Dict.update key (Maybe.map Remote.refresh >> Maybe.withDefault Remote.Loading >> Just) model.counts
                  }
                , post context
                    "POST"
                    "/api/flags/match-count"
                    (Encode.object [ ( "rule", Rule.encode (Rule.settled (fieldsOf context model) r.rule) ) ])
                    (Decode.field "count" Decode.int)
                    (GotCount key ticket)
                )

        [] ->
            ( model, Cmd.none )


askCounts : Context -> Model -> ( Model, Cmd Msg )
askCounts context model =
    List.foldl
        (\r ( m, cmds ) ->
            let
                ( next, cmd ) =
                    askCount context r.key m
            in
            ( next, cmd :: cmds )
        )
        ( model, [] )
        (History.present model.history).rules
        |> Tuple.mapSecond Cmd.batch


{-| Asks what the draft does to exposure, when it differs from the saved one and its splits hold.
-}
askDiff : Context -> Model -> ( Model, Cmd Msg )
askDiff context model =
    let
        draft =
            History.present model.history
    in
    if not (isDirty model) || not (splitsOk draft) then
        ( { model | diff = Remote.NotAsked }, Cmd.none )

    else
        let
            ticket =
                model.ticket + 1
        in
        ( { model | ticket = ticket, diffTicket = ticket, diff = Remote.refresh model.diff }
        , post context
            "POST"
            (envPath model [ "exposure-diff" ])
            (Encode.object (( "enabled", Encode.bool model.enabled ) :: encodeDraft (fieldsOf context model) draft))
            Flags.exposureDiffDecoder
            (GotDiff ticket)
        )


{-| Gives each builder the rule of the draft (after an undo, a redo, a discard) and asks the counts
that changed.
-}
sync : Context -> Model -> ( Model, Cmd Msg )
sync context model =
    let
        rules =
            (History.present model.history).rules

        builders =
            Dict.fromList
                (List.map
                    (\r ->
                        let
                            builder =
                                Dict.get r.key model.builders |> Maybe.withDefault (RuleBuilder.init (builderId model.env r.key))
                        in
                        ( r.key
                        , if RuleBuilder.rule builder == r.rule then
                            builder

                          else
                            RuleBuilder.setRule r.rule builder
                        )
                    )
                    rules
                )

        ( counted, countCmd ) =
            askCounts context { model | builders = builders }

        ( diffed, diffCmd ) =
            askDiff context counted
    in
    ( diffed, Cmd.batch [ countCmd, diffCmd ] )


record : Context -> List (History.Option Burst) -> (Draft -> Draft) -> Model -> ( Model, Cmd Msg )
record context options change model =
    askDiff context { model | history = History.record options (change (History.present model.history)) model.history, failure = Nothing }


ruleKeys : Ids.Ids Int
ruleKeys =
    Ids.int


failed : Api.Failure -> List Event
failed failure =
    if failure.status == 401 then
        [ Tell SessionEnded ]

    else
        []


{-| A refused save says why above the rules, and at the comment when that is the field: the focus goes there.
-}
refused : Model -> Api.Failure -> List Event
refused model failure =
    if failure.status == 401 then
        failed failure

    else if Api.fieldMessage "comment" failure /= Nothing then
        [ Tell (FocusOn ("flag-" ++ model.env ++ "-comment")) ]

    else
        [ Tell (FocusOn ("flag-" ++ model.env ++ "-failure")) ]


{-| The control of the first thing that stops a save before it is sent: a split that does not add up,
in the order of the page, or else the comment.
-}
problemId : Model -> Draft -> String
problemId model draft =
    let
        broken =
            (List.map (\r -> ( builderId model.env r.key ++ "-serve", r.serve )) draft.rules
                ++ [ ( "flag-" ++ model.env ++ "-fallthrough", draft.fallthrough ) ]
            )
                |> List.filterMap
                    (\( id, serve ) ->
                        case ( serveProblem serve, serve ) of
                            ( Just _, Rollout (first :: _) ) ->
                                Just (id ++ "-" ++ first.variation)

                            _ ->
                                Nothing
                    )
    in
    List.head broken |> Maybe.withDefault ("flag-" ++ model.env ++ "-comment")



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Event )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        draft =
            History.present model.history

        plain ( m, cmd ) =
            ( m, cmd, [] )

        -- the save bar goes, and its buttons with the focus
        toSwitch =
            Tell (FocusOn ("flag-" ++ model.env ++ "-switch"))
    in
    case msg of
        BuilderMsg key inner ->
            case Dict.get key model.builders of
                Just builder ->
                    let
                        ( next, cmd ) =
                            RuleBuilder.update inner builder

                        withBuilder =
                            { model | builders = Dict.insert key next model.builders }

                        ( recorded, diffCmd ) =
                            if RuleBuilder.rule next /= RuleBuilder.rule builder then
                                record context [ History.label (Locale.pick locale { nb = "Endret vilkår", en = "Changed conditions" }) ] (mapRule key (\r -> { r | rule = RuleBuilder.rule next })) withBuilder

                            else
                                ( withBuilder, Cmd.none )

                        ( counted, countCmd ) =
                            askCount context key recorded
                    in
                    ( counted, Cmd.batch [ Cmd.map (BuilderMsg key) cmd, diffCmd, countCmd ], [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        GotCount key ticket result ->
            if Dict.get key model.tickets /= Just ticket then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok n ->
                        ( { model | counts = Dict.insert key (Remote.Loaded n) model.counts }, Cmd.none, [] )

                    Err failure ->
                        ( { model | counts = Dict.update key (Maybe.map (\c -> Remote.settle c (Err (Api.toProblem failure)))) model.counts }, Cmd.none, failed failure )

        RetryCount key ->
            plain (askCount context key { model | counted = Dict.remove key model.counted })

        NameChanged key name ->
            plain (record context [ History.label (Locale.pick locale { nb = "Endret navn", en = "Renamed a rule" }), History.coalesce (Naming key) ] (mapRule key (\r -> { r | name = String.left 80 name })) model)

        ServeChanged target serve ->
            plain (record context [ History.label (Locale.pick locale { nb = "Endret hva som serveres", en = "Changed what is served" }) ] (setServe target serve) model)

        WeightInput target variation weight ->
            let
                serve =
                    case serveAt target draft of
                        Rollout weights ->
                            if List.length weights == 2 && (List.head weights |> Maybe.map .variation) == Just variation then
                                Rollout (Split.twoWay variation (List.drop 1 weights |> List.head |> Maybe.map .variation |> Maybe.withDefault "") weight)

                            else
                                Rollout (Split.setWeight variation weight weights)

                        other ->
                            other
            in
            ( { model | history = History.record [ History.label (Locale.pick locale { nb = "Endret fordeling", en = "Changed the split" }), History.coalesce (Weighing target) ] (setServe target serve draft) model.history }, Cmd.none, [] )

        WeightCommit ->
            plain (askDiff context { model | history = History.endBurst model.history })

        OffChanged variation ->
            plain (record context [ History.label (Locale.pick locale { nb = "Endret av-variant", en = "Changed the off variation" }) ] (\d -> { d | offVariation = variation }) model)

        AddRule ->
            let
                key =
                    model.nextKey

                rule =
                    { key = key, id = 0, name = "", rule = RuleBuilder.rule (RuleBuilder.init (builderId model.env key)), serve = One (List.head model.variations |> Maybe.map .key |> Maybe.withDefault "") }

                ( recorded, cmd ) =
                    record context [ History.label (Locale.pick locale { nb = "La til regel", en = "Added a rule" }) ] (\d -> { d | rules = d.rules ++ [ rule ] }) { model | nextKey = key + 1, builders = Dict.insert key (RuleBuilder.init (builderId model.env key)) model.builders }
            in
            ( recorded
            , Cmd.batch [ cmd, RuleBuilder.focusIssue (fieldsOf context model) (RuleBuilder.init (builderId model.env key)) |> Cmd.map (BuilderMsg key) ]
            , []
            )

        RemoveRule key ->
            -- the card goes, and its button with the focus
            record context [ History.label (Locale.pick locale { nb = "Fjernet regel", en = "Removed a rule" }) ] (\d -> { d | rules = List.filter (\r -> r.key /= key) d.rules }) model
                |> (\( next, cmd ) -> ( next, cmd, [ Tell (FocusOn ("flag-" ++ model.env ++ "-add-rule")) ] ))

        SortMsg inner ->
            let
                ( sortable, cmd ) =
                    Sortable.update inner model.sortable

                reordered =
                    Sortable.reorder ruleKeys .key model.sortable sortable draft.rules

                ( recorded, diffCmd ) =
                    if List.map .key reordered /= List.map .key draft.rules then
                        record context [ History.label (Locale.pick locale { nb = "Flyttet regel", en = "Moved a rule" }) ] (\d -> { d | rules = reordered }) { model | sortable = sortable }

                    else
                        ( { model | sortable = sortable }, Cmd.none )
            in
            ( recorded, Cmd.batch [ Cmd.map SortMsg cmd, diffCmd ], [] )

        Undo ->
            plain (sync context { model | history = History.undo model.history, failure = Nothing })

        Redo ->
            plain (sync context { model | history = History.redo model.history, failure = Nothing })

        CommentChanged text ->
            ( { model | comment = String.left 500 text }, Cmd.none, [] )

        Save ->
            let
                fields =
                    fieldsOf context model

                withIssues =
                    List.filterMap
                        (\r ->
                            Dict.get r.key model.builders
                                |> Maybe.andThen
                                    (\b ->
                                        if List.isEmpty (RuleBuilder.issues locale fields b) then
                                            Nothing

                                        else
                                            Just ( r.key, b )
                                    )
                        )
                        draft.rules
            in
            if model.saving || not (isDirty model) then
                ( model, Cmd.none, [] )

            else
                case withIssues of
                    ( key, builder ) :: _ ->
                        ( { model | showProblems = True, builders = List.foldl (\( k, b ) -> Dict.insert k (RuleBuilder.showIssues b)) model.builders withIssues }
                        , RuleBuilder.focusIssue fields builder |> Cmd.map (BuilderMsg key)
                        , []
                        )

                    [] ->
                        if not (splitsOk draft) || not (commentOk model model.comment) then
                            ( { model | showProblems = True }, Cmd.none, [ Tell (FocusOn (problemId model draft)) ] )

                        else
                            let
                                ( key, keys ) =
                                    Api.takeKey context.keySeed model.keys
                            in
                            ( { model | saving = True, keys = keys, failure = Nothing }
                            , Api.request
                                { locale = locale
                                , method = "PUT"
                                , path = envPath model []
                                , key = key
                                , body =
                                    Just
                                        (Encode.object
                                            ([ ( "version", Encode.int model.version ), ( "enabled", Encode.bool model.enabled ), ( "comment", Encode.string model.comment ) ]
                                                ++ encodeDraft fields draft
                                            )
                                        )
                                , decoder = Flags.envDecoder
                                , toMsg = Saved
                                }
                            , []
                            )

        Saved result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, saving = False }
            in
            case result of
                Ok env ->
                    ( load env settled, Cmd.none, [ Stored env, Tell (Notify Theme.Success (Texts.savedText locale env.last.n)), toSwitch ] )

                Err failure ->
                    if failure.status == 409 then
                        ( settled, fetchTheirs context model, [] )

                    else
                        ( { settled | failure = Just failure, showProblems = True }, Cmd.none, refused model failure )

        CopyDraft copied ->
            -- one History step: the other environment's targeting becomes this draft; the builders follow
            let
                keyed =
                    List.indexedMap (\i r -> { r | key = model.nextKey + i }) copied.rules
            in
            plain
                (sync context
                    { model
                        | history = History.record [ History.label (Locale.pick locale { nb = "Kopiert fra staging", en = "Copied from staging" }) ] { copied | rules = keyed } model.history
                        , nextKey = model.nextKey + List.length keyed
                        , failure = Nothing
                    }
                )

        Discard ->
            sync context { model | history = History.reset (History.saved model.history) model.history |> History.clear, comment = "", showProblems = False, failure = Nothing, conflict = Nothing }
                |> (\( next, cmd ) -> ( next, cmd, [ toSwitch ] ))

        GotDiff ticket result ->
            if ticket /= model.diffTicket then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok diff ->
                        ( { model | diff = Remote.Loaded diff }, Cmd.none, [] )

                    Err failure ->
                        ( { model | diff = Remote.settle model.diff (Err (Api.toProblem failure)) }, Cmd.none, failed failure )

        ToggleAsked on ->
            if needsComment model then
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.open ("flag-" ++ model.env ++ "-switch") model.toggle
                in
                ( { model | toggle = dialog, toggleTo = on, toggleComment = "", toggleProblem = False }, Cmd.map ToggleMsg cmd, [] )

            else
                sendToggle context on "" { model | toggleTo = on }

        ToggleCommentChanged text ->
            ( { model | toggleComment = String.left 500 text, toggleProblem = False }, Cmd.none, [] )

        ToggleConfirm ->
            if ConfirmDialog.isBusy model.toggle then
                ( model, Cmd.none, [] )

            else if not (commentOk model model.toggleComment) then
                ( { model | toggleProblem = True }, Cmd.none, [] )

            else
                sendToggle context model.toggleTo model.toggleComment { model | toggle = ConfirmDialog.setBusy model.toggle }

        ToggleCancel ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.toggle
            in
            ( { model | toggle = dialog }, Cmd.map ToggleMsg cmd, [] )

        ToggleMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.toggle
            in
            ( { model | toggle = dialog }, Cmd.map ToggleMsg cmd, [] )

        Toggled result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }

                ( closed, closeCmd ) =
                    ConfirmDialog.close settled.toggle
            in
            case result of
                Ok env ->
                    ( { settled | toggle = closed, enabled = env.enabled, version = env.version, last = env.last }
                    , Cmd.map ToggleMsg closeCmd
                    , [ Stored env, Tell (Notify Theme.Success (Texts.switchedText locale env.enabled)) ]
                    )

                Err failure ->
                    if failure.status == 409 then
                        ( { settled | toggle = closed }, Cmd.batch [ Cmd.map ToggleMsg closeCmd, fetchTheirs context model ], [] )

                    else if ConfirmDialog.isOpen settled.toggle then
                        ( { settled | toggle = ConfirmDialog.setFailed (Api.toProblem failure) settled.toggle }, Cmd.none, failed failure )

                    else
                        ( settled, Cmd.none, Tell (Notify Theme.Danger failure.message) :: failed failure )

        GotTheirs result ->
            case result of
                Ok env ->
                    ( { model | conflict = Just env }, Cmd.none, [ Tell (FocusOn ("flag-" ++ model.env ++ "-conflict")) ] )

                Err failure ->
                    ( { model | failure = Just failure }, Cmd.none, refused model failure )

        TakeTheirs ->
            case model.conflict of
                Just env ->
                    ( load env model, Cmd.none, [ Stored env, toSwitch ] )

                Nothing ->
                    ( model, Cmd.none, [] )

        KeepMine ->
            case model.conflict of
                Just env ->
                    ( { model | conflict = Nothing, version = env.version, enabled = env.enabled, last = env.last }, Cmd.none, [ Stored env, Tell (FocusOn ("flag-" ++ model.env ++ "-save")) ] )

                Nothing ->
                    ( model, Cmd.none, [] )


sendToggle : Context -> Bool -> String -> Model -> ( Model, Cmd Msg, List Event )
sendToggle context on comment model =
    let
        ( key, keys ) =
            Api.takeKey context.keySeed model.keys
    in
    ( { model | keys = keys }
    , Api.request
        { locale = Settings.locale context.settings
        , method = "POST"
        , path = envPath model [ "toggle" ]
        , key = key
        , body = Just (Encode.object [ ( "version", Encode.int model.version ), ( "enabled", Encode.bool on ), ( "comment", Encode.string comment ) ])
        , decoder = Flags.envDecoder
        , toMsg = Toggled
        }
    , []
    )


fetchTheirs : Context -> Model -> Cmd Msg
fetchTheirs context model =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = envPath model []
        , key = ""
        , body = Nothing
        , decoder = Flags.envDecoder
        , toMsg = GotTheirs
        }
