module Page.Flag exposing (Model, Msg, enter, init, update, view)

{-| One flag, read only (screen 26, S13): an environment tab each for production and staging, with the
switch, the rules in words and how many tenants each matches, the fallthrough as one bar per
variation, who gets what, and the "Try it" panel that evaluates the flag for one tenant and says why.
The editor is S14.
-}

import Api
import Api.Flags as Flags exposing (Detail, Env, Serve)
import Context exposing (Context, Out(..))
import Copy.Flags as Texts
import Dict exposing (Dict)
import Flag.Fields as Fields
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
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
    }


type Msg
    = GotDetail String (Result Api.Failure Detail)
    | GotExposure String String (Result Api.Failure ( Int, List Flags.ExposureRow ))
    | TabsMsg (Tabs.Msg String)
    | TenantMsg (Select.Msg Int)
    | GotOptions String (Result Api.Failure (List Flags.TenantOption))
    | GotTried Int String (Result Api.Failure Flags.TriedFor)
    | Retry


init : Model
init =
    { key = ""
    , detail = Remote.NotAsked
    , tabs = Tabs.init "flag-env" "production"
    , exposure = Dict.empty
    , tenant = Select.init "flag-try-tenant"
    , options = Remote.NotAsked
    , tried = Remote.NotAsked
    }


enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context key model =
    let
        base =
            if model.key == key then
                { model | detail = Remote.refresh model.detail }

            else
                { init | key = key, detail = Remote.Loading }
    in
    ( base, Cmd.batch [ fetchAll context key, fetchOptions context "" ], [] )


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
                        ( { model | detail = Remote.Loaded detail }, Cmd.none, [] )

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
                    Tabs.active tabs /= Tabs.active model.tabs
            in
            ( { model | tabs = tabs, tried = keepIf (not changed) model.tried }
            , Cmd.batch
                [ Cmd.map TabsMsg cmd
                , case ( changed, Select.value model.tenant ) of
                    ( True, Just id ) ->
                        fetchTried context model.key (Tabs.active tabs) id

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
                        fetchTried context model.key (Tabs.active model.tabs) id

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
            if Just tenantId /= Select.value model.tenant || env /= Tabs.active model.tabs then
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

        Retry ->
            ( { model | detail = Remote.refresh model.detail }, fetchAll context model.key, [] )


keepIf : Bool -> Remote a -> Remote a
keepIf keep remote =
    if keep then
        remote

    else
        Remote.NotAsked



-- VIEW


variationName : Detail -> String -> String
variationName detail key =
    detail.variations |> List.filter (\v -> v.key == key) |> List.head |> Maybe.map .name |> Maybe.withDefault key


serveParts : Detail -> Serve -> List ( String, Int )
serveParts detail serve =
    case serve.variation of
        Just key ->
            [ ( variationName detail key, 100 ) ]

        Nothing ->
            List.map (\w -> ( variationName detail w.variation, w.weight )) serve.rollout


serveText : Detail -> Serve -> String
serveText detail serve =
    case serve.variation of
        Just key ->
            variationName detail key

        Nothing ->
            serve.rollout
                |> List.map (\w -> variationName detail w.variation ++ " " ++ String.fromInt w.weight ++ " %")
                |> String.join ", "


bars : Context -> Detail -> Serve -> Html msg
bars context detail serve =
    Layout.stack [ Layout.gap 2 ]
        (List.indexedMap
            (\i ( name, percent ) ->
                Progress.view
                    [ Progress.label name
                    , Progress.value (toFloat percent)
                    , Progress.showValue
                    , Progress.tone
                        (if i == 0 then
                            Theme.Success

                         else
                            Theme.Neutral
                        )
                    , Progress.settings context.settings
                    ]
            )
            (serveParts detail serve)
        )


onBadge : Context -> Env -> Html msg
onBadge context env =
    let
        locale =
            Settings.locale context.settings
    in
    if env.enabled then
        Badge.view [ Badge.tone Theme.Success, Badge.settings context.settings ] (Texts.enabledOn locale env.percent)

    else
        Badge.view [ Badge.tone Theme.Neutral, Badge.settings context.settings ] (Texts.enabledOff locale)


ruleCard : Context -> Detail -> Env -> Int -> Flags.RuleRow -> Html msg
ruleCard context detail env index row =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.ruleLine locale (index + 1) row.name) ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Text.paragraph (Rule.describe locale (Fields.fields locale) row.rule)
            , Text.paragraph (Texts.ruleMatches locale row.matchCount env.total)
            , Text.paragraph (Texts.ruleServes locale (serveText detail row.serve))
            ]
        ]


exposureCard : Context -> Remote ( Int, List Flags.ExposureRow ) -> Html msg
exposureCard context remote =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.exposureLabel locale) ]
        (RemoteView.view [ RemoteView.settings context.settings ]
            remote
            (\( total, rows ) ->
                [ Layout.stack [ Layout.gap 1 ]
                    (List.map (\r -> Text.paragraph (Texts.exposureLine locale r.name r.count total)) rows)
                ]
            )
        )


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
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings context.settings ]
            [ DescriptionList.html (Texts.envName locale envName) (onBadge context env)
            , DescriptionList.text (Texts.versionLine locale env.version) (Settings.dateTime context.settings env.updatedAt)
            , DescriptionList.text (Texts.colOwner locale) (ownerText locale detail)
            ]
        , Text.paragraph (Texts.offVariation locale (variationName detail env.offVariation))
        , Text.paragraph (Texts.overridesLine locale env.overrides)
        , Card.view [ Card.title (Texts.rulesTitle locale) ]
            (if List.isEmpty env.rules then
                [ Text.paragraph (Texts.noRules locale) ]

             else
                [ Layout.stack [ Layout.gap 3 ] (List.indexedMap (ruleCard context detail env) env.rules) ]
            )
        , Card.view [ Card.title (Texts.fallthroughTitle locale) ] [ bars context detail env.fallthrough ]
        , exposureCard context (Maybe.withDefault Remote.Loading (Dict.get envName model.exposure))
        ]


ownerText : Locale -> Detail -> String
ownerText locale detail =
    if String.isEmpty detail.owner then
        Texts.noOwner locale

    else
        detail.owner


bucketText : Context -> Float -> String
bucketText context bucket =
    Format.decimal (Settings.locale context.settings) 2 bucket


triedCard : Context -> Model -> Html Msg
triedCard context model =
    let
        locale =
            Settings.locale context.settings

        result detail tried =
            let
                e =
                    tried.evaluation

                first =
                    detail.variations |> List.head |> Maybe.map .key |> Maybe.withDefault ""

                reason =
                    Texts.reasonLine locale { reason = e.reason, ruleIndex = e.ruleIndex, ruleName = e.ruleName, archived = e.archived }

                bucketLine =
                    case ( e.bucket, e.slotFrom, e.slotTo ) of
                        ( Just bucket, Just from, Just to ) ->
                            [ Text.paragraph
                                (Texts.bucketLine locale
                                    { bucket = bucketText context bucket
                                    , from = Format.decimal locale 0 from
                                    , to = Format.decimal locale 0 to
                                    , inFirst = e.variation == first
                                    , firstName = variationName detail first
                                    }
                                )
                            ]

                        ( Just bucket, _, _ ) ->
                            [ Text.paragraph (Texts.bucketOnly locale (bucketText context bucket)) ]

                        _ ->
                            []
            in
            Layout.stack [ Layout.gap 2 ]
                ([ Text.strong (tried.tenantName ++ ": " ++ e.name), Text.paragraph reason ] ++ bucketLine)
    in
    Card.view [ Card.title (Texts.tryItTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.paragraph (Texts.tryItHint locale)
            , Select.view TenantMsg
                [ Select.serverSearch
                , Select.remote model.options
                , Select.label (Texts.tenantLabel locale)
                , Select.settings context.settings
                ]
                model.tenant
            , case ( model.tried, Remote.toMaybe model.detail ) of
                ( Remote.NotAsked, _ ) ->
                    Html.text ""

                ( _, Just detail ) ->
                    Layout.stack [ Layout.gap 2 ]
                        (RemoteView.view [ RemoteView.settings context.settings ] model.tried (\tried -> [ result detail tried ]))

                ( _, Nothing ) ->
                    Html.text ""
            ]
        ]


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
                                )
                            ]
                            model.tabs
                        , triedCard context model
                        ]
                    ]
                )
            )
    }
