module FormDialogTest exposing (suite)

import Expect
import Klar.Form as Form
import Klar.Form.Dialog as Dialog
import Klar.Form.Spec as Spec
import Klar.Locale as Locale
import Klar.Overlay as Overlay
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Fields =
    { name : Form.Field String }


type alias Values =
    { name : String }


sampleForm : Form.Form () Fields Values
sampleForm =
    Spec.define "sample" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.build


suite : Test
suite =
    describe "Klar.Form.Dialog"
        [ test "init starts closed, idle, and clean" <|
            \_ ->
                let
                    state =
                        Dialog.init "edit-customer" sampleForm
                in
                Expect.all
                    [ \_ -> Expect.equal False (Dialog.isOpen state)
                    , \_ -> Expect.equal False (Dialog.isBusy state)
                    , \_ -> Expect.equal False (Dialog.isDirty state)
                    ]
                    ()
        , test "open marks dialog open and close closes it" <|
            \_ ->
                let
                    ( opened, _ ) =
                        Dialog.init "edit-customer" sampleForm
                            |> Dialog.open "open-btn" (Form.init sampleForm)

                    ( closed, _ ) =
                        Dialog.close opened
                in
                Expect.all
                    [ \_ -> Expect.equal True (Dialog.isOpen opened)
                    , \_ -> Expect.equal False (Dialog.isOpen closed)
                    ]
                    ()
        , test "initDrawer and reset keep dialog closed with fresh form state" <|
            \_ ->
                let
                    opened =
                        Dialog.initDrawer "edit-drawer" sampleForm
                            |> Dialog.open "open-btn" (Form.init sampleForm)
                            |> Tuple.first

                    resetState =
                        Dialog.reset sampleForm opened
                in
                Expect.all
                    [ \_ -> Expect.equal True (Dialog.isOpen opened)
                    , \_ -> Expect.equal False (Dialog.isOpen resetState)
                    , \_ -> Expect.equal False (Dialog.isBusy resetState)
                    ]
                    ()
        , test "view emits localized modal overlays with cancel and save buttons" <|
            \_ ->
                let
                    ( opened, _ ) =
                        Dialog.init "dlg" sampleForm
                            |> Dialog.open "opener" (Form.init sampleForm)

                    html =
                        Dialog.view identity
                            [ Dialog.title "Edit"
                            , Dialog.intro "Update record."
                            , Dialog.settings (Settings.withLocale Locale.nb Settings.default)
                            ]
                            sampleForm
                            (\v -> [ Form.textInput v (Form.fields sampleForm).name [] ])
                            opened
                            |> (\ovs -> Overlay.host { attributes = [], page = [], overlays = ovs })
                in
                html
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ S.text "Edit" ]
                        , Query.has [ S.text "Update record." ]
                        , Query.has [ S.tag "button", S.id "dlg-cancel", S.text "Avbryt" ]
                        , Query.has [ S.tag "button", S.id "dlg-send", S.text "Lagre" ]
                        ]
        , test "submitting valid form returns Submit ticket and finish Ok closes dialog" <|
            \_ ->
                let
                    startForm =
                        Form.init sampleForm
                            |> Form.set (Form.fields sampleForm).name "Acme"

                    ( opened, _ ) =
                        Dialog.init "dlg" sampleForm
                            |> Dialog.open "opener" startForm

                    rendered =
                        Dialog.view identity
                            [ Dialog.title "Edit" ]
                            sampleForm
                            (\v -> [ Form.textInput v (Form.fields sampleForm).name [] ])
                            opened
                            |> (\ovs -> Overlay.host { attributes = [], page = [], overlays = ovs })
                            |> Query.fromHtml
                            |> Query.find [ S.tag "button", S.id "dlg-send" ]
                            |> Event.simulate Event.click
                            |> Event.toResult
                in
                case rendered of
                    Err err ->
                        Expect.fail err

                    Ok msg ->
                        case Dialog.update Settings.default sampleForm msg opened of
                            ( busyState, _, Dialog.Submit ticket values ) ->
                                let
                                    ( finishedState, _ ) =
                                        Dialog.finish ticket (Ok "Saved") sampleForm busyState
                                in
                                Expect.all
                                    [ \_ -> Expect.equal "Acme" values.name
                                    , \_ -> Expect.equal True (Dialog.isBusy busyState)
                                    , \_ -> Expect.equal False (Dialog.isBusy finishedState)
                                    , \_ -> Expect.equal False (Dialog.isOpen finishedState)
                                    ]
                                    ()

                            _ ->
                                Expect.fail "Expected Dialog.Submit outcome"
        ]
