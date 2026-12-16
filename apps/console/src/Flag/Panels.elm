module Flag.Panels exposing (bars, bucketText, exposureCard, onBadge, ownerText, ruleCard, serveParts, serveText, triedCard, variationName)

{-| The read-only panels of the flag page: the bars of a serve, the badge of an environment, one rule in
words, the exposure counts and the "Try it" panel.
-}

import Api.Flags as Flags exposing (Detail, Env, Serve)
import Context exposing (Context)
import Copy.Flags as Texts
import Flag.Fields as Fields
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme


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


ownerText : Locale -> Detail -> String
ownerText locale detail =
    if String.isEmpty detail.owner then
        Texts.noOwner locale

    else
        detail.owner


bucketText : Context -> Float -> String
bucketText context bucket =
    Format.decimal (Settings.locale context.settings) 2 bucket


triedCard :
    (Select.Msg Int -> msg)
    -> Context
    -> { a | tenant : Select.State Int, options : Remote (List (Select.Option Int)), tried : Remote Flags.TriedFor, detail : Remote Detail }
    -> Html msg
triedCard toMsg context model =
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
            , Select.view toMsg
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
