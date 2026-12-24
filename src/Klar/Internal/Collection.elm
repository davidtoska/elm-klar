module Klar.Internal.Collection exposing (Config, empty, more, view, viewWith)

{-| Shared remote states for the workbench components. Keep the outer region and
its focus target in the calling component, including while data is unavailable.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.EmptyState.Setup as EmptyStateSetup
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings exposing (Settings)


type alias Config msg =
    { locale : Locale
    , settings : Settings
    , onRetry : Maybe msg
    , onLoadMore : Maybe msg
    }


{-| With a title of the component's own for the empty state.
-}
view : Config msg -> String -> Remote (List a) -> (List a -> Html msg) -> List (Html msg)
view config emptyTitle =
    viewWith config [ EmptyState.title emptyTitle ]


{-| With the attributes of the empty state: the component's title first, then the
application's. The title that is drawn is the one that is announced.
-}
viewWith : Config msg -> List (EmptyState.Attribute msg) -> Remote (List a) -> (List a -> Html msg) -> List (Html msg)
viewWith config emptyAttributes remote render =
    let
        ( settled, freshness ) =
            Freshness.settle remote

        -- The status is the first node of every state; only its text comes and goes, so
        -- the empty message is announced as a change and not as an inserted region.
        announced =
            case settled of
                Remote.Loaded [] ->
                    EmptyStateSetup.titleText (EmptyStateSetup.configure emptyAttributes) |> Maybe.withDefault ""

                _ ->
                    ""

        status =
            Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ] [ Html.text announced ]

        body =
            case settled of
                Remote.Loaded items ->
                    if List.isEmpty items then
                        [ EmptyState.view (EmptyState.compact :: emptyAttributes), more config.locale config.onLoadMore ]

                    else
                        [ render items ]

                _ ->
                    RemoteView.view
                        ([ RemoteView.settings config.settings ]
                            ++ List.filterMap (Maybe.map RemoteView.onRetry) [ config.onRetry ]
                        )
                        settled
                        (always [])
    in
    [ Html.div
        [ Internal.cls [ "klar-remote-body", Freshness.className freshness ]
        , Freshness.busyAttr freshness
        ]
        -- klar-rules: verified the body div is the same element in every freshness (as wrap)
        (status :: Freshness.notice { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = False } freshness :: body)
    ]


empty : String -> Html msg
empty title =
    Html.div [ Attr.attribute "role" "status" ]
        [ EmptyState.view [ EmptyState.compact, EmptyState.title title ] ]


more : Locale -> Maybe msg -> Html msg
more locale onLoad =
    case onLoad of
        Just msg ->
            Html.div [ Internal.cls [ "klar-workbench__more" ] ]
                [ Button.view [ Button.small, Button.onClick msg ]
                    (Locale.pick locale { en = "Load more", nb = "Last flere" })
                ]

        Nothing ->
            Html.text ""
