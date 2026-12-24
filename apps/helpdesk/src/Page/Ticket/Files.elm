module Page.Ticket.Files exposing (view)

{-| The files of a message in the conversation (S41): pictures drawn in place, every other
file as a download link with its size.

A picture goes through `Markdown.view` with `imagesFrom []`, which draws images of this
server only; the address is built here from the file's id, never from what anyone wrote.

-}

import Api.Attachments as Attachments exposing (Attachment)
import Copy.Attach as Copy
import Html exposing (Html)
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Markdown as Markdown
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
            (List.map (picture settings) pictures
                ++ [ Layout.row [ Layout.gap 4, Layout.wrap ] (List.map (link settings) files) ]
            )


{-| The library has no image component: Markdown is the one that draws a picture.
KLAR GAP: no `Klar.Image` for a picture the application itself knows the address of.
-}
picture : Settings -> Attachment -> Html msg
picture settings file =
    Markdown.view [ Markdown.settings settings, Markdown.imagesFrom [] ]
        ("![" ++ String.filter (\c -> not (String.contains (String.fromChar c) "[]\\`*_!<>&")) file.name ++ "](" ++ Attachments.path file.id ++ ")")


link : Settings -> Attachment -> Html msg
link settings file =
    Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
        [ Link.view
            [ Link.standalone, Link.icon Icon.paperclip, Link.id ("attachment-" ++ String.fromInt file.id), Link.settings settings ]
            (Link.serverFile { url = Attachments.path file.id, fileName = file.name })
            file.name
        , Text.caption (Copy.sizeOf (Settings.locale settings) file.size)
        ]
