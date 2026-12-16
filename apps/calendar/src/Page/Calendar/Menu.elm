module Page.Calendar.Menu exposing (items)

{-| The context menu of an agenda row: Open, Reply (for an invitation) and Delete (for
an event the person may change). The menu key and a right-click both open it.
-}

import Gcal exposing (ResponseStatus(..))
import Klar.Icon as Icon
import Klar.Menu as Menu
import Occurrence exposing (Occurrence)


items :
    { open : Occurrence -> msg
    , openPage : Occurrence -> msg
    , reply : Occurrence -> ResponseStatus -> msg
    , delete : Occurrence -> msg
    }
    -> Occurrence
    -> List (Menu.Item msg)
items config occ =
    let
        invited =
            occ.served |> Maybe.map .invited |> Maybe.withDefault False

        organiser =
            case Gcal.selfAttendee occ.event of
                Just a ->
                    a.organizer

                Nothing ->
                    True

        reply label status =
            Menu.item label (config.reply occ status)
    in
    [ Menu.item "Open" (config.open occ) |> Menu.withIcon Icon.externalLink
    , Menu.item "Open event page" (config.openPage occ) |> Menu.withIcon Icon.fileText
    ]
        ++ (if invited && not organiser then
                [ Menu.separator
                , Menu.heading "Reply"
                , reply "Yes" Accepted
                , reply "Maybe" Tentative
                , reply "No" Declined
                ]

            else
                []
           )
        ++ (if Gcal.canEdit occ.calendar && not (invited && not organiser) && not (Occurrence.isHoliday occ) then
                [ Menu.separator
                , Menu.item "Delete" (config.delete occ) |> Menu.danger |> Menu.withIcon Icon.trash
                ]

            else
                []
           )
