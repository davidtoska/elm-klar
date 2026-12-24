module SetupFormTest exposing (suite)

import Expect
import Klar.Form.Check as Check
import Page.BankRuleForm as BankRule
import Page.Company as Company
import Page.Products as Products
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "the product, company and bank rule forms"
        [ test "a product survives the form: every field comes back as it went in" <|
            \_ -> Check.roundTrip Products.form Products.fill Products.sample |> Expect.equal (Ok Products.sample)
        , test "the company survives the form" <|
            \_ -> Check.roundTrip Company.form Company.fill Company.sample |> Expect.equal (Ok Company.sample)
        , test "a bank rule survives the form" <|
            \_ -> Check.roundTrip BankRule.form BankRule.fill BankRule.sample |> Expect.equal (Ok BankRule.sample)
        ]
