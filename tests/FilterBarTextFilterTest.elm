module FilterBarTextFilterTest exposing (suite)

{-| A text filter in `Klar.FilterBar` ("IP address contains ..."): the editor draws a
named text box for it in both languages, what the user types is applied with `Enter`,
and a server reads it with `Rule.conditionsOn` (trimmed), while `Rule.valuesOf`, which
is for choice fields, says `Nothing`.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date
import Klar.FilterBar as FilterBar
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule exposing (Operator(..))
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Entry =
    { ip : String
    , action : String
    }


fields : List (Rule.Field Entry)
fields =
    [ Rule.textField "ip" "IP address" .ip |> Rule.withOperators [ Contains ]
    , Rule.choiceField "action" "Action" [ { value = "login", label = "Sign in" } ] .action
    ]


bar : Locale -> FilterBar.State -> Html FilterBar.Msg
bar locale state =
    FilterBar.view identity
        [ FilterBar.fields fields
        , FilterBar.settings (Settings.withLocale locale Settings.default)
        ]
        state


start : FilterBar.State
start =
    FilterBar.init "bar" |> FilterBar.setRule (Rule.allOf [ Rule.when "ip" Contains [ "10.0." ] ])


step : List Selector.Selector -> ( String, Encode.Value ) -> FilterBar.State -> Result String FilterBar.State
step selectors event state =
    bar Locale.en state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> FilterBar.update msg state |> Tuple.first)


enter : ( String, Encode.Value )
enter =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string "Enter" )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            , ( "keyCode", Encode.int 13 )
            , ( "defaultPrevented", Encode.bool False )
            ]
        )


opened : Result String FilterBar.State
opened =
    step [ Selector.id "bar-chip-1" ] Event.click start


labelled : String -> String -> Html msg -> Expect.Expectation
labelled id name html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.id (id ++ "-label") ]
        |> Query.has [ Selector.tag "label", Selector.attribute (Attr.for id), Selector.text name ]


suite : Test
suite =
    describe "A text filter in the filter bar"
        [ test "the chip says what the filter is" <|
            \_ ->
                bar Locale.en start
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "bar-chip-1" ]
                    |> Query.has [ Selector.text "IP address", Selector.text "10.0." ]
        , test "the editor has a text box named Value, holding the text" <|
            \_ ->
                case opened of
                    Ok state ->
                        bar Locale.en state
                            |> Expect.all
                                [ labelled "bar-draft-n1-v0" "Value"
                                , \html ->
                                    html
                                        |> Query.fromHtml
                                        |> Query.find [ Selector.id "bar-draft-n1-v0" ]
                                        |> Query.has [ Selector.tag "input", Selector.attribute (Attr.value "10.0.") ]
                                ]

                    Err problem ->
                        Expect.fail problem
        , test "in Norwegian Bokmål the text box is named Verdi" <|
            \_ ->
                case opened of
                    Ok state ->
                        bar Locale.nb state |> labelled "bar-draft-n1-v0" "Verdi"

                    Err problem ->
                        Expect.fail problem
        , test "typing and Enter apply the text, and conditionsOn reads it trimmed" <|
            \_ ->
                opened
                    |> Result.andThen (step [ Selector.id "bar-draft-n1-v0" ] (Event.input " 192.168. "))
                    |> Result.andThen (step [ Selector.id "bar-draft-n1-v0" ] enter)
                    |> Result.map
                        (\state ->
                            ( FilterBar.isOpen state
                            , Rule.conditionsOn fields "ip" (FilterBar.rule state)
                                |> List.map (\condition -> ( condition.operator, condition.values ))
                            )
                        )
                    |> Expect.equal (Ok ( False, [ ( Contains, [ "192.168." ] ) ] ))
        , test "valuesOf is for choice fields: Nothing for the text field" <|
            \_ ->
                Rule.valuesOf fields "ip" (FilterBar.rule start)
                    |> Expect.equal Nothing
        , test "the server's filter keeps the rows whose address contains the text" <|
            \_ ->
                [ { ip = "10.0.0.7", action = "login" }, { ip = "192.168.1.2", action = "login" } ]
                    |> List.filter (Rule.matches (Date.fromEpochDay 20000) fields (FilterBar.rule start))
                    |> List.map .ip
                    |> Expect.equal [ "10.0.0.7" ]
        ]
