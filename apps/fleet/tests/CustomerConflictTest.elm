module CustomerConflictTest exposing (suite)

import Api.Customers exposing (Detail, Site)
import Expect
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Locale as Locale
import Page.CustomerForm.Conflict as Conflict
import Page.CustomerForm.Declaration as Declaration exposing (fields, form)
import Test exposing (Test, describe, test)


site : Int -> String -> Site
site id street =
    { id = id, label = "Lager", street = street, postalCode = "0150", city = "Oslo", depotId = 1, depotName = "Oslo", accessNote = "", uses = 0 }


loaded : Detail
loaded =
    { row =
        { id = 4
        , number = "C-00004"
        , name = "Nordlys AS"
        , orgNo = ""
        , segment = "retail"
        , contact = ""
        , phone = "111"
        , email = "a@example.test"
        , serviceClass = "standard"
        , invoiceRef = ""
        , note = ""
        , active = True
        , orders = 0
        , version = 1
        }
    , sites = [ site 1 "Storgata 1", site 2 "Kirkeveien 9" ]
    , recipientCount = 0
    , trail = []
    }


draftOf : Detail -> Form.State ()
draftOf detail =
    Form.init form |> Declaration.fill (Declaration.valuesOf detail) |> Form.markClean


locale : Locale.Locale
locale =
    Locale.en


suite : Test
suite =
    describe "The customer form after a 409"
        [ test "changes that do not clash are all taken in and the draft's own stay" <|
            \_ ->
                let
                    row =
                        loaded.row

                    theirs =
                        { loaded | row = { row | email = "b@example.test", version = 2 }, sites = [ site 1 "Storgata 1", site 2 "Kirkeveien 11", site 3 "Havnegata 3" ] }

                    yours =
                        draftOf loaded |> Form.set fields.name "Nordlys Norge AS"

                    conflict =
                        ConflictResolver.init "customer-conflict"

                    merged =
                        Conflict.merge locale loaded theirs conflict yours
                in
                { clash = ConflictResolver.resolved Conflict.ids (Conflict.conflictFields locale loaded yours theirs) conflict |> Result.map (always ())
                , name = Form.get fields.name merged
                , email = Form.get fields.email merged
                , streets = List.map (\r -> Form.get r.street merged) (Form.rowFields fields.addresses merged)
                }
                    |> Expect.equal { clash = Ok (), name = "Nordlys Norge AS", email = "b@example.test", streets = [ "Storgata 1", "Kirkeveien 11", "Havnegata 3" ] }
        , test "both sides changing a field differently needs a choice, and a row edited by both too" <|
            \_ ->
                let
                    row =
                        loaded.row

                    theirs =
                        { loaded | row = { row | phone = "222", version = 2 }, sites = [ site 1 "Storgata 1", site 2 "Havnegata 5" ] }

                    yours =
                        draftOf loaded
                            |> Form.set fields.phone "333"
                            |> Form.fillRows fields.addresses Declaration.fillSite (Declaration.valuesOf { loaded | sites = [ site 1 "Storgata 1", site 2 "Torget 2" ] }).addresses
                in
                ConflictResolver.resolved Conflict.ids (Conflict.conflictFields locale loaded yours theirs) (ConflictResolver.init "customer-conflict")
                    |> Expect.equal (Err [ "phone", "addresses.2" ])
        , test "a row removed by the draft and left alone by the other person stays removed" <|
            \_ ->
                let
                    row =
                        loaded.row

                    theirs =
                        { loaded | row = { row | note = "Ring", version = 2 } }

                    yours =
                        draftOf loaded
                            |> Form.fillRows fields.addresses Declaration.fillSite (Declaration.valuesOf { loaded | sites = [ site 1 "Storgata 1" ] }).addresses

                    merged =
                        Conflict.merge locale loaded theirs (ConflictResolver.init "customer-conflict") yours
                in
                ( List.map (\r -> Form.get r.street merged) (Form.rowFields fields.addresses merged), Form.get fields.note merged )
                    |> Expect.equal ( [ "Storgata 1" ], "Ring" )
        ]
