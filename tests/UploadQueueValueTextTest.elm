module UploadQueueValueTextTest exposing (suite)

{-| Audit 17: the progress bar speaks "45%, 2.1 MB of 4.6 MB", in the locale.
-}

import File exposing (File)
import Html.Attributes as Attr
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.UploadQueue as Upload
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


ids : Ids.Ids Int
ids =
    Ids.make { toKey = String.fromInt, fromKey = String.toInt }


bar : Upload.Status -> Query.Single (List File)
bar status =
    Upload.view (\_ -> [])
        [ Upload.settings (Settings.withLocale Locale.nb Settings.default) ]
        { label = "Uploads"
        , ids = ids
        , uploads = [ Upload.upload { id = 1, file = { name = "scan.pdf", size = 4600000, mime = "application/pdf" } } |> Upload.withStatus status ]
        , onAdd = identity
        }
        (Upload.init "uploads")
        |> Query.fromHtml
        |> Query.find [ S.class "klar-upload-queue__item" ]
        |> Query.find [ S.tag "progress" ]


english : Upload.Status -> Query.Single (List File)
english status =
    Upload.view (\_ -> [])
        []
        { label = "Uploads"
        , ids = ids
        , uploads = [ Upload.upload { id = 1, file = { name = "scan.pdf", size = 4600000, mime = "application/pdf" } } |> Upload.withStatus status ]
        , onAdd = identity
        }
        (Upload.init "uploads")
        |> Query.fromHtml
        |> Query.find [ S.class "klar-upload-queue__item" ]
        |> Query.find [ S.tag "progress" ]


suite : Test
suite =
    describe "UploadQueue progress value text"
        [ test "percent rounded down with sent of total bytes" <|
            \_ ->
                english (Upload.transferring { sent = 2100000, total = Just 4600000 })
                    |> Query.has [ S.attribute (Attr.attribute "aria-valuetext" ("45%, " ++ Format.bytes Locale.en 2100000 ++ " of " ++ Format.bytes Locale.en 4600000)) ]
        , test "Norwegian uses its number format and word" <|
            \_ ->
                bar (Upload.transferring { sent = 2100000, total = Just 4600000 })
                    |> Query.has [ S.attribute (Attr.attribute "aria-valuetext" (Format.percent Locale.nb 0 0.45 ++ ", " ++ Format.bytes Locale.nb 2100000 ++ " av " ++ Format.bytes Locale.nb 4600000)) ]
        , test "an unknown total says only what was sent" <|
            \_ ->
                english (Upload.transferring { sent = 2100000, total = Nothing })
                    |> Query.has [ S.attribute (Attr.attribute "aria-valuetext" (Format.bytes Locale.en 2100000 ++ " sent")) ]
        ]
