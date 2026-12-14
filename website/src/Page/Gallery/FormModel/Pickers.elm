module Page.Gallery.FormModel.Pickers exposing (Model, Msg, code, init, update, view)

{-| Gallery: `Form.autocomplete`, `Form.treeSelect`, `Form.multiTreeSelect` and
`Form.transfer` in one form. Each control keeps its own state inside the form
state; the label, the problems, the focus and Save are the form's.
-}

import Html exposing (Html)
import Klar.Autocomplete as Autocomplete
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Picking as Picking
import Klar.Remote as Remote
import Klar.Select as Select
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
        |> Spec.with (Spec.choice customerIds "Customer" |> Spec.required |> Spec.hint "Type a few letters and pick a suggestion.")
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


type alias Model =
    { form : Form.State ()
    , saved : Maybe Promotion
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
                Ok promotion ->
                    ( { model | saved = Just promotion, form = Form.markClean model.form }, Cmd.none )

                Err _ ->
                    Form.reveal form model.form
                        |> Tuple.mapBoth (\s -> { model | form = s, saved = Nothing }) (Cmd.map FormMsg)


view : Locale -> Model -> Html Msg
view locale model =
    let
        v =
            Form.bind locale FormMsg form model.form
    in
    FormLayout.view [ FormLayout.id "promotion-pickers", FormLayout.onSubmit Save ]
        [ Form.summary v
        , FormLayout.grid 2
            [ Form.autocomplete v f.customer (Remote.Loaded customers) [ Autocomplete.clearable ]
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
        ]
