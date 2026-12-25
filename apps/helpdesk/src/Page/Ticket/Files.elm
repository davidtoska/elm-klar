module Page.Ticket.Files exposing (view)

{-| The files of a message in the conversation (S41): pictures drawn in place, every other
file as a download link with its size.

The address of a picture is built here from the file's id, never from what anyone wrote.

-}

import Api.Attachments as Attachments exposing (Attachment)
import Copy.Attach as Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text


view : Settings -> List Attachment -> Html msg
view settings files =
    if List.isEmpty files then
        Html.text ""

    else
        let
            pictures =
                List.filter (\f -> String.startsWith "image/" f.mime) files
        in
        Layout.stack [ Layout.gap 2 ]
            (List.map picture pictures
                ++ [ Layout.row [ Layout.gap 4, Layout.wrap ] (List.map (link settings) files) ]
            )


{-| In a row of its own, so that a small picture keeps its size and a large one shrinks to the message.
-}
picture : Attachment -> Html msg
picture file =
    Layout.row [] [ Html.img [ Attr.src (Attachments.path file.id), Attr.alt file.name ] [] ]


link : Settings -> Attachment -> Html msg
link settings file =
    Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
        [ Link.view
            [ Link.standalone, Link.icon Icon.paperclip, Link.id ("attachment-" ++ String.fromInt file.id), Link.settings settings ]
            (Link.serverFile { url = Attachments.path file.id, fileName = file.name })
            file.name
        , Text.caption (Copy.sizeOf (Settings.locale settings) file.size)
        ]
