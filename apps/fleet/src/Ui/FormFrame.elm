module Ui.FormFrame exposing (actions, frame)

{-| The frame every record form of Fleet shares (SPEC.md "How a form is built here"): a
`PageHeader` with the page's title and a back link, and the same button row under the fields:
the save state, Cancel and the primary button.
-}

import Html exposing (Html)
import Klar.Button as Button
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings exposing (Settings)


{-| The header over the form's body. The title is outside any `RemoteView`, so the page always
has its `h1`.
-}
frame : { title : String, back : { href : String, label : String } } -> List (Html msg) -> Html msg
frame header body =
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view [ PageHeader.title header.title, PageHeader.backLink header.back ] :: body)


{-| The row under the fields. `submission` is `Form.submission` of the page's state; a press on
Retry saves again.
-}
actions :
    { settings : Settings
    , busy : Bool
    , submission : Submission.State
    , onRetry : msg
    , cancelHref : String
    , cancelLabel : String
    , saveLabel : String
    }
    -> Html msg
actions config =
    FormLayout.actions
        -- klar-lint: verified every form that uses this row draws Form.summary at the top of its FormLayout.view (Page.OrderForm does)
        [ Submission.view [ FormLayout.onRetry config.onRetry, FormLayout.settings config.settings ] config.submission
        , Layout.spacer
        , Button.view [ Button.secondary, Button.id "form-cancel", Button.href (Link.internal config.cancelHref), Button.settings config.settings ] config.cancelLabel
        , Button.view [ Button.primary, Button.id "form-save", Button.submit, Button.loading config.busy, Button.settings config.settings ] config.saveLabel
        ]
