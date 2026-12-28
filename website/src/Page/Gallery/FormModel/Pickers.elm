module Page.Gallery.FormModel.Pickers exposing (Model, Msg, code, init, update, view)

{-| Gallery: `Form.autocomplete`, `Form.treeSelect`, `Form.multiTreeSelect` and
`Form.transfer` in one form, and `Form.recurrencePicker` in a standing order
whose start date is another field of the form. Each control keeps its own state
inside the form state; the label, the problems, the focus and Save are the form's.
-}

import Html exposing (Html)
import Klar.Autocomplete as Autocomplete
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Picking as Picking
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Transfer as Transfer
import Klar.TreeSelect as TreeSelect


type CustomerId
    = CustomerId String


type SiteId
    = SiteId String


type ProductId
    = ProductId String


customerIds : Ids CustomerId
customerIds =
    Ids.make { toKey = \(CustomerId key) -> key, fromKey = Just << CustomerId }


siteIds : Ids SiteId
siteIds =
    Ids.make { toKey = \(SiteId key) -> key, fromKey = Just << SiteId }


productIds : Ids ProductId
productIds =
    Ids.make { toKey = \(ProductId key) -> key, fromKey = Just << ProductId }


type alias Fields =
    { customer : Form.Field (Maybe CustomerId)
    , warehouse : Form.Field (Maybe SiteId)
    , regions : Form.Field (List SiteId)
    , products : Form.Field (List ProductId)
    }


type alias Promotion =
    { customer : CustomerId
    , warehouse : SiteId
    , regions : List SiteId
    , products : List ProductId
    }


form : Form.Form () Fields Promotion
form =
    Spec.define "promotion-pickers" Fields Promotion
        |> Spec.with (Spec.choice customerIds "Customer" |> Spec.required |> Spec.hint (\_ -> "Type a few letters and pick a suggestion."))
        |> Spec.with (Spec.choice siteIds "Ships from" |> Spec.required)
        |> Spec.with (Spec.choices siteIds "Regions" |> Spec.atLeast 1)
        |> Spec.with (Spec.choices productIds "Products" |> Spec.atLeast 1)
        |> Spec.build


f : Fields
f =
    Form.fields form


customers : List (Select.Option CustomerId)
customers =
    [ Select.option (CustomerId "acme") "Acme Supplies"
    , Select.option (CustomerId "contoso") "Contoso"
    , Select.option (CustomerId "northwind") "Northwind Traders"
    , Select.option (CustomerId "fabrikam") "Fabrikam"
    ]


sites : List (Picking.Node SiteId)
sites =
    [ Picking.branch siteIds
        (SiteId "nordics")
        "Nordics"
        [ Picking.leaf siteIds (SiteId "oslo") "Oslo hall 3"
        , Picking.leaf siteIds (SiteId "bergen") "Bergen harbour"
        , Picking.leaf siteIds (SiteId "stockholm") "Stockholm north"
        ]
    , Picking.branch siteIds
        (SiteId "benelux")
        "Benelux"
        [ Picking.leaf siteIds (SiteId "rotterdam") "Rotterdam port"
        , Picking.leaf siteIds (SiteId "antwerp") "Antwerp"
        ]
    ]


products : List (Select.Option ProductId)
products =
    [ Select.option (ProductId "chair") "Office chair" |> Select.withDescription "SKU 1001"
    , Select.option (ProductId "desk") "Standing desk" |> Select.withDescription "SKU 1002"
    , Select.option (ProductId "lamp") "Desk lamp" |> Select.withDescription "SKU 1003"
    , Select.option (ProductId "shelf") "Bookshelf" |> Select.withDescription "SKU 1004"
    , Select.option (ProductId "mat") "Chair mat" |> Select.withDescription "SKU 1005"
    ]



-- A STANDING ORDER: THE REPEAT RULE STARTS ON THE FIRST DELIVERY


type alias OrderFields =
    { firstDelivery : Form.Field (Maybe Date)
    , repeat : Form.Field (Maybe Recurrence.Rule)
    }


type alias StandingOrder =
    { firstDelivery : Date
    , repeat : Recurrence.Rule
    }


orderForm : Form.Form () OrderFields StandingOrder
orderForm =
    Spec.define "standing-order" OrderFields StandingOrder
        |> Spec.with (Spec.date "First delivery" |> Spec.required)
        |> Spec.with (Spec.recurrence "Repeat" |> Spec.required)
        |> Spec.checkFields
            (\locale fields state ->
                -- the form does not know where the series starts: the end is checked here
                case ( Form.get fields.firstDelivery state, Form.get fields.repeat state |> Maybe.andThen Recurrence.endsOn ) of
                    ( Just first, Just end ) ->
                        if Date.compare end first == LT then
                            [ Form.problem fields.repeat (Locale.pick locale { nb = "Gjentakelsen slutter før første levering", en = "The repetition ends before the first delivery" }) ]

                        else
                            []

                    _ ->
                        []
            )
        |> Spec.build


o : OrderFields
o =
    Form.fields orderForm


firstDeliveryDay : Date
firstDeliveryDay =
    Date.fromParts 2027 3 1 |> Maybe.withDefault (Date.fromEpochDay 20878)


{-| What a server would send for a saved standing order: the last Friday of every
second month, six times.
-}
loadedRule : String
loadedRule =
    "FREQ=MONTHLY;INTERVAL=2;BYDAY=-1FR;COUNT=6"


type alias Model =
    { form : Form.State ()
    , saved : Maybe Promotion
    , order : Form.State ()
    , orderSaved : Maybe String
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | OrderMsg Form.Msg
    | SaveOrder
    | LoadOrder
    | RefuseOrder
    | RevertOrder


init : Model
init =
    { form = Form.init form
    , saved = Nothing
    , order = Form.init orderForm |> Form.set o.firstDelivery (Just firstDeliveryDay) |> Form.markClean
    , orderSaved = Nothing
    }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        FormMsg inner ->
            Form.update form inner model.form |> Tuple.mapBoth (\s -> { model | form = s }) (Cmd.map FormMsg)

        OrderMsg inner ->
            Form.update orderForm inner model.order |> Tuple.mapBoth (\s -> { model | order = s }) (Cmd.map OrderMsg)

        SaveOrder ->
            case Form.toValues Locale.default orderForm model.order of
                Ok order ->
                    ( { model | orderSaved = Just (Recurrence.toRRule order.repeat), order = Form.markClean model.order }, Cmd.none )

                Err _ ->
                    Form.reveal orderForm model.order
                        |> Tuple.mapBoth (\s -> { model | order = s, orderSaved = Nothing }) (Cmd.map OrderMsg)

        LoadOrder ->
            let
                start =
                    Form.get o.firstDelivery model.order |> Maybe.withDefault firstDeliveryDay
            in
            ( { model
                | order =
                    model.order
                        |> Form.set o.repeat (Recurrence.fromRRule { start = start } loadedRule |> Result.toMaybe)
                        |> Form.markClean
              }
            , Cmd.none
            )

        RefuseOrder ->
            -- what a server says when it refuses the rule
            Form.rejected [ Form.problem o.repeat "The depot is closed on the last Friday of December." ] orderForm model.order
                |> Tuple.mapBoth (\s -> { model | order = s }) (Cmd.map OrderMsg)

        RevertOrder ->
            ( { model | order = Form.revert orderForm model.order }, Cmd.none )

        Save ->
            case Form.toValues Locale.default form model.form of
                Ok promotion ->
                    ( { model | saved = Just promotion, form = Form.markClean model.form }, Cmd.none )

                Err _ ->
                    Form.reveal form model.form
                        |> Tuple.mapBoth (\s -> { model | form = s, saved = Nothing }) (Cmd.map FormMsg)


view : Locale -> Model -> Html Msg
view locale model =
    Html.div []
        [ viewPromotion locale model
        , viewOrder locale model
        ]


viewOrder : Locale -> Model -> Html Msg
viewOrder locale model =
    let
        v =
            Form.bind locale OrderMsg orderForm model.order

        settings =
            Settings.withLocale locale Settings.default

        -- the series starts on the first delivery; the rule's choices follow it
        start =
            Form.get o.firstDelivery model.order |> Maybe.withDefault firstDeliveryDay
    in
    FormLayout.view [ FormLayout.id "standing-order", FormLayout.onSubmit SaveOrder ]
        [ Form.summary v
        , FormLayout.grid 2
            [ Form.datePicker v o.firstDelivery [ DatePicker.settings settings ]
            , FormLayout.fullRow (Form.recurrencePicker v o.repeat start [ RecurrencePicker.settings settings ])
            ]
        , FormLayout.unsavedFlag [] (Form.isDirty model.order)
        , FormLayout.actions
            [ Text.caption
                (case model.orderSaved of
                    Just rrule ->
                        "Saved: RRULE " ++ rrule

                    Nothing ->
                        "Nothing saved yet."
                )
            , Layout.spacer
            , Button.view [ Button.onClick LoadOrder ] "Load from server"
            , Button.view [ Button.onClick RefuseOrder ] "Server refuses"
            , Button.view [ Button.onClick RevertOrder ] "Revert"
            , Button.view [ Button.primary, Button.submit ] "Save"
            ]
        ]


viewPromotion : Locale -> Model -> Html Msg
viewPromotion locale model =
    let
        v =
            Form.bind locale FormMsg form model.form
    in
    FormLayout.view [ FormLayout.id "promotion-pickers", FormLayout.onSubmit Save ]
        [ Form.summary v
        , FormLayout.grid 2
            [ Layout.stack []
                [ Form.autocomplete v f.customer (Remote.Loaded customers) [ Autocomplete.clearable ]
                , Text.caption
                    (case Form.chosenOption f.customer model.form of
                        Just option ->
                            "Chosen: " ++ Select.optionLabel option

                        Nothing ->
                            "No customer chosen"
                    )
                ]
            , -- a region is a heading here: goods ship from a hall
              Form.treeSelect v f.warehouse (Remote.Loaded (List.map Picking.disabled sites)) [ TreeSelect.clearable ]
            , FormLayout.fullRow (Form.multiTreeSelect v f.regions (Remote.Loaded sites) [])
            , FormLayout.fullRow
                (Form.transfer v
                    f.products
                    (Remote.Loaded products)
                    [ Transfer.titles { available = "All products", chosen = "In the promotion" } ]
                )
            ]
        , FormLayout.actions
            [ Text.caption
                (case model.saved of
                    Just promotion ->
                        "Saved: " ++ String.fromInt (List.length promotion.products) ++ " products in " ++ String.fromInt (List.length promotion.regions) ++ " regions."

                    Nothing ->
                        "Nothing saved yet."
                )
            , Layout.spacer
            , Button.view [ Button.primary, Button.submit ] "Save"
            ]
        ]


code : String
code =
    String.join "\n"
        [ "form ="
        , "    Spec.define \"promotion\" Fields Promotion"
        , "        |> Spec.with (Spec.choice customerIds \"Customer\" |> Spec.required)"
        , "        |> Spec.with (Spec.choice siteIds \"Ships from\" |> Spec.required)"
        , "        |> Spec.with (Spec.choices siteIds \"Regions\" |> Spec.atLeast 1)"
        , "        |> Spec.with (Spec.choices productIds \"Products\" |> Spec.atLeast 1)"
        , "        |> Spec.build"
        , ""
        , "-- the view: options are Select.Option values, the tree Picking nodes"
        , "Form.autocomplete v f.customer (Remote.Loaded customers) [ Autocomplete.clearable ]"
        , "-- a region is a heading: goods ship from a hall"
        , "Form.treeSelect v f.warehouse (Remote.Loaded (List.map Picking.disabled sites)) [ TreeSelect.clearable ]"
        , "Form.multiTreeSelect v f.regions (Remote.Loaded sites) []"
        , "Form.transfer v f.products (Remote.Loaded products) [ Transfer.titles { available = \"All products\", chosen = \"In the promotion\" } ]"
        , ""
        , "-- a standing order: the repeat rule starts on another field"
        , "orderForm ="
        , "    Spec.define \"standing-order\" OrderFields StandingOrder"
        , "        |> Spec.with (Spec.date \"First delivery\" |> Spec.required)"
        , "        |> Spec.with (Spec.recurrence \"Repeat\" |> Spec.required)"
        , "        |> Spec.checkFields endsAfterFirstDelivery -- the form does not know the start"
        , "        |> Spec.build"
        , ""
        , "Form.recurrencePicker v o.repeat"
        , "    (Form.get o.firstDelivery model.order |> Maybe.withDefault firstDeliveryDay)"
        , "    [ RecurrencePicker.settings settings ]"
        , ""
        , "-- saved as an RRULE, loaded back with the start"
        , "Recurrence.toRRule order.repeat"
        , "Form.set o.repeat (Recurrence.fromRRule { start = start } rrule |> Result.toMaybe)"
        ]
