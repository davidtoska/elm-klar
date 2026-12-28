module UploadQueueAddImmediatelyTest exposing (suite)

{-| `UploadQueue.addImmediately`: chosen files go straight to `onAdd`. A test cannot
make a real browser `File` (the events here are plain JSON), so the decision is
proved on `Klar.UploadQueue.Pick` and the view is proved around it: nothing is
invented without real files, a rejected file stays staged with its reason,
and the live region counts the queue.
-}

import Expect
import File exposing (File)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.UploadQueue as Upload
import Klar.UploadQueue.Pick as Pick
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Msg
    = Picker Upload.Msg
    | Add (List File)


sample : Upload.FileInfo
sample =
    { name = "shelf.jpg", size = 1200, mime = "image/jpeg" }


view : List (Upload.Attribute Int Msg) -> List (Upload.Upload Int) -> Upload.State -> Html Msg
view attributes uploads state =
    Upload.view Picker attributes { label = "Delivery photos", ids = Ids.int, uploads = uploads, onAdd = Add } state


row : Int -> Upload.Status -> Upload.Upload Int
row id status =
    Upload.upload { id = id, file = { sample | name = "photo-" ++ String.fromInt id ++ ".jpg" } } |> Upload.withStatus status


liveRegion : Html Msg -> Query.Single Msg
liveRegion html =
    html |> Query.fromHtml |> Query.children [ S.attribute (Attr.attribute "role" "status") ] |> Query.first


pickMsg : List (Upload.Attribute Int Msg) -> List Upload.FileInfo -> Upload.State -> Result String Msg
pickMsg attributes incoming state =
    view attributes [] state
        |> Query.fromHtml
        |> Query.find [ S.tag "input", S.attribute (Attr.type_ "file") ]
        |> Event.simulate
            (Event.custom "change"
                (Encode.object
                    [ ( "target"
                      , Encode.object
                            [ ( "files"
                              , Encode.list
                                    (\file -> Encode.object [ ( "name", Encode.string file.name ), ( "size", Encode.int file.size ), ( "type", Encode.string file.mime ) ])
                                    incoming
                              )
                            ]
                      )
                    ]
                )
            )
        |> Event.toResult


staged : List (Upload.Attribute Int Msg) -> List Upload.FileInfo -> Upload.State
staged attributes incoming =
    case pickMsg attributes incoming (Upload.init "photos") of
        Ok (Picker inner) ->
            Upload.update inner (Upload.init "photos") |> Tuple.first

        _ ->
            Upload.init "photos"


dragEnter : List (Upload.Attribute Int Msg) -> Upload.State -> Upload.State
dragEnter attributes state =
    case
        view attributes [] state
            |> Query.fromHtml
            |> Query.find [ S.class "klar-filedrop__zone" ]
            |> Event.simulate (Event.custom "dragenter" (Encode.object [ ( "dataTransfer", Encode.object [ ( "types", Encode.list Encode.string [ "Files" ] ) ] ) ]))
            |> Event.toResult
    of
        Ok (Picker inner) ->
            Upload.update inner state |> Tuple.first

        _ ->
            state


addButton : List S.Selector
addButton =
    [ S.tag "button", S.containing [ S.text "Add files to queue" ] ]


suite : Test
suite =
    describe "UploadQueue.addImmediately"
        [ describe "When a staging change goes to onAdd"
            [ test "a ready choice of new files adds at once" <|
                \_ ->
                    Pick.addsAtOnce { before = { accepted = [], count = 0 }, after = { accepted = [ sample ], count = 1 }, ready = True } |> Expect.equal True
            , test "a batch that is not ready stays in staging" <|
                \_ ->
                    Pick.addsAtOnce { before = { accepted = [], count = 0 }, after = { accepted = [ sample ], count = 2 }, ready = False } |> Expect.equal False
            , test "removing a staged file never adds by itself" <|
                \_ ->
                    Pick.addsAtOnce { before = { accepted = [ sample ], count = 2 }, after = { accepted = [ sample ], count = 1 }, ready = True } |> Expect.equal False
            , test "a drag over the zone changes nothing and adds nothing" <|
                \_ ->
                    Pick.addsAtOnce { before = { accepted = [ sample ], count = 1 }, after = { accepted = [ sample ], count = 1 }, ready = True } |> Expect.equal False
            ]
        , describe "The view"
            [ test "the add button is hidden while staging is empty" <|
                \_ ->
                    view [ Upload.addImmediately ] [] (Upload.init "photos") |> Query.fromHtml |> Query.findAll addButton |> Query.count (Expect.equal 0)
            , test "without the attribute the add button waits while the queue has uploads" <|
                \_ ->
                    Expect.all
                        [ \_ -> view [] [ row 1 Upload.pending ] (Upload.init "photos") |> Query.fromHtml |> Query.findAll addButton |> Query.count (Expect.equal 1)
                        , \_ -> view [] [] (Upload.init "photos") |> Query.fromHtml |> Query.findAll addButton |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "a choice without real browser files goes to staging, nothing is invented" <|
                \_ ->
                    case pickMsg [ Upload.addImmediately ] [ sample ] (Upload.init "photos") of
                        Ok (Picker _) ->
                            Expect.pass

                        Ok (Add _) ->
                            Expect.fail "Expected staging, not onAdd"

                        Err message ->
                            Expect.fail message
            , test "a rejected file stays staged with its reason, with nothing for an add button to add" <|
                \_ ->
                    let
                        attributes =
                            [ Upload.addImmediately, Upload.maxSize 1199 ]

                        state =
                            staged attributes [ sample ]
                    in
                    Expect.all
                        [ \s -> Upload.rejected s |> List.length |> Expect.equal 1
                        , \s -> view attributes [] s |> Query.fromHtml |> Query.has [ S.text "File is too large (max 1.2\u{00A0}kB)" ]
                        , \s -> view attributes [] s |> Query.fromHtml |> Query.findAll addButton |> Query.count (Expect.equal 0)
                        ]
                        state
            , test "the add button goes away once the app clears the added staging" <|
                \_ ->
                    staged [ Upload.addImmediately, Upload.maxSize 1199 ] [ sample ]
                        |> Upload.clear
                        |> view [ Upload.addImmediately, Upload.maxSize 1199 ] [ row 1 Upload.pending ]
                        |> Query.fromHtml
                        |> Query.findAll addButton
                        |> Query.count (Expect.equal 0)
            , test "a drag lights the drop zone and clear (required in onAdd) ends it" <|
                \_ ->
                    let
                        dragged =
                            dragEnter [ Upload.addImmediately ] (Upload.init "photos")

                        lit state expectation =
                            view [ Upload.addImmediately ] [] state |> Query.fromHtml |> Query.findAll [ S.class "klar-filedrop--over" ] |> Query.count expectation
                    in
                    Expect.all
                        [ \_ -> lit dragged (Expect.equal 1)
                        , \_ -> lit (Upload.clear dragged) (Expect.equal 0)
                        ]
                        ()
            ]
        , describe "The live region counts the queue"
            [ test "several files" <|
                \_ ->
                    view [ Upload.addImmediately ] [ row 1 Upload.pending, row 2 (Upload.transferring { sent = 0, total = Just 1200 }), row 3 Upload.completed ] (Upload.init "photos")
                        |> liveRegion
                        |> Query.has [ S.text "3 files in the queue" ]
            , test "one file" <|
                \_ ->
                    view [ Upload.addImmediately ] [ row 1 (Upload.transferring { sent = 10, total = Just 1200 }) ] (Upload.init "photos")
                        |> liveRegion
                        |> Query.has [ S.text "1 file in the queue" ]
            , test "in Norwegian" <|
                \_ ->
                    view [ Upload.addImmediately, Upload.settings (Settings.default |> Settings.withLocale Locale.nb) ] [ row 1 Upload.pending, row 2 Upload.pending ] (Upload.init "photos")
                        |> liveRegion
                        |> Query.has [ S.text "2 filer i køen" ]
            , test "a failure is still said first" <|
                \_ ->
                    view [ Upload.addImmediately ] [ row 1 Upload.pending, row 2 (Upload.failed (Remote.problem Remote.network)) ] (Upload.init "photos")
                        |> liveRegion
                        |> Query.has [ S.text "photo-2.jpg: Failed" ]
            , test "an arrival is heard while a failure is said" <|
                \_ ->
                    view [ Upload.addImmediately ] [ row 1 (Upload.failed (Remote.problem Remote.network)), row 2 Upload.pending ] (Upload.init "photos")
                        |> liveRegion
                        |> Query.has [ S.text "photo-1.jpg: Failed", S.text ". 2 files in the queue" ]
            , test "all completed is still said" <|
                \_ ->
                    view [ Upload.addImmediately ] [ row 1 Upload.completed ] (Upload.init "photos")
                        |> liveRegion
                        |> Query.has [ S.text "All files completed (1)" ]
            , test "without the attribute the count is not said" <|
                \_ ->
                    view [] [ row 1 Upload.pending ] (Upload.init "photos")
                        |> liveRegion
                        |> Query.hasNot [ S.text "in the queue" ]
            ]
        ]
