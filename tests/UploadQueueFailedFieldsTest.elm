module UploadQueueFailedFieldsTest exposing (suite)

{-| `UploadQueue.failed` with a 422's field messages made the problem's explanation
(`Remote.withDetail`, as its docs show): they are shown one per line inside the
reason the row's buttons name.
-}

import Dict
import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.UploadQueue as Upload
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


type Msg
    = Picker Upload.Msg
    | Add
    | Remove Int


ids : Ids.Ids Int
ids =
    Ids.make { toKey = String.fromInt, fromKey = String.toInt }


view : List (Upload.Attribute Int Msg) -> Upload.Status -> Html Msg
view attributes status =
    Upload.view Picker
        attributes
        { label = "Invoices"
        , ids = ids
        , uploads = [ Upload.upload { id = 7, file = { name = "invoice.pdf", size = 1200, mime = "application/pdf" } } |> Upload.withStatus status ]
        , onAdd = always Add
        }
        (Upload.init "uploads")


rejectedProblem : Remote.Problem
rejectedProblem =
    Remote.problem Remote.validation
        |> Remote.withBody
            (Encode.object
                [ ( "fields"
                  , Encode.object
                        [ ( "date", Encode.string "The invoice date is in a closed period" )
                        , ( "total", Encode.string "The total does not match the lines" )
                        ]
                  )
                ]
            )


{-| The wiring of the `failed` docs.
-}
failedWithFields : Remote.Problem -> Upload.Status
failedWithFields problem =
    case Remote.extension "fields" (Decode.dict Decode.string) problem of
        Just fields ->
            if Dict.isEmpty fields then
                Upload.failed problem

            else
                Upload.failed (Remote.withDetail (String.join "\n" (Dict.values fields)) problem)

        Nothing ->
            Upload.failed problem


reason : List (Upload.Attribute Int Msg) -> Upload.Status -> Query.Single Msg
reason attributes status =
    view attributes status |> Query.fromHtml |> Query.find [ S.id "uploads-7-problem" ]


suite : Test
suite =
    describe "UploadQueue.failed with field messages"
        [ test "the messages are the explanation, one per line, inside the row's reason" <|
            \_ ->
                reason [] (failedWithFields rejectedProblem)
                    |> Query.find [ S.class "klar-upload-queue__detail" ]
                    |> Query.has [ S.text "The invoice date is in a closed period\nThe total does not match the lines" ]
        , test "the problem's title is still shown" <|
            \_ ->
                reason [] (failedWithFields rejectedProblem)
                    |> Query.has [ S.text "Failed: The request was rejected" ]
        , test "the row's buttons are described by the reason that holds the messages" <|
            \_ ->
                view [ Upload.onRemove Remove ] (failedWithFields rejectedProblem)
                    |> Query.fromHtml
                    |> Query.find [ S.id "uploads-7-remove" ]
                    |> Query.has [ S.attribute (Attr.attribute "aria-describedby" "uploads-7-problem") ]
        , test "without field messages the ready-made explanation stays" <|
            \_ ->
                reason [] (failedWithFields (Remote.problem Remote.validation))
                    |> Query.has [ S.text "The service did not accept what was sent" ]
        , test "Norwegian: the server's messages under the Norwegian title" <|
            \_ ->
                reason [ Upload.settings (Settings.withLocale Locale.nb Settings.default) ] (Upload.failed (Remote.withDetail "Datoen er i en lukket periode" rejectedProblem))
                    |> Expect.all
                        [ Query.has [ S.text "Feilet: Forespørselen ble avvist" ]
                        , Query.has [ S.text "Datoen er i en lukket periode" ]
                        ]
        ]
