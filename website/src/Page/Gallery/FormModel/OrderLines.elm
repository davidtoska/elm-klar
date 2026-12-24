module Page.Gallery.FormModel.OrderLines exposing (Model, Msg, code, init, update, view)

{-| Gallery: `Spec.initial` on the fields of a repeating group. An order with
lines; a new line starts with a quantity of 1 and "Ship now" on, declared once on
the line's fields, so `Form.addRow` needs no code of its own for them.
-}

import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Text as Text


type alias LineFields =
    { product : Form.Field String
    , quantity : Form.Field (Maybe Float)
    , shipNow : Form.Field Bool
    }


type alias Line =
    { product : String
    , quantity : Float
    , shipNow : Bool
    }


type alias Fields =
    { lines : Form.Field (Form.Rows LineFields)
    }


type alias Order =
    { lines : List Line
    }


lineForm : Form.Form () LineFields Line
lineForm =
    Spec.define "line" LineFields Line
        |> Spec.with (Spec.text "Product" |> Spec.required)
        |> Spec.with (Spec.number "Quantity" |> Spec.required |> Spec.whole |> Spec.range 1 999 |> Spec.initial (Just 1))
        |> Spec.with (Spec.toggle "Ship now" |> Spec.initial True)
        |> Spec.build


form : Form.Form () Fields Order
form =
    Spec.define "order" Fields Order
        |> Spec.with (Spec.rows { label = "Lines", item = \_ -> "Line" } lineForm |> Spec.atLeast 1)
        |> Spec.build


f : Fields
f =
    Form.fields form


type alias Model =
    { form : Form.State ()
    , saved : Maybe Order
    }


type Msg
    = FormMsg Form.Msg
    | Save


init : Model
init =
    { form = Form.init form, saved = Nothing }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        FormMsg inner ->
            Form.update form inner model.form |> Tuple.mapBoth (\s -> { model | form = s }) (Cmd.map FormMsg)

        Save ->
            case Form.toValues Locale.default form model.form of
                Ok order ->
                    ( { model | form = Form.markClean model.form, saved = Just order }, Cmd.none )

                Err _ ->
                    Form.reveal form model.form |> Tuple.mapBoth (\s -> { model | form = s }) (Cmd.map FormMsg)


view : Locale -> Model -> Html Msg
view locale model =
    let
        v =
            Form.bind locale FormMsg form model.form

        card position row =
            Card.view
                [ Card.headingLevel 3
                , Card.title ("Line " ++ String.fromInt (position + 1))
                , Card.actions [ Form.removeRow v f.lines position [] ]
                ]
                [ FormLayout.grid 3
                    [ Form.textInput v row.product []
                    , Form.numberInput v row.quantity []
                    , Form.switch v row.shipNow []
                    ]
                ]
    in
    Layout.stack [ Layout.gap 3 ]
        [ FormLayout.view [ FormLayout.id "order-lines-form", FormLayout.onSubmit Save ]
            (Form.summary v
                :: List.indexedMap card (Form.rowFields f.lines model.form)
                ++ [ Form.addRow v f.lines [] "Add line"
                   , FormLayout.actions [ Layout.spacer, Button.view [ Button.primary, Button.submit ] "Save order" ]
                   ]
            )
        , Text.caption
            (case model.saved of
                Just order ->
                    "Saved: " ++ String.fromInt (List.length order.lines) ++ " lines, " ++ String.fromFloat (List.sum (List.map .quantity order.lines)) ++ " items."

                Nothing ->
                    "Nothing saved yet."
            )
        ]


code : String
code =
    String.join "\n"
        [ "lineForm : Form.Form () LineFields Line"
        , "lineForm ="
        , "    Spec.define \"line\" LineFields Line"
        , "        |> Spec.with (Spec.text \"Product\" |> Spec.required)"
        , "        |> Spec.with (Spec.number \"Quantity\" |> Spec.required |> Spec.whole |> Spec.range 1 999 |> Spec.initial (Just 1))"
        , "        |> Spec.with (Spec.toggle \"Ship now\" |> Spec.initial True)"
        , "        |> Spec.build"
        , ""
        , "-- every line Form.addRow adds starts with quantity 1 and Ship now on"
        , "Spec.rows { label = \"Lines\", item = \\_ -> \"Line\" } lineForm |> Spec.atLeast 1"
        , ""
        , "Form.addRow v f.lines [] \"Add line\""
        ]
