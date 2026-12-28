module FormSelectIdsTest exposing (suite)

{-| The ids in the markup of `Form.select` and `Form.multiSelect` are unique: the
field's DOM id is on the control only (never also on the wrapper), and the ids
made from it (label, error, popup, listbox, search, options) are there at most
once, closed and open, with and without a problem shown.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Select as Select
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Fields =
    { status : Form.Field (Maybe String)
    , tags : Form.Field (List String)
    }


type alias Values =
    { status : String
    , tags : List String
    }


form : Form.Form () Fields Values
form =
    Spec.define "ticket-edit" Fields Values
        |> Spec.with (Spec.choice Ids.string "Status" |> Spec.required |> Spec.serverKey "status")
        |> Spec.with (Spec.choices Ids.string "Tags" |> Spec.atLeast 1)
        |> Spec.build


f : Fields
f =
    Form.fields form


options : List (Select.Option String)
options =
    [ Select.option "open" "Open", Select.option "pending" "Pending", Select.option "solved" "Solved" ]


page : Form.State () -> Html Form.Msg
page state =
    let
        v =
            Form.bind Locale.en identity form state
    in
    Html.div []
        [ Form.summary v
        , Form.select v f.status (Remote.Loaded options) []
        , Form.multiSelect v f.tags (Remote.Loaded options) []
        ]


{-| Clicks the control of the n-th select on the page (0: status, 1: tags).
-}
open : Int -> Form.State () -> Form.State ()
open n state =
    page state
        |> Query.fromHtml
        |> Query.findAll [ Selector.class "klar-select__control" ]
        |> Query.index n
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Result.withDefault state


derived : String -> List String
derived key =
    key :: List.map (\suffix -> key ++ suffix) [ "-label", "-error", "-hint", "-popup", "-listbox", "-search", "-opt-0", "-opt-1", "-opt-2" ]


{-| Every id made from the field's key is there at most once, and the key itself
exactly once, on the element with the control's role.
-}
uniqueIds : String -> String -> Form.State () -> Expect.Expectation
uniqueIds key role state =
    let
        query =
            page state |> Query.fromHtml
    in
    Expect.all
        (List.map (\id -> \_ -> query |> Query.findAll [ Selector.id id ] |> Query.count (Expect.atMost 1)) (derived key)
            ++ [ \_ -> query |> Query.findAll [ Selector.id key ] |> Query.count (Expect.equal 1)
               , \_ -> query |> Query.find [ Selector.id key ] |> Query.has [ Selector.attribute (Attr.attribute "role" role) ]
               ]
        )
        ()


revealed : Form.State ()
revealed =
    Form.reveal form (Form.init form) |> Tuple.first


suite : Test
suite =
    describe "ids of Form.select and Form.multiSelect"
        [ test "a closed select" <|
            \_ -> uniqueIds "ticket-edit-status" "combobox" (Form.init form)
        , test "an open select" <|
            \_ ->
                Expect.all
                    [ \state -> page state |> Query.fromHtml |> Query.has [ Selector.id "ticket-edit-status-popup" ]
                    , uniqueIds "ticket-edit-status" "combobox"
                    ]
                    (open 0 (Form.init form))
        , test "a select with its problem shown, closed and open" <|
            \_ ->
                Expect.all
                    [ \_ -> uniqueIds "ticket-edit-status" "combobox" revealed
                    , \_ -> uniqueIds "ticket-edit-status" "combobox" (open 0 revealed)
                    ]
                    ()
        , test "a chosen value" <|
            \_ -> uniqueIds "ticket-edit-status" "combobox" (Form.set f.status (Just "pending") (Form.init form))
        , test "a closed and an open multi select" <|
            \_ ->
                Expect.all
                    [ \_ -> uniqueIds "ticket-edit-tags" "combobox" (Form.init form)
                    , \_ -> uniqueIds "ticket-edit-tags" "combobox" (open 1 revealed)
                    , \_ -> uniqueIds "ticket-edit-tags" "combobox" (Form.set f.tags [ "open", "solved" ] (Form.init form))
                    ]
                    ()
        ]
