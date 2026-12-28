module Page.Gallery.DataDisplay.Indicators exposing (view)

{-| The indicator section: counts and dots on the corner of buttons, avatars and links.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Indicator as Indicator
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme exposing (Size(..), Tone(..))
import Showcase.Config as Config
import Showcase.Doc as Doc


view : Config.Config -> Locale -> Html msg
view playground locale =
    let
        settings =
            Indicator.settings (Settings.withLocale locale Settings.default)

        labelled caption content =
            Layout.stack [ Layout.gap 2, Layout.alignCenter ] [ content, Text.caption caption ]

        bell describedBy =
            Button.iconOnly
                [ Button.secondary
                , Button.htmlAttrs [ Attr.attribute "aria-describedby" describedBy ]
                ]
                Icon.bell
                "Notifications"
    in
    Doc.configuredSection playground
        [ "Indicator" ]
        "Indicators"
        "A count or a dot on a corner of another element: unread notifications on a bell, new items on a menu entry, a change on an avatar. The mark is hidden from screen readers and said in words instead (“3 new”), in the language of the settings or in your own label."
        [ Doc.configuredExample playground
            [ "Indicator" ]
            { title = "Counts on an icon button"
            , description = Just "A count above max shows as “99+”, screen readers get the exact number. A count of zero shows no mark, but the button stays the same element, so it keeps its focus. The button points at the indicator's text with aria-describedby, so Tab reads “Notifications, button, 3 new”."
            , code = Just """Indicator.count
    [ Indicator.id "bell-unread", Indicator.settings model.settings ]
    model.unread
    (Button.iconOnly
        [ Button.htmlAttrs [ Html.Attributes.attribute "aria-describedby" "bell-unread" ] ]
        Icon.bell
        "Notifications"
    )

Indicator.count [ Indicator.tone Primary, Indicator.max 9 ] 12 button

Indicator.count [ Indicator.showZero, Indicator.tone Neutral ] 0 button"""
            }
            (Layout.row [ Layout.gap 6, Layout.wrap, Layout.alignEnd ]
                [ labelled "3" (Indicator.count [ Indicator.id "gallery-bell-3", settings ] 3 (bell "gallery-bell-3"))
                , labelled "128" (Indicator.count [ Indicator.id "gallery-bell-128", settings ] 128 (bell "gallery-bell-128"))
                , labelled "max 9" (Indicator.count [ Indicator.id "gallery-bell-max", Indicator.tone Primary, Indicator.max 9, settings ] 12 (bell "gallery-bell-max"))
                , labelled "0" (Indicator.count [ Indicator.id "gallery-bell-0", settings ] 0 (bell "gallery-bell-0"))
                , labelled "showZero" (Indicator.count [ Indicator.id "gallery-bell-zero", Indicator.showZero, Indicator.tone Neutral, settings ] 0 (bell "gallery-bell-zero"))
                ]
            )
        , Doc.configuredExample playground
            [ "Indicator" ]
            { title = "Dots, corners and pulse"
            , description = Just "A dot says “something new” without a number. round pulls the mark onto the edge of a round element. pulse is for something going on right now, and it stands still when the user asks for reduced motion."
            , code = Just """Indicator.dot [ Indicator.round, Indicator.tone Success ] True (Avatar.view [] "Ada Lovelace")

Indicator.dot [ Indicator.bottom, Indicator.round ] True avatar

Indicator.dot [ Indicator.pulse, Indicator.tone Primary, Indicator.ariaLabel "Import running" ] model.importing button"""
            }
            (Layout.row [ Layout.gap 6, Layout.wrap, Layout.alignEnd ]
                [ labelled "Top end" (Indicator.dot [ Indicator.round, Indicator.tone Success, settings ] True (Avatar.view [ Avatar.size Large ] "Ada Lovelace"))
                , labelled "Bottom end" (Indicator.dot [ Indicator.round, Indicator.bottom, settings ] True (Avatar.view [ Avatar.size Large ] "Grace Hopper"))
                , labelled "Top start" (Indicator.dot [ Indicator.round, Indicator.start, Indicator.tone Warning, settings ] True (Avatar.view [ Avatar.size Large ] "Alan Turing"))
                , labelled "Square box"
                    (Indicator.dot [ Indicator.tone Primary, settings ]
                        True
                        (Avatar.view [ Avatar.size Large, Avatar.square, Avatar.icon Icon.building ] "Rotterdam Hub")
                    )
                , labelled "Pulse"
                    (Indicator.dot [ Indicator.pulse, Indicator.tone Primary, Indicator.ariaLabel "Import running", Indicator.id "gallery-import" ]
                        True
                        (Button.view [ Button.htmlAttrs [ Attr.attribute "aria-describedby" "gallery-import" ] ] "Imports")
                    )
                , labelled "Off" (Indicator.dot [ settings ] False (Button.view [] "Orders"))
                ]
            )
        ]
