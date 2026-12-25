module Page.Ticket.ReplyBox exposing (view)

{-| The reply box of a ticket, or on a merged ticket the alert that says where it went. A box
that somebody is writing in never goes away: the text would be lost, and the keys of the rest of
the sentence would act on the page.
-}

import Api.Tickets as Api
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.Settings exposing (Settings)
import Page.Ticket.Banner as Banner
import Page.Ticket.Composer as Composer


view : Settings -> (Composer.Msg -> msg) -> List Api.Macro -> Composer.State -> Api.Detail -> Html msg
view settings toMsg macros composer detail =
    -- The same two places in every state, so that the box is never drawn anew.
    Layout.stack [ Layout.gap 4 ]
        [ if detail.ticket.mergedInto == Nothing then
            Html.text ""

          else
            Banner.merged settings detail.ticket.mergedInto
        , if detail.ticket.mergedInto == Nothing || Composer.isInUse composer then
            Composer.view { settings = settings, toMsg = toMsg, detail = detail, macros = macros } composer

          else
            Html.text ""
        ]
