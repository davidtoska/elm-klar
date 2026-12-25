module AddressTest exposing (suite)

{-| What a page keeps in its address, and numbers with their nouns.
-}

import Expect
import Klar.Locale as Locale
import Plural
import Query
import Test exposing (Test, describe, test)


type Tab
    = Overview
    | Notes


tabs : ( Tab, List ( String, Tab ) )
tabs =
    ( Overview, [ ( "notes", Notes ) ] )


suite : Test
suite =
    describe "Address"
        [ test "the open tab goes to the address and comes back" <|
            \_ ->
                Query.withTab tabs Notes "/students/24"
                    |> Expect.all
                        [ Expect.equal "/students/24?tab=notes"
                        , String.split "?" >> List.drop 1 >> String.concat >> Query.tab tabs >> Expect.equal Notes
                        ]
        , test "the first tab is the page's own address" <|
            \_ -> Expect.equal "/students/24" (Query.withTab tabs Overview "/students/24")
        , test "an unknown tab and no tab open the first one" <|
            \_ -> Expect.equal [ Overview, Overview ] (List.map (Query.tab tabs) [ "tab=marks", "page=2" ])
        , test "a value is read decoded, wherever it stands" <|
            \_ -> Expect.equal ( Just "Ødegård", Nothing ) ( Query.param "q" "page=2&q=%C3%98deg%C3%A5rd", Query.param "x" "q=1" )
        , test "one, none and many in both languages" <|
            \_ ->
                let
                    cells locale n =
                        Plural.count locale n { nb = ( "celle", "celler" ), en = ( "cell", "cells" ) }
                in
                Expect.equal [ "1 cell", "0 cells", "2 celler" ] [ cells Locale.en 1, cells Locale.en 0, cells Locale.nb 2 ]
        ]
