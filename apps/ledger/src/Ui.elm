module Ui exposing
    ( Effect(..)
    , amount
    , backLink
    , date
    , dateTime
    , formFrame
    , get
    , kindName
    , kindTone
    , money
    , pageHeader
    , roleOf
    , settle
    , statusBadge
    , t
    , trail
    )

{-| Small helpers the page modules share: copy, formatting, the form frame and the answer of
a load. Nothing here knows a screen.
-}

import Api
import Copy.Legacy as Legacy exposing (Key(..))
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money exposing (Money)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Time


{-| What a page asks of the application after an update.
-}
type Effect
    = NoEffect
    | Unauthorized
    | GoTo String
    | ReplaceUrl String


t : Settings -> Key -> String
t settings key =
    Legacy.text (Settings.locale settings) key


money : Settings -> Money -> String
money settings value =
    Money.toString (Settings.locale settings) value


amount : Settings -> Money -> String
amount settings value =
    Money.toAmountString (Settings.locale settings) value


date : Settings -> String -> String
date settings iso =
    Date.fromIso iso
        |> Maybe.map (Format.date (Settings.locale settings))
        |> Maybe.withDefault iso


dateTime : Settings -> Time.Posix -> String
dateTime settings posix =
    Settings.dateTime settings posix


roleOf : List String -> String -> Bool
roleOf permissions permission =
    List.member permission permissions


get : String -> Decoder a -> (Result Api.Failure a -> msg) -> Cmd msg
get path decoder toMsg =
    Api.request { method = "GET", path = path, key = "", body = Nothing, decoder = decoder, toMsg = toMsg }


{-| Settle a load into its `Remote`; a 401 also asks to leave the session.
-}
settle : Remote a -> Result Api.Failure a -> ( Remote a, Effect )
settle old result =
    case result of
        Ok value ->
            ( Remote.settle old (Ok value), NoEffect )

        Err failure ->
            ( Remote.settle old (Err (Api.toProblem failure))
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )


pageHeader : Settings -> { title : String, subtitle : String, back : Maybe ( String, String ), actions : List (Html msg), badges : List (Html msg) } -> Html msg
pageHeader _ config =
    PageHeader.view
        ([ PageHeader.title config.title ]
            ++ (if String.isEmpty config.subtitle then
                    []

                else
                    [ PageHeader.subtitle config.subtitle ]
               )
            ++ (case config.back of
                    Just ( href, label ) ->
                        [ PageHeader.backLink { href = href, label = label } ]

                    Nothing ->
                        []
               )
            ++ (if List.isEmpty config.actions then
                    []

                else
                    [ PageHeader.actions config.actions ]
               )
            ++ (if List.isEmpty config.badges then
                    []

                else
                    [ PageHeader.badges config.badges ]
               )
        )


backLink : Settings -> String -> Html msg
backLink settings href =
    Link.view [ Link.settings settings ] (Link.internal href) (t settings Back)


kindName : Settings -> String -> String
kindName settings kind =
    t settings
        (case kind of
            "asset" ->
                KindAsset

            "liability" ->
                KindLiability

            "equity" ->
                KindEquity

            "revenue" ->
                KindRevenue

            _ ->
                KindExpense
        )


kindTone : String -> Theme.Tone
kindTone kind =
    case kind of
        "asset" ->
            Theme.Info

        "liability" ->
            Theme.Warning

        "equity" ->
            Theme.Neutral

        "revenue" ->
            Theme.Success

        _ ->
            Theme.Danger


{-| The badge for an entry or an invoice status (and for the invoice kind).
-}
statusBadge : Settings -> String -> Html msg
statusBadge settings status =
    let
        ( tone, key ) =
            case status of
                "posted" ->
                    ( Theme.Success, StatusPosted )

                "reversed" ->
                    ( Theme.Warning, StatusReversed )

                "draft" ->
                    ( Theme.Neutral, StatusDraft )

                "issued" ->
                    ( Theme.Info, StatusIssued )

                "paid" ->
                    ( Theme.Success, StatusPaid )

                "credited" ->
                    ( Theme.Warning, StatusCredited )

                "credit_note" ->
                    ( Theme.Warning, KindCreditNote )

                _ ->
                    ( Theme.Neutral, KindInvoice )
    in
    Badge.view [ Badge.tone tone, Badge.settings settings ] (t settings key)


{-| The audit trail of a record as a timeline.
-}
trail : Settings -> String -> List Api.Audit -> Html msg
trail settings label events =
    Timeline.view [ Timeline.settings settings, Timeline.ariaLabel label, Timeline.compact, Timeline.headingLevel 3 ]
        (List.map
            (\e ->
                Timeline.event e.action e.at e.detail
                    |> Timeline.withAuthor e.userName
            )
            events
        )


{-| The frame every form of the application is drawn in: summary, fields, status, unsaved mark
and the actions. `body` draws the fields with the bound form.
-}
formFrame :
    Settings
    ->
        { id : String
        , form : Form.Form () fields values
        , state : Form.State ()
        , toMsg : Form.Msg -> msg
        , onSave : msg
        , saveLabel : String
        , cancel : Maybe String
        , labels : List ( String, String )
        , body : Form.View msg -> fields -> List (Html msg)
        }
    -> Html msg
formFrame settings config =
    let
        bound =
            Form.bind (Settings.locale settings) config.toMsg config.form config.state

        saving =
            Submission.status (Form.submission config.state) == FormLayout.Submitting
    in
    FormLayout.view
        [ FormLayout.id config.id
        , FormLayout.onSubmit config.onSave
        , FormLayout.saving saving
        , FormLayout.labels config.labels
        , FormLayout.settings settings
        ]
        ([ FormLayout.requiredNote [ FormLayout.settings settings ]
         , Form.summary bound
         ]
            ++ config.body bound (Form.fields config.form)
            ++ [ FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty config.state)
               , FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry config.onSave, FormLayout.settings settings ] (Form.submission config.state)
                    , Layout.spacer
                    , case config.cancel of
                        Just href ->
                            Button.view [ Button.secondary, Button.href (Link.internal href), Button.settings settings ] (t settings Cancel)

                        Nothing ->
                            Html.text ""
                    , Button.view
                        [ Button.primary
                        , Button.submit
                        , Button.loading saving
                        , Button.settings settings
                        ]
                        config.saveLabel
                    ]
               ]
        )
