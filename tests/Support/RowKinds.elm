module Support.RowKinds exposing (Fields, form, names, view)

{-| Every control of `Klar.Form` in one row of a group, for the tests of the label a
field in a row has. `names` are the labels the fields are declared with.
-}

import Html exposing (Html)
import Klar.Date as Date exposing (Date)
import Klar.DateTimePicker as DateTimePicker
import Klar.FileDrop as FileDrop
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.MaskedInput as MaskedInput
import Klar.Money as Money exposing (Money)
import Klar.Picking as Picking
import Klar.QuantityInput as QuantityInput
import Klar.Recurrence as Recurrence
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.Select as Select
import Klar.TimePicker as TimePicker


type alias Row =
    { text : Form.Field String
    , area : Form.Field String
    , prose : Form.Field String
    , secret : Form.Field String
    , count : Form.Field (Maybe Float)
    , level : Form.Field (Maybe Float)
    , picked : Form.Field (Maybe String)
    , found : Form.Field (Maybe String)
    , place : Form.Field (Maybe String)
    , mode : Form.Field (Maybe String)
    , span : Form.Field (Maybe String)
    , many : Form.Field (List String)
    , places : Form.Field (List String)
    , moved : Form.Field (List String)
    , active : Form.Field Bool
    , agreed : Form.Field Bool
    , day : Form.Field (Maybe Date)
    , clock : Form.Field (Maybe TimePicker.Time)
    , moment : Form.Field (Maybe DateTimePicker.DateTime)
    , period : Form.Field (Maybe ( Date, Date ))
    , repeats : Form.Field (Maybe Recurrence.Rule)
    , price : Form.Field (Maybe Money)
    , account : Form.Field (Maybe String)
    , weight : Form.Field (Maybe { amount : Float, unit : String })
    , labels : Form.Field (List String)
    , papers : Form.Field (List FileDrop.FileInfo)
    , terms : Form.Field Rule.Rule
    }


type alias Fields =
    { lines : Form.Field (Form.Rows Row) }


names : List String
names =
    [ "Text", "Area", "Prose", "Secret", "Count", "Level", "Picked", "Found", "Place", "Mode", "Span", "Many", "Places", "Moved", "Active", "Agreed", "Day", "Clock", "Moment", "Period", "Repeats", "Price", "Account", "Weight", "Labels", "Papers", "Terms" ]


rowForm : Form.Form () Row ()
rowForm =
    Spec.define "line" Row (\_ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ -> ())
        |> Spec.with (Spec.text "Text" |> Spec.required)
        |> Spec.with (Spec.text "Area")
        |> Spec.with (Spec.text "Prose")
        |> Spec.with (Spec.password "Secret")
        |> Spec.with (Spec.number "Count")
        |> Spec.with (Spec.number "Level")
        |> Spec.with (Spec.choice Ids.string "Picked")
        |> Spec.with (Spec.choice Ids.string "Found")
        |> Spec.with (Spec.choice Ids.string "Place")
        |> Spec.with (Spec.choice Ids.string "Mode")
        |> Spec.with (Spec.choice Ids.string "Span")
        |> Spec.with (Spec.choices Ids.string "Many")
        |> Spec.with (Spec.choices Ids.string "Places")
        |> Spec.with (Spec.choices Ids.string "Moved")
        |> Spec.with (Spec.toggle "Active")
        |> Spec.with (Spec.toggle "Agreed")
        |> Spec.with (Spec.date "Day")
        |> Spec.with (Spec.time "Clock")
        |> Spec.with (Spec.dateTime "Moment")
        |> Spec.with (Spec.dateRange "Period")
        |> Spec.with (Spec.recurrence "Repeats")
        |> Spec.with (Spec.money Money.nok "Price")
        |> Spec.with (Spec.masked MaskedInput.norwegianBankAccount "Account")
        |> Spec.with (Spec.quantity Ids.string "Weight")
        |> Spec.with (Spec.tags "Labels")
        |> Spec.with (Spec.files "Papers")
        |> Spec.with (Spec.conditions "Terms" rules)
        |> Spec.build


form : Form.Form () Fields (List ())
form =
    Spec.define "order" Fields identity
        |> Spec.with (Spec.rows { label = "Lines", item = \locale -> Locale.pick locale { en = "Line", nb = "Linje" } } rowForm |> Spec.atLeast 2)
        |> Spec.build


view : Locale -> (Form.Msg -> msg) -> Form.State () -> List (Html msg)
view locale toMsg state =
    let
        v =
            Form.bind locale toMsg form state
    in
    List.map (Html.div [] << controls v) (Form.rowFields (Form.fields form).lines state)


controls : Form.View msg -> Row -> List (Html msg)
controls v row =
    [ Form.textInput v row.text []
    , Form.textArea v row.area []
    , Form.markdownEditor v row.prose []
    , Form.passwordInput v row.secret []
    , Form.numberInput v row.count []
    , Form.slider v row.level []
    , Form.select v row.picked (Remote.Loaded options) []
    , Form.autocomplete v row.found (Remote.Loaded options) []
    , Form.treeSelect v row.place (Remote.Loaded nodes) []
    , Form.radio v row.mode options []
    , Form.segmented v row.span options []
    , Form.multiSelect v row.many (Remote.Loaded options) []
    , Form.multiTreeSelect v row.places (Remote.Loaded nodes) []
    , Form.transfer v row.moved (Remote.Loaded options) []
    , Form.switch v row.active []
    , Form.checkbox v row.agreed []
    , Form.datePicker v row.day []
    , Form.timePicker v row.clock []
    , Form.dateTimePicker v row.moment []
    , Form.dateRangePicker v row.period []
    , Form.recurrencePicker v row.repeats start []
    , Form.moneyInput v row.price []
    , Form.maskedInput v row.account []
    , Form.quantityInput v row.weight units []
    , Form.tagInput v row.labels []
    , Form.fileDrop v row.papers []
    , Form.ruleBuilder v row.terms rules []
    ]


options : List (Select.Option String)
options =
    [ Select.option "a" "Alpha", Select.option "b" "Beta" ]


nodes : List (Picking.Node String)
nodes =
    [ Picking.leaf Ids.string "n" "North", Picking.leaf Ids.string "s" "South" ]


units : List (QuantityInput.Unit String)
units =
    [ QuantityInput.unit "kg" "Kilograms" "kg", QuantityInput.unit "t" "Tonnes" "t" ]


rules : List (Rule.Field ())
rules =
    [ Rule.textField "category" "Category" (always "") ]


start : Date
start =
    Date.fromParts 2026 3 4 |> Maybe.withDefault (Date.fromEpochDay 0)
