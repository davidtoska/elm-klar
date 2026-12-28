module Ui exposing
    ( Effect(..)
    , amount
    , byItself
    , date
    , dateTime
    , formFrame
    , get
    , kindTone
    , memo
    , money
    , pageHeader
    , rate
    , roleOf
    , settle
    , trail
    , unauthorized
    , wholeNumber
    , write
    , writeAnew
    )

{-| Small helpers the page modules share: copy, formatting, the form frame and the answer of
a load. Nothing here knows a screen.
-}

import Api.Journal
import Copy
import Copy.Trail
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Time
import Transport


{-| What a page asks of the application after an update.
-}
type Effect
    = NoEffect
    | Unauthorized
    | GoTo String
    | ReplaceUrl String
    | PrintDocument
    | Renamed String


{-| The text of an entry. The words the server wrote itself ("Reversal of JE-000504") come in
Norwegian too; `memoNb` is empty for a text a person wrote.
-}
memo : Locale -> { a | memo : String, memoNb : String } -> String
memo locale row =
    if row.memoNb == "" then
        row.memo

    else
        Locale.pick locale { en = row.memo, nb = row.memoNb }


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


{-| An exchange rate (NOK per unit, in millionths) in the language's decimals.
-}
rate : Settings -> Int -> String
rate settings ppm =
    Format.decimalUpTo (Settings.locale settings) 6 (toFloat ppm / 1000000)


{-| What a page fills in by itself is not something the person has typed: a clean form stays clean.
-}
byItself : (Form.State step -> Form.State step) -> Form.State step -> Form.State step
byItself change state =
    if Form.isDirty state then
        change state

    else
        Form.markClean (change state)


{-| A required number without decimals. `Spec.whole` rounds what was typed when the field is left (2.5
hours became 3), so a wrong number would be saved unseen; this keeps the text and says what is wrong.
-}
wholeNumber : Spec.Spec c Float -> Spec.Spec c Float
wholeNumber =
    Spec.rule (\n -> n == toFloat (round n)) Copy.wholeNumber


roleOf : List String -> String -> Bool
roleOf permissions permission =
    List.member permission permissions


get : String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get path decoder =
    Transport.sendPlain (KlarApi.get path decoder)


{-| One write in the person's language, with its Idempotency-Key. The answer is a `KlarApi.Reply`, which the
page takes in with `KlarApi.settle`. The same write again, while the first is unanswered, is the same one to
the server: for what adds something, or carries a revision that the change raises.
-}
write : Locale -> { method : String, url : String, body : Maybe Encode.Value } -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
write locale what decoder toMsg keys =
    KlarApi.write what decoder keys
        |> Tuple.mapSecond (\request -> Transport.send locale request toMsg)


{-| As `write`, but every press is a new one: for what sets a state and may be done twice.
-}
writeAnew : Locale -> { method : String, url : String, body : Maybe Encode.Value } -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
writeAnew locale what decoder toMsg keys =
    KlarApi.writeAnew what decoder keys
        |> Tuple.mapSecond (\request -> Transport.send locale request toMsg)


{-| Settle a load into its `Remote`; a 401 also asks to leave the session.
-}
settle : Remote a -> Result Remote.Problem a -> ( Remote a, Effect )
settle old result =
    ( Remote.settle old result
    , case result of
        Ok _ ->
            NoEffect

        Err problem ->
            unauthorized problem
    )


{-| A 401 ends the session; any other failure is the page's to show.
-}
unauthorized : Remote.Problem -> Effect
unauthorized problem =
    if KlarApi.sessionEnded problem then
        Unauthorized

    else
        NoEffect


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


{-| The audit trail of a record as a timeline.
-}
trail : Settings -> String -> List Api.Journal.Audit -> Html msg
trail settings label events =
    Timeline.view [ Timeline.settings settings, Timeline.ariaLabel label, Timeline.compact, Timeline.headingLevel 3 ]
        (List.map
            (\e ->
                Timeline.event (String.fromInt e.id) e.at (Copy.Trail.action (Settings.locale settings) e.action)
                    |> Timeline.withDescription (Copy.Trail.detail (Settings.locale settings) e.detail)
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
        , FormLayout.settings settings
        ]
        ([ FormLayout.requiredNote [ FormLayout.settings settings ]
         , Form.summary bound
         ]
            ++ config.body bound (Form.fields config.form)
            ++ [ FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty config.state)
               , Submission.view [ FormLayout.onRetry config.onSave, FormLayout.settings settings ] (Form.submission config.state)
               , FormLayout.actions
                    [ Layout.spacer
                    , case config.cancel of
                        Just href ->
                            Button.view [ Button.secondary, Button.href (Link.internal href), Button.settings settings ] (Copy.cancel (Settings.locale settings))

                        Nothing ->
                            Html.text ""
                    , Button.view
                        [ Button.primary
                        , Button.submit
                        , Button.id (config.id ++ "-save")
                        , Button.loading saving
                        , Button.settings settings
                        ]
                        config.saveLabel
                    ]
               ]
        )
