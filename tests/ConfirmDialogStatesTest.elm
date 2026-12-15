module ConfirmDialogStatesTest exposing (suite)

{-| The life of the request a `ConfirmDialog` guards, in both languages (audit 17,
overlays): while busy the confirm button shows it is busy, the dialog announces
`aria-busy` and nothing closes it; a failure is announced and shown with "Try
again" in the language of `settings`, and the dialog can be dismissed again.
-}

import Expect
import Html.Attributes
import Json.Encode as Encode
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = DialogMsg ConfirmDialog.Msg
    | Confirmed
    | Canceled


opened : ConfirmDialog.State
opened =
    ConfirmDialog.init "delete" |> ConfirmDialog.open "" |> Tuple.first


failure : Remote.Problem
failure =
    Remote.problem Remote.network


draw : Locale -> ConfirmDialog.State -> Query.Single Msg
draw locale state =
    Overlay.host
        { attributes = []
        , page = []
        , overlays =
            [ ConfirmDialog.view DialogMsg
                [ ConfirmDialog.onConfirm Confirmed
                , ConfirmDialog.onCancel Canceled
                , ConfirmDialog.settings (Settings.withLocale locale Settings.default)
                ]
                state
                "Delete order?"
            ]
        }
        |> Query.fromHtml


{-| The dialog without `onCancel`: it closes itself, through its own messages.
-}
drawSelfClosing : ConfirmDialog.State -> Query.Single Msg
drawSelfClosing state =
    Overlay.host
        { attributes = []
        , page = []
        , overlays = [ ConfirmDialog.view DialogMsg [ ConfirmDialog.onConfirm Confirmed ] state "Delete order?" ]
        }
        |> Query.fromHtml


drawWith : List (ConfirmDialog.Attribute Msg) -> ConfirmDialog.State -> Query.Single Msg
drawWith attributes state =
    Overlay.host
        { attributes = []
        , page = []
        , overlays = [ ConfirmDialog.view DialogMsg (ConfirmDialog.onConfirm Confirmed :: attributes) state "Cancel subscription?" ]
        }
        |> Query.fromHtml


attr : String -> String -> Selector.Selector
attr name value =
    Selector.attribute (Html.Attributes.attribute name value)


escapeOn : Query.Single Msg -> Result String Msg
escapeOn html =
    html
        |> Query.find [ Selector.id "delete" ]
        |> Event.simulate
            (Event.custom "keydown"
                (Encode.object
                    [ ( "key", Encode.string "Escape" )
                    , ( "ctrlKey", Encode.bool False )
                    , ( "metaKey", Encode.bool False )
                    , ( "shiftKey", Encode.bool False )
                    , ( "altKey", Encode.bool False )
                    , ( "target", Encode.object [ ( "id", Encode.string "delete" ) ] )
                    ]
                )
            )
        |> Event.toResult


suite : Test
suite =
    describe "ConfirmDialog: busy and failed"
        [ describe "the cancel label"
            [ test "cancelLabel sets the dismiss button text next to a confirm label that says Cancel" <|
                \_ ->
                    drawWith [ ConfirmDialog.confirmLabel "Cancel subscription", ConfirmDialog.cancelLabel "Keep" ] opened
                        |> Expect.all
                            [ Query.find [ Selector.id "delete-cancel" ] >> Query.has [ Selector.text "Keep" ]
                            , Query.find [ Selector.id "delete-confirm" ] >> Query.has [ Selector.text "Cancel subscription" ]
                            ]
            , test "the default is the locale text" <|
                \_ ->
                    Expect.all
                        [ \_ -> draw Locale.en opened |> Query.find [ Selector.id "delete-cancel" ] |> Query.has [ Selector.text "Cancel" ]
                        , \_ -> draw Locale.nb opened |> Query.find [ Selector.id "delete-cancel" ] |> Query.has [ Selector.text "Avbryt" ]
                        ]
                        ()
            ]
        , describe "while the request runs"
            [ test "the confirm button is busy and the dialog says so" <|
                \_ ->
                    draw Locale.en (ConfirmDialog.setBusy opened)
                        |> Expect.all
                            [ Query.find [ Selector.id "delete-confirm" ] >> Query.has [ attr "aria-busy" "true" ]
                            , Query.find [ Selector.id "delete" ] >> Query.has [ attr "aria-busy" "true" ]
                            ]
            , test "Escape does nothing" <|
                \_ ->
                    draw Locale.en (ConfirmDialog.setBusy opened)
                        |> escapeOn
                        |> Expect.err
            , test "the close and cancel buttons send nothing" <|
                \_ ->
                    draw Locale.en (ConfirmDialog.setBusy opened)
                        |> Expect.all
                            [ Query.find [ Selector.id "delete-close" ] >> Event.simulate Event.click >> Event.toResult >> Expect.err
                            , Query.find [ Selector.id "delete-cancel" ] >> Event.simulate Event.click >> Event.toResult >> Expect.err
                            ]
            ]
        , describe "the request ends in exactly two ways"
            [ test "done: close ends busy and closes the dialog" <|
                \_ ->
                    ConfirmDialog.setBusy opened
                        |> ConfirmDialog.close
                        |> Tuple.first
                        |> Expect.all
                            [ ConfirmDialog.isBusy >> Expect.equal False
                            , ConfirmDialog.isOpen >> Expect.equal False
                            , ConfirmDialog.problem >> Expect.equal Nothing
                            ]
            , test "the next opening after a done request starts idle" <|
                \_ ->
                    ConfirmDialog.setBusy opened
                        |> ConfirmDialog.close
                        |> Tuple.first
                        |> ConfirmDialog.open ""
                        |> Tuple.first
                        |> Expect.all
                            [ ConfirmDialog.isBusy >> Expect.equal False
                            , ConfirmDialog.isOpen >> Expect.equal True
                            ]
            , test "failed: setFailed ends busy and keeps the dialog open with the problem" <|
                \_ ->
                    ConfirmDialog.setBusy opened
                        |> ConfirmDialog.setFailed failure
                        |> Expect.all
                            [ ConfirmDialog.isBusy >> Expect.equal False
                            , ConfirmDialog.isOpen >> Expect.equal True
                            , ConfirmDialog.problem >> Expect.equal (Just failure)
                            ]
            , test "a built-in cancel sent before the dialog was drawn busy is ignored" <|
                \_ ->
                    case drawSelfClosing opened |> Query.find [ Selector.id "delete-cancel" ] |> Event.simulate Event.click |> Event.toResult of
                        Ok (DialogMsg inner) ->
                            ConfirmDialog.setBusy opened
                                |> ConfirmDialog.update inner
                                |> Tuple.first
                                |> Expect.all
                                    [ ConfirmDialog.isOpen >> Expect.equal True
                                    , ConfirmDialog.isBusy >> Expect.equal True
                                    ]

                        other ->
                            Expect.fail ("expected a dialog message, got " ++ Debug.toString other)
            , test "an Escape sent before the dialog was drawn busy is ignored" <|
                \_ ->
                    case drawSelfClosing opened |> escapeOn of
                        Ok (DialogMsg inner) ->
                            ConfirmDialog.setBusy opened
                                |> ConfirmDialog.update inner
                                |> Tuple.first
                                |> Expect.all
                                    [ ConfirmDialog.isOpen >> Expect.equal True
                                    , ConfirmDialog.isBusy >> Expect.equal True
                                    ]

                        other ->
                            Expect.fail ("expected a dialog message, got " ++ Debug.toString other)
            , test "the same built-in cancel closes an idle dialog" <|
                \_ ->
                    case drawSelfClosing opened |> Query.find [ Selector.id "delete-cancel" ] |> Event.simulate Event.click |> Event.toResult of
                        Ok (DialogMsg inner) ->
                            ConfirmDialog.update inner opened
                                |> Tuple.first
                                |> ConfirmDialog.isOpen
                                |> Expect.equal False

                        other ->
                            Expect.fail ("expected a dialog message, got " ++ Debug.toString other)
            , test "clearFailure does not end a running request" <|
                \_ ->
                    ConfirmDialog.setBusy opened
                        |> ConfirmDialog.clearFailure
                        |> ConfirmDialog.isBusy
                        |> Expect.equal True
            ]
        , describe "after a failure"
            [ test "Escape cancels again" <|
                \_ ->
                    draw Locale.en (ConfirmDialog.setFailed failure opened)
                        |> escapeOn
                        |> Expect.equal (Ok Canceled)
            , test "the failure is announced in English" <|
                \_ ->
                    draw Locale.en (ConfirmDialog.setFailed failure opened)
                        |> Query.find [ attr "role" "alert" ]
                        |> Query.has [ Selector.text (Remote.title Locale.en failure) ]
            , test "and in Norwegian, with the buttons in Norwegian" <|
                \_ ->
                    draw Locale.nb (ConfirmDialog.setFailed failure opened)
                        |> Expect.all
                            [ Query.find [ attr "role" "alert" ] >> Query.has [ Selector.text (Remote.title Locale.nb failure) ]
                            , Query.has [ Selector.tag "button", Selector.containing [ Selector.text "Prøv igjen" ] ]
                            , Query.find [ Selector.id "delete-cancel" ] >> Query.has [ Selector.text "Avbryt" ]
                            , Query.find [ Selector.id "delete-confirm" ] >> Query.has [ Selector.text "Bekreft" ]
                            , Query.find [ Selector.id "delete-close" ] >> Query.has [ attr "aria-label" "Lukk" ]
                            ]
            , test "Try again in English sends the confirmation again" <|
                \_ ->
                    draw Locale.en (ConfirmDialog.setFailed failure opened)
                        |> Query.find [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ]
                        |> Event.simulate Event.click
                        |> Event.toResult
                        |> Expect.equal (Ok Confirmed)
            , test "setBusy again ends the failure" <|
                \_ ->
                    ConfirmDialog.setFailed failure opened
                        |> ConfirmDialog.setBusy
                        |> Expect.all
                            [ ConfirmDialog.isBusy >> Expect.equal True
                            , ConfirmDialog.problem >> Expect.equal Nothing
                            ]
            , test "the alert region is drawn before any failure, so the failure is announced" <|
                \_ ->
                    draw Locale.en opened
                        |> Query.find [ attr "role" "alert" ]
                        |> Query.hasNot [ Selector.text (Remote.title Locale.en failure) ]
            ]
        ]
