module Ui.Detail exposing (card, frame, headingUntil, money, none, yesNo)

{-| The frame every detail page of Fleet shares: a `PageHeader` (back link, title, badges,
actions by permission) over the page's cards or tabs. SPEC.md "How a detail page is built here"
says how the pages use it.
-}

import Context exposing (Context)
import Copy.OrderPage as Words
import Html exposing (Html)
import Klar.Card as Card
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Text as Text


{-| The header and the body. The title is the record's own number or name; the actions are
already filtered by the caller's permissions.
-}
frame :
    { back : { href : String, label : String }
    , title : String
    , badges : List (Html msg)
    , actions : List (Html msg)
    }
    -> List (Html msg)
    -> Html msg
frame header body =
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title header.title
            , PageHeader.backLink header.back
            , PageHeader.badges header.badges
            , PageHeader.actions header.actions
            ]
            :: body
        )


{-| The heading of a print document that is not there: a refusal or a missing record still says
which page it is. The loaded document draws its own.
-}
headingUntil : Remote a -> String -> List (Html msg)
headingUntil remote title =
    case Remote.toMaybe remote of
        Nothing ->
            [ Text.title title ]

        Just _ ->
            []


{-| A titled card of facts or a list.
-}
card : Context -> String -> List (Html msg) -> Html msg
card ctx title body =
    Card.view [ Card.title title, Card.headingLevel 2 ] body


{-| Money from the server's minor units (øre), in the language of the page.
-}
money : Context -> Int -> String
money ctx minor =
    Format.currency ctx.locale "NOK" 2 (toFloat minor / 100)


yesNo : Context -> Bool -> String
yesNo ctx flag =
    if flag then
        Words.yes ctx.locale

    else
        Words.no ctx.locale


none : Context -> String
none ctx =
    Words.fact ctx.locale "none"
