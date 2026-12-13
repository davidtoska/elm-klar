module UploadQueueRetryAllTest exposing (suite)

import Expect
import File exposing (File)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.UploadQueue as Upload
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Msg
    = Picker Upload.Msg
    | Add (List File)
    | Retry Int
    | Remove Int
    | RetryAll


ids : Ids.Ids Int
ids =
    Ids.make { toKey = String.fromInt, fromKey = String.toInt }


file : Upload.FileInfo
file =
    { name = "order.pdf", size = 1200, mime = "application/pdf" }


failedEntry : Int -> Upload.Upload Int
failedEntry id =
    Upload.upload { id = id, file = file } |> Upload.withStatus (Upload.failed (Remote.problem Remote.network))


view : List (Upload.Attribute Int Msg) -> List (Upload.Upload Int) -> Html Msg
view attributes uploads =
    Upload.view Picker attributes { label = "Order uploads", ids = ids, uploads = uploads, onAdd = Add } (Upload.init "uploads")


tryAll : String -> Query.Single Msg -> Expect.Expectation
tryAll label =
    Query.findAll [ S.tag "button", S.containing [ S.text label ] ] >> Query.count (Expect.equal 1)


noTryAll : String -> Query.Single Msg -> Expect.Expectation
noTryAll label =
    Query.findAll [ S.tag "button", S.containing [ S.text label ] ] >> Query.count (Expect.equal 0)


suite : Test
suite =
    describe "UploadQueue failure ids and retry all"
        [ test "a failed row's reason and buttons have stable ids" <|
            \_ ->
                view [ Upload.onRetry Retry, Upload.onRemove Remove ] [ failedEntry 7 ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.id "uploads-7-problem" ] >> Query.has [ S.text "Failed" ]
                        , Query.find [ S.id "uploads-7-retry" ] >> Query.has [ S.attribute (Attr.attribute "aria-describedby" "uploads-7-problem") ]
                        , Query.find [ S.id "uploads-7-remove" ] >> Query.has [ S.attribute (Attr.attribute "aria-describedby" "uploads-7-problem") ]
                        ]
        , test "buttons of rows that did not fail do not point at a reason" <|
            \_ ->
                view [ Upload.onRemove Remove ] [ Upload.upload { id = 3, file = file } |> Upload.withStatus Upload.completed ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.id "uploads-3-remove" ] >> Query.hasNot [ S.attribute (Attr.attribute "aria-describedby" "uploads-3-problem") ]
                        , Query.findAll [ S.id "uploads-3-problem" ] >> Query.count (Expect.equal 0)
                        ]
        , test "try all again is shown with onRetryAll and two failures, in English" <|
            \_ ->
                view [ Upload.onRetryAll RetryAll ] [ failedEntry 1, failedEntry 2 ]
                    |> Query.fromHtml
                    |> tryAll "Try all again"
        , test "try all again is shown in Norwegian Bokmal" <|
            \_ ->
                view [ Upload.onRetryAll RetryAll, Upload.settings (Settings.withLocale Locale.nb Settings.default) ] [ failedEntry 1, failedEntry 2 ]
                    |> Query.fromHtml
                    |> tryAll "Prøv alle på nytt"
        , test "it is not shown without onRetryAll" <|
            \_ ->
                view [] [ failedEntry 1, failedEntry 2 ] |> Query.fromHtml |> noTryAll "Try all again"
        , test "it is not shown for fewer than two failures" <|
            \_ ->
                view [ Upload.onRetryAll RetryAll ] [ failedEntry 1, Upload.upload { id = 2, file = file } ]
                    |> Query.fromHtml
                    |> noTryAll "Try all again"
        , test "clicking it sends the message" <|
            \_ ->
                view [ Upload.onRetryAll RetryAll ] [ failedEntry 1, failedEntry 2 ]
                    |> Query.fromHtml
                    |> Query.find [ S.tag "button", S.containing [ S.text "Try all again" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect RetryAll
        ]
