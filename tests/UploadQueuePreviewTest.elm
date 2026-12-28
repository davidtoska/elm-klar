module UploadQueuePreviewTest exposing (suite)

{-| Klar.UploadQueue.withPreview: a thumbnail in the row, decorative, no JavaScript.
-}

import Expect
import File exposing (File)
import Html.Attributes as Attr
import Klar.Ids as Ids
import Klar.UploadQueue as Upload
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


ids : Ids.Ids Int
ids =
    Ids.make { toKey = String.fromInt, fromKey = String.toInt }


queue : List (Upload.Upload Int) -> Query.Single (List File)
queue uploads =
    Upload.view (\_ -> [])
        []
        { label = "Uploads", ids = ids, uploads = uploads, onAdd = identity }
        (Upload.init "uploads")
        |> Query.fromHtml


photo : Upload.Upload Int
photo =
    Upload.upload { id = 1, file = { name = "shelf.png", size = 2000, mime = "image/png" } }


suite : Test
suite =
    describe "UploadQueue image preview"
        [ test "a row with a preview URL shows one image with that source" <|
            \_ ->
                queue [ photo |> Upload.withPreview "blob:shelf" ]
                    |> Query.findAll [ S.tag "img" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ S.attribute (Attr.src "blob:shelf"), S.class "klar-upload-queue__preview" ]
                        ]
        , test "the image is decorative: the file name is already in the row" <|
            \_ ->
                queue [ photo |> Upload.withPreview "blob:shelf" ]
                    |> Query.find [ S.tag "img" ]
                    |> Query.has [ S.attribute (Attr.alt "") ]
        , test "the file name is still shown as text" <|
            \_ ->
                queue [ photo |> Upload.withPreview "blob:shelf" ]
                    |> Query.find [ S.class "klar-upload-queue__name" ]
                    |> Query.has [ S.text "shelf.png" ]
        , test "without a preview the row has no image" <|
            \_ ->
                queue [ photo ]
                    |> Query.findAll [ S.tag "img" ]
                    |> Query.count (Expect.equal 0)
        , test "a blank URL is no preview" <|
            \_ ->
                queue [ photo |> Upload.withPreview "  " ]
                    |> Query.findAll [ S.tag "img" ]
                    |> Query.count (Expect.equal 0)
        , test "the last preview wins" <|
            \_ ->
                queue [ photo |> Upload.withPreview "blob:one" |> Upload.withPreview "blob:two" ]
                    |> Query.find [ S.tag "img" ]
                    |> Query.has [ S.attribute (Attr.src "blob:two") ]
        , test "the preview stays through status changes" <|
            \_ ->
                queue [ photo |> Upload.withPreview "blob:shelf" |> Upload.withStatus Upload.completed ]
                    |> Query.find [ S.tag "img" ]
                    |> Query.has [ S.attribute (Attr.src "blob:shelf") ]
        , test "only the rows with a preview get an image" <|
            \_ ->
                queue
                    [ photo |> Upload.withPreview "blob:shelf"
                    , Upload.upload { id = 2, file = { name = "notes.pdf", size = 10, mime = "application/pdf" } }
                    ]
                    |> Query.findAll [ S.tag "img" ]
                    |> Query.count (Expect.equal 1)
        ]
