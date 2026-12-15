module Page.JournalHeader exposing (Fields, Values, fields, form, view)

{-| The header of a journal entry: date, memo, currency and, for a foreign currency, the rate
to NOK. The lines are the grid's.
-}

import Api
import Copy.Journal as Words
import Copy.JournalNew as Text_
import Copy.Lists as Lists
import Html exposing (Html)
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Validate as Validate


type alias Fields =
    { date : Form.Field (Maybe Date.Date)
    , memo : Form.Field String
    , currency : Form.Field (Maybe String)
    , rate : Form.Field (Maybe Float)
    }


type alias Values =
    { date : Date.Date
    , memo : String
    , currency : String
    , rate : Maybe Float
    }


form : Form.Form () Fields Values
form =
    Spec.define "entry" Fields Values
        |> Spec.with (Spec.date "Date" |> Spec.required |> Spec.label Words.date)
        |> Spec.with (Spec.text "Memo" |> Spec.required |> Spec.rules [ Validate.maxLength 200 ] |> Spec.label Words.memo)
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.required |> Spec.label Lists.currency)
        |> Spec.with (Spec.number "Rate" |> Spec.serverKey "ratePpm" |> Spec.label Words.rate)
        |> Spec.shownWhen (\f state -> Form.get f.currency state /= Just "NOK") .rate
        |> Spec.requiredWhen (\f state -> Form.get f.currency state /= Just "NOK") .rate
        |> Spec.build


fields : Fields
fields =
    Form.fields form


view : Settings -> (Form.Msg -> msg) -> msg -> Form.State () -> Html msg
view settings toMsg onSubmit state =
    let
        locale =
            Settings.locale settings

        bound =
            Form.bind locale toMsg form state

        f =
            fields
    in
    FormLayout.view
        [ FormLayout.id "entry-header"
        , FormLayout.onSubmit onSubmit
        , FormLayout.labels
            [ ( Form.domId f.date, Words.date locale )
            , ( Form.domId f.memo, Words.memo locale )
            , ( Form.domId f.currency, Lists.currency locale )
            , ( Form.domId f.rate, Words.rate locale )
            ]
        , FormLayout.settings settings
        ]
        [ FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , Layout.grid [ Layout.columns 2, Layout.gap 4 ]
            [ Form.datePicker bound f.date [ DatePicker.label (Words.date locale), DatePicker.settings settings ]
            , Form.textInput bound f.memo [ TextInput.label (Words.memo locale), TextInput.autofocus, TextInput.settings settings ]
            , Form.select bound
                f.currency
                (Remote.Loaded (List.map (\c -> Select.option c c) Api.currencies))
                [ Select.label (Lists.currency locale), Select.settings settings ]
            , Form.numberInput bound
                f.rate
                [ NumberInput.label (Words.rate locale)
                , NumberInput.hint (Text_.rateHint locale (Form.get f.currency state |> Maybe.withDefault "NOK"))
                , NumberInput.decimals 6
                , NumberInput.min 0
                , NumberInput.settings settings
                ]
            ]
        ]
