module Page.Flag exposing (Model, Msg, discard, enter, init, isDirty, overlays, update, view)

{-| One flag, read only (screen 26, S13): an environment tab each for production and staging, with the
switch, the rules in words and how many tenants each matches, the fallthrough as one bar per
variation, who gets what, and the "Try it" panel that evaluates the flag for one tenant and says why.
S14 makes an environment editable for a person who may change it (`flag.write`, and `flag.publish`
in production): `Flag.Editor` holds the draft, `Flag.RuleCard` draws it.
-}

import Api
import Api.Flags as Flags exposing (Detail, Env, Serve)
import Context exposing (Context, Out(..))
import Copy.FlagExtras as Extra
import Copy.Flags as Texts
import Dict exposing (Dict)
import Flag.Editor as Editor
import Flag.History as History
import Flag.Overrides as Overrides
import Flag.Panels as Panels exposing (bars, exposureCard, onBadge, ownerText, ruleCard, variationName)
import Flag.RuleCard as RuleCard
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui
import Url.Builder


type alias Model =
    { key : String
    , detail : Remote Detail
    , tabs : Tabs.State String
    , exposure : Dict String (Remote ( Int, List Flags.ExposureRow ))
    , tenant : Select.State Int
    , options : Remote (List (Select.Option Int))
    , tried : Remote Flags.TriedFor
    , editors : Dict String Editor.Model
    , overrides : Dict String Overrides.Model
    , histories : Dict String History.Model
    , tags : List String
    }


type Msg
    = GotDetail String (Result Api.Failure Detail)
    | GotExposure String String (Result Api.Failure ( Int, List Flags.ExposureRow ))
    | TabsMsg (Tabs.Msg String)
    | TenantMsg (Select.Msg Int)
    | GotOptions String (Result Api.Failure (List Flags.TenantOption))
    | GotTried Int String (Result Api.Failure Flags.TriedFor)
    | Retry
    | EditorMsg String Editor.Msg
    | GotTags (Result Api.Failure (List String))
    | OverridesMsg String Overrides.Msg
    | HistoryMsg String History.Msg
    | CopyStaging


init : Model
init =
    { key = ""
    , detail = Remote.NotAsked
    , tabs = Tabs.init "flag-env" "production"
    , exposure = Dict.empty
    , tenant = Select.init "flag-try-tenant"
    , options = Remote.NotAsked
    , tried = Remote.NotAsked
    , editors = Dict.empty
    , overrides = Dict.empty
    , histories = Dict.empty
    , tags = []
    }


enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context key model =
    let
        base =
            if model.key == key then
                { model | detail = Remote.refresh model.detail }

            else
                { init | key = key, detail = Remote.Loading, overrides = model.overrides, histories = model.histories }

        again =
            [ "production", "staging" ]
                |> List.concatMap
                    (\env ->
                        List.filterMap identity
                            [ Dict.get (scoped key env) base.overrides |> Maybe.map (\m -> Cmd.map (OverridesMsg env) (Tuple.second (Overrides.enter context m)))
                            , Dict.get (scoped key env) base.histories |> Maybe.map (\m -> Cmd.map (HistoryMsg env) (Tuple.second (History.enter context m)))
                            ]
                    )
    in
    ( base, Cmd.batch (again ++ [ fetchAll context key, fetchOptions context "", get context "/api/tenants/tags" (Decode.field "items" (Decode.list Decode.string)) GotTags ]), [] )


scoped : String -> String -> String
scoped key env =
    key ++ "/" ++ env


fetchAll : Context -> String -> Cmd Msg
fetchAll context key =
    Cmd.batch
        (get context (Url.Builder.absolute [ "api", "flags", key ] []) Flags.detailDecoder (GotDetail key)
            :: List.map (fetchExposure context key) [ "production", "staging" ]
        )


get : Context -> String -> Decoder a -> (Result Api.Failure a -> Msg) -> Cmd Msg
get context path decoder toMsg =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = path
        , key = ""
        , body = Nothing
        , decoder = decoder
        , toMsg = toMsg
        }


fetchExposure : Context -> String -> String -> Cmd Msg
fetchExposure context key env =
    get context (Url.Builder.absolute [ "api", "flags", key, "environments", env, "exposure" ] []) Flags.exposureDecoder (GotExposure key env)


fetchTried : Context -> String -> String -> Int -> Cmd Msg
fetchTried context key env tenantId =
    get context
        (Url.Builder.absolute [ "api", "flags", key, "environments", env, "evaluate" ] [ Url.Builder.int "tenant" tenantId ])
        Flags.evaluationDecoder
        (GotTried tenantId env)


fetchOptions : Context -> String -> Cmd Msg
fetchOptions context query =
    get context (Url.Builder.absolute [ "api", "tenants", "options" ] [ Url.Builder.string "q" query ]) Flags.optionsDecoder (GotOptions query)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        GotDetail key result ->
            if key /= model.key then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        let
                            ( withExtras, extraCmd ) =
                                ensureExtras context detail model
                        in
                        ( { withExtras | detail = Remote.Loaded detail, editors = editorsFor context model detail }, extraCmd, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err (Api.toProblem failure)) }, Cmd.none, [] )

        GotExposure key env result ->
            if key /= model.key then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok counts ->
                        ( { model | exposure = Dict.insert env (Remote.Loaded counts) model.exposure }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | exposure = Dict.insert env (Remote.settle (Maybe.withDefault Remote.Loading (Dict.get env model.exposure)) (Err (Api.toProblem failure))) model.exposure }
                            , Cmd.none
                            , []
                            )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                changed =
                    triedEnv { model | tabs = tabs } /= triedEnv model
            in
            ( { model | tabs = tabs, tried = keepIf (not changed) model.tried }
            , Cmd.batch
                [ Cmd.map TabsMsg cmd
                , case ( changed, Select.value model.tenant ) of
                    ( True, Just id ) ->
                        fetchTried context model.key (triedEnv { model | tabs = tabs }) id

                    _ ->
                        Cmd.none
                ]
            , []
            )

        TenantMsg inner ->
            let
                ( tenant, cmd ) =
                    Select.update inner model.tenant

                searched =
                    Select.query tenant /= Select.query model.tenant

                chosen =
                    Select.value tenant /= Select.value model.tenant
            in
            ( { model
                | tenant = tenant
                , options =
                    if searched then
                        Remote.refresh model.options

                    else
                        model.options
                , tried =
                    if chosen && Select.value tenant /= Nothing then
                        Remote.Loading

                    else
                        model.tried
              }
            , Cmd.batch
                [ Cmd.map TenantMsg cmd
                , if searched then
                    fetchOptions context (Select.query tenant)

                  else
                    Cmd.none
                , case ( chosen, Select.value tenant ) of
                    ( True, Just id ) ->
                        fetchTried context model.key (triedEnv model) id

                    _ ->
                        Cmd.none
                ]
            , []
            )

        GotOptions query result ->
            if query /= Select.query model.tenant then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok options ->
                        ( { model | options = Remote.Loaded (List.map (\o -> Select.option o.id (o.name ++ " (" ++ o.slug ++ ")")) options) }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | options = Remote.settle model.options (Err (Api.toProblem failure)) }, Cmd.none, [] )

        GotTried tenantId env result ->
            if Just tenantId /= Select.value model.tenant || env /= triedEnv model then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok tried ->
                        ( { model | tried = Remote.Loaded tried }, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | tried = Remote.settle model.tried (Err (Api.toProblem failure)) }, Cmd.none, [] )

        EditorMsg env inner ->
            case Dict.get env model.editors of
                Just editor ->
                    let
                        ( next, cmd, events ) =
                            Editor.update context inner editor

                        withEditor =
                            { model | editors = Dict.insert env next model.editors }

                        ( stored, storeCmd ) =
                            List.foldl (applyEvent context env) ( withEditor, Cmd.none ) events
                    in
                    ( stored
                    , Cmd.batch [ Cmd.map (EditorMsg env) cmd, storeCmd, refreshHistory context env events stored ]
                    , List.filterMap
                        (\e ->
                            case e of
                                Editor.Tell out ->
                                    Just out

                                Editor.Stored _ ->
                                    Nothing
                        )
                        events
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        GotTags result ->
            case result of
                Ok tags ->
                    ( { model | tags = tags, editors = Dict.map (\_ e -> { e | tags = tags }) model.editors }, Cmd.none, [] )

                Err _ ->
                    ( model, Cmd.none, [] )

        Retry ->
            ( { model | detail = Remote.refresh model.detail }, fetchAll context model.key, [] )

        OverridesMsg env inner ->
            case Dict.get (scoped model.key env) model.overrides of
                Just overrides ->
                    let
                        ( next, cmd, events ) =
                            Overrides.update context inner overrides

                        outs =
                            List.filterMap
                                (\e ->
                                    case e of
                                        Overrides.Tell out ->
                                            Just out

                                        Overrides.Changed ->
                                            Nothing
                                )
                                events

                        changed =
                            List.any (\e -> e == Overrides.Changed) events
                    in
                    ( { model | overrides = Dict.insert (scoped model.key env) next model.overrides }
                    , Cmd.batch
                        [ Cmd.map (OverridesMsg env) cmd
                        , if changed then
                            get context (Url.Builder.absolute [ "api", "flags", model.key ] []) Flags.detailDecoder (GotDetail model.key)

                          else
                            Cmd.none
                        , if changed && Select.value model.tenant /= Nothing then
                            Maybe.map (fetchTried context model.key (triedEnv model)) (Select.value model.tenant) |> Maybe.withDefault Cmd.none

                          else
                            Cmd.none
                        ]
                    , outs
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        HistoryMsg env inner ->
            case Dict.get (scoped model.key env) model.histories of
                Just history ->
                    let
                        ( next, cmd, events ) =
                            History.update context inner history

                        withHistory =
                            { model | histories = Dict.insert (scoped model.key env) next model.histories }

                        ( stored, storeCmd ) =
                            List.foldl
                                (\e ( m, c ) ->
                                    case e of
                                        History.Stored stored_ ->
                                            applyEvent context env (Editor.Stored stored_) ( { m | editors = Dict.update env (Maybe.map (Editor.reload stored_)) m.editors }, c )

                                        History.Tell _ ->
                                            ( m, c )
                                )
                                ( withHistory, Cmd.none )
                                events
                    in
                    ( stored
                    , Cmd.batch [ Cmd.map (HistoryMsg env) cmd, storeCmd ]
                    , List.filterMap
                        (\e ->
                            case e of
                                History.Tell out ->
                                    Just out

                                History.Stored _ ->
                                    Nothing
                        )
                        events
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        CopyStaging ->
            case Dict.get "staging" model.editors of
                Just staging ->
                    update context (EditorMsg "production" (Editor.CopyDraft (Editor.draftOf staging))) model
                        |> (\( m, c, outs ) -> ( m, c, Notify Theme.Success (Extra.copiedToast (Settings.locale context.settings)) :: outs ))

                Nothing ->
                    ( model, Cmd.none, [] )


{-| The environment was stored (a save, the switch, a conflict resolved): the page shows it, and the
exposure and the open "Try it" are asked again.
-}
applyEvent : Context -> String -> Editor.Event -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
applyEvent context envName event ( model, cmd ) =
    case event of
        Editor.Stored env ->
            ( { model
                | detail =
                    Remote.map
                        (\d ->
                            if envName == "staging" then
                                { d | staging = env }

                            else
                                { d | production = env }
                        )
                        model.detail
              }
            , Cmd.batch
                [ cmd
                , fetchExposure context model.key envName
                , case ( Select.value model.tenant, envName == triedEnv model ) of
                    ( Just id, True ) ->
                        fetchTried context model.key envName id

                    _ ->
                        Cmd.none
                ]
            )

        Editor.Tell _ ->
            ( model, cmd )


{-| The environment the "Try it" panel asks about: the tab, or production while the History tab is open.
-}
triedEnv : Model -> String
triedEnv model =
    if Tabs.active model.tabs == "staging" then
        "staging"

    else
        "production"


{-| Makes the override and history models of a flag once, and asks for their data.
-}
ensureExtras : Context -> Detail -> Model -> ( Model, Cmd Msg )
ensureExtras context detail model =
    List.foldl
        (\env ( m, cmd ) ->
            let
                name =
                    scoped detail.key env

                ( withOverrides, c1 ) =
                    if Dict.member name m.overrides then
                        ( m, Cmd.none )

                    else
                        let
                            ( o, oc ) =
                                Overrides.enter context (Overrides.init { flagKey = detail.key, env = env, variations = detail.variations, seed = context.keySeed })
                        in
                        ( { m | overrides = Dict.insert name o m.overrides }, Cmd.map (OverridesMsg env) oc )

                ( withHistory, c2 ) =
                    if Dict.member name withOverrides.histories then
                        ( withOverrides, Cmd.none )

                    else
                        let
                            ( h, hc ) =
                                History.enter context (History.init { flagKey = detail.key, env = env, seed = context.keySeed })
                        in
                        ( { withOverrides | histories = Dict.insert name h withOverrides.histories }, Cmd.map (HistoryMsg env) hc )
            in
            ( withHistory, Cmd.batch [ cmd, c1, c2 ] )
        )
        ( model, Cmd.none )
        [ "production", "staging" ]


refreshHistory : Context -> String -> List Editor.Event -> Model -> Cmd Msg
refreshHistory context env events model =
    case ( List.any (\e -> isStored e) events, Dict.get (scoped model.key env) model.histories ) of
        ( True, Just history ) ->
            Cmd.map (HistoryMsg env) (Tuple.second (History.enter context history))

        _ ->
            Cmd.none


isStored : Editor.Event -> Bool
isStored event =
    case event of
        Editor.Stored _ ->
            True

        Editor.Tell _ ->
            False


{-| May this person change the environment? Staging needs `flag.write`, production `flag.publish` too.
-}
mayEdit : Context -> Detail -> String -> Bool
mayEdit context detail env =
    not detail.archived && Context.can context "flag.write" && (env /= "production" || Context.can context "flag.publish")


{-| An editor per environment the person may change; an editor with a draft keeps it (the answer
of a refresh does not overwrite unsaved work).
-}
editorsFor : Context -> Model -> Detail -> Dict String Editor.Model
editorsFor context model detail =
    let
        config name =
            { flagKey = detail.key, env = name, variations = detail.variations, tags = model.tags, seed = context.keySeed }
    in
    [ ( "production", detail.production ), ( "staging", detail.staging ) ]
        |> List.filter (\( name, _ ) -> mayEdit context detail name)
        |> List.map
            (\( name, env ) ->
                case Dict.get name model.editors of
                    Just editor ->
                        if Editor.isDirty editor && editor.flagKey == detail.key then
                            ( name, editor )

                        else
                            -- a fresh draft keeps the keys of the old editor, so no Idempotency-Key is used twice
                            ( name, Editor.init (config name) env |> (\fresh -> { fresh | keys = editor.keys, ticket = editor.ticket }) )

                    Nothing ->
                        ( name, Editor.init (config name) env )
            )
        |> Dict.fromList


{-| Unsaved targeting in either environment: Main's `LeaveGuard` asks before leaving.
-}
isDirty : Model -> Bool
isDirty model =
    List.any Editor.isDirty (Dict.values model.editors)


{-| "Leave" gave the drafts up.
-}
discard : Model -> Model
discard model =
    { model | editors = Dict.empty, detail = Remote.NotAsked, key = "" }


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    model.editors
        |> Dict.toList
        |> List.concatMap (\( env, editor ) -> List.map (Overlay.map (EditorMsg env)) (RuleCard.overlays context editor))
        |> (\editorOverlays ->
                editorOverlays
                    ++ List.concatMap
                        (\env ->
                            Dict.get (scoped model.key env) model.histories
                                |> Maybe.map (History.overlays context >> List.map (Overlay.map (HistoryMsg env)))
                                |> Maybe.withDefault []
                        )
                        [ "production", "staging" ]
           )


keepIf : Bool -> Remote a -> Remote a
keepIf keep remote =
    if keep then
        remote

    else
        Remote.NotAsked



-- VIEW


envPanel : Context -> Model -> Detail -> String -> Html Msg
envPanel context model detail envName =
    let
        locale =
            Settings.locale context.settings

        env =
            if envName == "staging" then
                detail.staging

            else
                detail.production
    in
    Layout.stack [ Layout.gap 3 ]
        ([ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings context.settings ]
            [ DescriptionList.html (Texts.envName locale envName) (onBadge context env)
            , DescriptionList.text (Texts.versionLine locale env.version) (Settings.dateTime context.settings env.updatedAt)
            , DescriptionList.text (Texts.colOwner locale) (ownerText locale detail)
            ]
         , Text.paragraph (Texts.overridesLine locale env.overrides)
         ]
            ++ (case Dict.get envName model.editors of
                    Just editor ->
                        (if envName == "production" && Dict.member "staging" model.editors then
                            [ Button.view
                                [ Button.secondary
                                , Button.id "flag-copy-staging"
                                , Button.onClick CopyStaging
                                , Button.settings context.settings
                                ]
                                (Extra.copyFromStaging locale)
                            ]

                         else
                            []
                        )
                            ++ [ Html.map (EditorMsg envName) (RuleCard.view context editor) ]

                    Nothing ->
                        [ Text.paragraph (Texts.offVariation locale (variationName detail env.offVariation))
                        , Card.view [ Card.title (Texts.rulesTitle locale) ]
                            (if List.isEmpty env.rules then
                                [ Text.paragraph (Texts.noRules locale) ]

                             else
                                [ Layout.stack [ Layout.gap 3 ] (List.indexedMap (ruleCard context detail env) env.rules) ]
                            )
                        , Card.view [ Card.title (Texts.fallthroughTitle locale) ] [ bars context detail env.fallthrough ]
                        ]
               )
            ++ [ exposureCard context (Maybe.withDefault Remote.Loading (Dict.get envName model.exposure))
               , case Dict.get (scoped model.key envName) model.overrides of
                    Just overrides ->
                        Html.map (OverridesMsg envName) (Overrides.view context (mayEdit context detail envName) overrides)

                    Nothing ->
                        Html.text ""
               ]
        )


historyPanel : Context -> Model -> Detail -> Html Msg
historyPanel context model detail =
    let
        history env =
            Dict.get (scoped model.key env) model.histories
    in
    case ( history "production", history "staging" ) of
        ( Just production, Just staging ) ->
            Layout.stack [ Layout.gap 3 ]
                [ History.compare context production staging
                , Html.map (HistoryMsg "production") (History.view context (mayEdit context detail "production") production)
                , Html.map (HistoryMsg "staging") (History.view context (mayEdit context detail "staging") staging)
                ]

        _ ->
            Html.text ""


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        title =
            Remote.toMaybe model.detail |> Maybe.map .name |> Maybe.withDefault model.key

        subtitle =
            Remote.toMaybe model.detail |> Maybe.map (\d -> d.key ++ ": " ++ d.description) |> Maybe.withDefault ""

        badges detail =
            [ Badge.view [ Badge.tone Theme.Info, Badge.settings context.settings ] (Texts.audienceName locale detail.audience)
            , Text.paragraph (Texts.kindName locale detail.kind)
            ]
                ++ (if detail.archived then
                        [ Badge.view [ Badge.tone Theme.Neutral, Badge.settings context.settings ] (Texts.archivedBadge locale) ]

                    else
                        []
                   )

        back =
            Button.view
                [ Button.secondary
                , Button.id "flag-back"
                , Button.href (Link.internal (Route.href Route.Flags))
                , Button.settings context.settings
                ]
                (Texts.title locale)
    in
    { header = Ui.pageHeader { title = title, subtitle = subtitle, actions = [ back ] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                model.detail
                (\detail ->
                    [ Layout.stack [ Layout.gap 3 ]
                        [ Layout.row [ Layout.gap 2 ] (badges detail)
                        , Tabs.view TabsMsg
                            [ Tabs.ariaLabel (Texts.envTabsLabel locale)
                            , Tabs.settings context.settings
                            , Tabs.tabs
                                (List.map
                                    (\env -> Tabs.tab env (Texts.envName locale env) |> Tabs.withPanel (\_ -> envPanel context model detail env))
                                    [ "production", "staging" ]
                                    ++ [ Tabs.tab "history" (Extra.historyTab locale) |> Tabs.withPanel (\_ -> historyPanel context model detail) ]
                                )
                            ]
                            model.tabs
                        , Panels.triedCard TenantMsg context model
                        ]
                    ]
                )
            )
    }
