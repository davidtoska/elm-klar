module TableIndexRanksTest exposing (suite)

import Array
import Expect
import Fuzz exposing (Fuzzer)
import Klar.Table.Index as Index exposing (Level(..))
import Klar.Table.Sort as Sorting exposing (Key(..))
import Test exposing (Test, describe, fuzz)


keyFuzzer : Fuzzer Key
keyFuzzer =
    Fuzz.oneOf
        [ Fuzz.constant Missing
        , Fuzz.map (\n -> Number (toFloat n / 2)) (Fuzz.intRange -4 4)
        , Fuzz.constant (Number 0)
        , Fuzz.constant (Number 0)
        , Fuzz.oneOfValues [ Text "ada", Text "alan", Text "Ada", Text "", Text "zed", Text "{x" ]
        ]


keysFuzzer : Fuzzer (List Key)
keysFuzzer =
    Fuzz.listOfLengthBetween 0 80 keyFuzzer


{-| The straightforward way, as the index always did: a stable ascending sort by
`compareKeys` (ties by position); descending takes the runs of equal values in
the opposite order (positions ascending within a run; text before numbers, as a
spreadsheet does), and the rows without a value last.
-}
reference : Bool -> List Key -> List Int
reference descending keys =
    let
        sorted =
            keys
                |> List.indexedMap (\position key -> ( key, position ))
                |> List.sortWith
                    (\( a, i ) ( b, j ) ->
                        case Sorting.compareKeys False a b of
                            EQ ->
                                compare i j

                            order ->
                                order
                    )

        runs =
            List.foldr
                (\( key, position ) acc ->
                    case acc of
                        ( runKey, members ) :: rest ->
                            if Sorting.compareKeys False key runKey == EQ then
                                ( runKey, position :: members ) :: rest

                            else
                                ( key, [ position ] ) :: acc

                        [] ->
                            [ ( key, [ position ] ) ]
                )
                []
                sorted

        ( absent, present ) =
            List.partition (\( key, _ ) -> key == Missing) runs

        ordered =
            if descending then
                List.reverse present

            else
                present
    in
    List.concatMap Tuple.second (ordered ++ absent)


ranked : List Key -> Bool -> List Int
ranked keys descending =
    let
        array =
            Array.fromList keys

        index =
            Index.build array
                { search = Nothing
                , sorts = [ ( "k", identity ) ]
                , totals = []
                }
    in
    Index.matching (Just index)
        { count = Array.length array
        , words = []
        , tests = []
        , levels = [ Ranked "k" descending ]
        }
        |> Index.allIndices


suite : Test
suite =
    describe "Klar.Table.Index ranks against the reference"
        [ fuzz keysFuzzer "ascending ranks equal a stable compareKeys sort" <|
            \keys -> ranked keys False |> Expect.equal (reference False keys)
        , fuzz keysFuzzer "descending ranks take the runs of equal values in reverse, missing last" <|
            \keys -> ranked keys True |> Expect.equal (reference True keys)
        ]
