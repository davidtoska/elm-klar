module UploadQueueTotalTest exposing (suite)

{-| The queue-wide progress bar: role, value attributes and a spoken "12 MB of 40 MB".
-}

import Expect
import File exposing (File)
import Html.Attributes as Attr
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Locale as Locale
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


file : Int -> Int -> Upload.Upload Int
file id size =
    Upload.upload { id = id, file = { name = "f" ++ String.fromInt id ++ ".pdf", size = size, mime = "application/pdf" } }


suite : Test
suite =
    describe "UploadQueue overall progress"
        [ test "a progressbar with value attributes and a spoken total" <|
            \_ ->
                queue
                    [ file 1 30000000 |> Upload.withStatus (Upload.transferring { sent = 12000000, total = Just 30000000 })
                    , file 2 10000000
                    ]
                    |> Query.find [ S.attribute (Attr.attribute "role" "progressbar"), S.class "klar-upload-queue__progress--total" ]
                    |> Query.has
                        [ S.attribute (Attr.attribute "aria-valuenow" "12000000")
                        , S.attribute (Attr.attribute "aria-valuemin" "0")
                        , S.attribute (Attr.attribute "aria-valuemax" "40000000")
                        , S.attribute (Attr.attribute "aria-valuetext" (Format.bytes Locale.en 12000000 ++ " of " ++ Format.bytes Locale.en 40000000))
                        , S.attribute (Attr.attribute "aria-label" "All files")
                        ]
        , test "no bar when no bytes are expected" <|
            \_ ->
                queue []
                    |> Query.findAll [ S.class "klar-upload-queue__progress--total" ]
                    |> Query.count (Expect.equal 0)
        ]
