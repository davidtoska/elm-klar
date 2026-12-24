module ProductFormTest exposing (suite)

import Expect
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Klar.Money as Money
import Page.ProductForm as ProductForm
import Test exposing (Test, describe, test)


{-| A different value in every field, in another currency than the declaration's.
-}
sample : ProductForm.Values
sample =
    { title = "Fjord dock mini"
    , sku = "DCK-MINI"
    , category = "harbor-cat-2-1-1"
    , ean = Just "7038010000003"
    , tags = [ "usb-c", "new" ]
    , currency = "EUR"
    , price = Money.fromMinor Money.eur 129000 |> Maybe.withDefault (Money.zero Money.eur)
    , cost = Money.fromMinor Money.eur 90000
    , vatBp = 1500
    , supplier = Just "harbor-supplier-north"
    , unit = "box"
    , packSize = 4
    , substitutes = [ "harbor-product-dock", "harbor-product-030" ]
    , reorder =
        [ { warehouse = "harbor-warehouse-0", point = 12, quantity = 40 }
        , { warehouse = "harbor-warehouse-1", point = 3, quantity = 10 }
        ]
    }


suite : Test
suite =
    describe "the product form (H28)"
        [ test "a product survives the form" <|
            \_ -> Check.roundTrip (ProductForm.form Locale.nb) ProductForm.fill sample |> Expect.equal (Ok sample)
        , test "every field that can be hidden can be empty" <|
            \_ -> Check.failingWhenHidden (ProductForm.form Locale.en) |> Expect.equal []
        ]
