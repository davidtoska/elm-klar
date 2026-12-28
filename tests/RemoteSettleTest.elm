module RemoteSettleTest exposing (suite)

{-| `Remote.settle` takes an answer into the state without a time, `Remote.map2`
and `Remote.map3` combine remotes, the texts
of a problem fit any request, and a problem keeps the members of its body.
-}

import Expect
import Fuzz exposing (Fuzzer)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote(..))
import Test exposing (Test, describe, fuzz, fuzz2, fuzz3, test)
import Time


failure : Remote.Problem
failure =
    Remote.problem Remote.server


other : Remote.Problem
other =
    Remote.problem Remote.timeout


at : Int -> Time.Posix
at =
    Time.millisToPosix


{-| Every state a `Remote Int` can be in, from the functions an application calls.
-}
remoteFuzzer : Fuzzer (Remote Int)
remoteFuzzer =
    Fuzz.oneOf
        [ Fuzz.constant NotAsked
        , Fuzz.constant Loading
        , Fuzz.constant (Failed failure)
        , Fuzz.map Loaded Fuzz.int
        , Fuzz.map Remote.refresh (Fuzz.map Loaded Fuzz.int)
        , Fuzz.map2 (\n t -> Remote.refreshWith Loading (Ok n) (at t)) Fuzz.int (Fuzz.intRange 0 100000)
        , Fuzz.map (\n -> Remote.settle (Loaded n) (Err failure)) Fuzz.int
        , Fuzz.map2 (\n t -> Remote.settle (Remote.refreshWith Loading (Ok n) (at t)) (Err other)) Fuzz.int (Fuzz.intRange 0 100000)
        , Fuzz.map (\n -> Remote.refresh (Remote.settle (Loaded n) (Err failure))) Fuzz.int
        ]


suite : Test
suite =
    describe "Remote"
        [ settle
        , map2
        , map3
        , texts
        , body
        ]


settle : Test
settle =
    describe "settle"
        [ test "the first answer is fresh data" <|
            \_ -> Remote.settle Loading (Ok 1) |> Expect.equal (Loaded 1)
        , test "a failed first load is a failure" <|
            \_ -> Remote.settle Loading (Err failure) |> Expect.equal (Failed failure)
        , test "a failed refresh keeps the data, old, with the problem" <|
            \_ ->
                Remote.settle (Remote.refresh (Loaded 1)) (Err failure)
                    |> Expect.all
                        [ Remote.toMaybe >> Expect.equal (Just 1)
                        , Remote.staleProblem >> Expect.equal (Just failure)
                        , Remote.isRefreshing >> Expect.equal False
                        ]
        , test "a failed refresh keeps the time the data was loaded" <|
            \_ ->
                Remote.settle (Remote.refresh (Remote.refreshWith Loading (Ok 1) (at 5000))) (Err failure)
                    |> Remote.loadedAt
                    |> Expect.equal (Just (at 5000))
        , test "a good answer after old data is fresh again" <|
            \_ ->
                Remote.settle (Remote.settle (Loaded 1) (Err failure)) (Ok 2)
                    |> Expect.equal (Loaded 2)
        , fuzz remoteFuzzer "Ok always gives Loaded, whatever came before" <|
            \before -> Remote.settle before (Ok 7) |> Expect.equal (Loaded 7)
        , fuzz remoteFuzzer "Err never drops data that was there" <|
            \before ->
                Remote.settle before (Err other)
                    |> Remote.toMaybe
                    |> Expect.equal (Remote.toMaybe before)
        , fuzz remoteFuzzer "Err is the same as for refreshWith" <|
            \before ->
                Remote.settle before (Err other)
                    |> Expect.equal (Remote.refreshWith before (Err other) (at 1))
        , fuzz remoteFuzzer "Ok of refreshWith is Kept with the time: fresh, read as settle reads it" <|
            \before ->
                let
                    timed =
                        Remote.refreshWith before (Ok 7) (at 5)

                    plain =
                        Remote.settle before (Ok 7)

                    read remote =
                        { data = Remote.toMaybe remote, refreshing = Remote.isRefreshing remote, stale = Remote.isStale remote, loaded = Remote.isLoaded remote }
                in
                Expect.equal
                    { isKept =
                        case timed of
                            Kept _ ->
                                True

                            _ ->
                                False
                    , at = Remote.loadedAt timed
                    , read = read timed
                    }
                    { isKept = True, at = Just (at 5), read = read plain }
        , test "fromResult is settle Loading" <|
            \_ ->
                Expect.equal
                    [ Remote.fromResult (Ok 3), Remote.fromResult (Err failure) ]
                    [ Remote.settle Loading (Ok 3), Remote.settle Loading (Err failure) ]
        ]


map2 : Test
map2 =
    describe "map2"
        [ test "both there: the combination" <|
            \_ -> Remote.map2 (+) (Loaded 1) (Loaded 2) |> Expect.equal (Loaded 3)
        , test "a failure wins over loading, which wins over not asked" <|
            \_ ->
                Expect.equal
                    [ Failed failure, Failed failure, Loading, Loading, NotAsked, Failed failure ]
                    [ Remote.map2 (+) (Failed failure) Loading
                    , Remote.map2 (+) Loading (Failed failure)
                    , Remote.map2 (+) Loading NotAsked
                    , Remote.map2 (+) (Loaded 1) Loading
                    , Remote.map2 (+) NotAsked (Loaded 1)
                    , Remote.map2 (+) (Remote.refresh (Loaded 1)) (Failed failure)
                    ]
        , test "the first failure wins" <|
            \_ -> Remote.map2 (+) (Failed failure) (Failed other) |> Expect.equal (Failed failure)
        , test "refreshing when either side is" <|
            \_ ->
                Remote.map2 (+) (Loaded 1) (Remote.refresh (Loaded 2))
                    |> Expect.all
                        [ Remote.isRefreshing >> Expect.equal True
                        , Remote.toMaybe >> Expect.equal (Just 3)
                        ]
        , test "old with the problem of the first old side, loaded at the earlier time" <|
            \_ ->
                Remote.map2 (+)
                    (Remote.refreshWith Loading (Ok 1) (at 9000))
                    (Remote.settle (Remote.refreshWith Loading (Ok 2) (at 4000)) (Err other))
                    |> Expect.all
                        [ Remote.staleProblem >> Expect.equal (Just other)
                        , Remote.loadedAt >> Expect.equal (Just (at 4000))
                        , Remote.toMaybe >> Expect.equal (Just 3)
                        ]
        , fuzz2 remoteFuzzer remoteFuzzer "the data is there exactly when it is there on both sides" <|
            \a b ->
                Remote.map2 Tuple.pair a b
                    |> Remote.toMaybe
                    |> Expect.equal (Maybe.map2 Tuple.pair (Remote.toMaybe a) (Remote.toMaybe b))
        , fuzz2 remoteFuzzer remoteFuzzer "refreshing and old are joined with or" <|
            \a b ->
                Remote.map2 Tuple.pair a b
                    |> Expect.all
                        [ Remote.isRefreshing >> Expect.equal (Remote.isLoaded a && Remote.isLoaded b && (Remote.isRefreshing a || Remote.isRefreshing b))
                        , Remote.isStale >> Expect.equal (Remote.isLoaded a && Remote.isLoaded b && (Remote.isStale a || Remote.isStale b))
                        ]
        , fuzz remoteFuzzer "combining with fresh data changes nothing but the data" <|
            \a ->
                Remote.map2 (\x _ -> x) a (Loaded ())
                    |> Expect.equal a
        ]


texts : Test
texts =
    describe "the texts of a problem"
        [ test "a blank explanation of your own hides the explanation" <|
            \_ ->
                Expect.equal [ Nothing, Nothing, Just "Order 1042 is locked." ]
                    [ Remote.detail Locale.en (Remote.problem Remote.server |> Remote.withDetail "")
                    , Remote.detail Locale.en (Remote.problem Remote.server |> Remote.withDetail "   ")
                    , Remote.detail Locale.en (Remote.problem Remote.server |> Remote.withDetail "Order 1042 is locked.")
                    ]
        , test "the ready-made explanation is there" <|
            \_ ->
                Remote.detail Locale.en (Remote.problem Remote.server)
                    |> Expect.notEqual Nothing
        , test "a rejected request does not speak of a form" <|
            \_ ->
                Expect.equal
                    [ "The request was rejected", "Forespørselen ble avvist", "This conflicts with the current data", "Dette er i konflikt med dataene slik de er nå" ]
                    [ Remote.title Locale.en (Remote.problem Remote.validation)
                    , Remote.title Locale.nb (Remote.problem Remote.validation)
                    , Remote.title Locale.en (Remote.problem Remote.conflict)
                    , Remote.title Locale.nb (Remote.problem Remote.conflict)
                    ]
        , test "too many requests is worth trying again, with its own texts" <|
            \_ ->
                Expect.equal
                    [ "True", "Too many requests", "For mange forespørsler" ]
                    [ if Remote.isRetryable (Remote.problem Remote.tooManyRequests) then
                        "True"

                      else
                        "False"
                    , Remote.title Locale.en (Remote.problem Remote.tooManyRequests)
                    , Remote.title Locale.nb (Remote.problem Remote.tooManyRequests)
                    ]
        , test "no ready-made text names fields or forms" <|
            \_ ->
                [ Remote.validation, Remote.conflict ]
                    |> List.concatMap (\k -> [ Remote.problem k |> Remote.title Locale.en, Remote.problem k |> Remote.detail Locale.en |> Maybe.withDefault "" ])
                    |> List.filter (\text -> String.contains "form" (String.toLower text) || String.contains "field" (String.toLower text))
                    |> Expect.equal []
        ]


map3 : Test
map3 =
    describe "map3"
        [ test "all three there: the combination" <|
            \_ -> Remote.map3 (\a b c -> a + b + c) (Loaded 1) (Loaded 2) (Loaded 3) |> Expect.equal (Loaded 6)
        , test "a failure wins over loading, which wins over not asked, wherever it is" <|
            \_ ->
                Expect.equal
                    [ Failed failure, Failed failure, Loading, Loading, NotAsked ]
                    [ Remote.map3 sum3 Loading (Loaded 1) (Failed failure)
                    , Remote.map3 sum3 NotAsked (Failed failure) Loading
                    , Remote.map3 sum3 NotAsked (Loaded 1) Loading
                    , Remote.map3 sum3 (Remote.refresh (Loaded 1)) Loading NotAsked
                    , Remote.map3 sum3 (Loaded 1) NotAsked (Loaded 2)
                    ]
        , test "the first failure wins" <|
            \_ ->
                Expect.equal [ Failed other, Failed failure ]
                    [ Remote.map3 sum3 (Loaded 1) (Failed other) (Failed failure)
                    , Remote.map3 sum3 (Failed failure) Loading (Failed other)
                    ]
        , test "old with the problem of the first old side, loaded at the earliest time" <|
            \_ ->
                Remote.map3 sum3
                    (Remote.refreshWith Loading (Ok 1) (at 9000))
                    (Remote.settle (Remote.refreshWith Loading (Ok 2) (at 7000)) (Err other))
                    (Remote.settle (Remote.refreshWith Loading (Ok 3) (at 4000)) (Err failure))
                    |> Expect.all
                        [ Remote.staleProblem >> Expect.equal (Just other)
                        , Remote.loadedAt >> Expect.equal (Just (at 4000))
                        , Remote.toMaybe >> Expect.equal (Just 6)
                        , Remote.isRefreshing >> Expect.equal False
                        ]
        , fuzz3 remoteFuzzer remoteFuzzer remoteFuzzer "the same as map2 nested, from either side" <|
            \a b c ->
                Expect.equal
                    ( Remote.map3 triple a b c, Remote.map3 triple a b c )
                    ( Remote.map2 (\( x, y ) z -> triple x y z) (Remote.map2 Tuple.pair a b) c
                    , Remote.map2 (\x ( y, z ) -> triple x y z) a (Remote.map2 Tuple.pair b c)
                    )
        , fuzz3 remoteFuzzer remoteFuzzer remoteFuzzer "the data is there exactly when it is there on all sides" <|
            \a b c ->
                Remote.map3 triple a b c
                    |> Remote.toMaybe
                    |> Expect.equal (Maybe.map3 triple (Remote.toMaybe a) (Remote.toMaybe b) (Remote.toMaybe c))
        , fuzz3 remoteFuzzer remoteFuzzer remoteFuzzer "refreshing and old are joined with or" <|
            \a b c ->
                let
                    all3 =
                        Remote.isLoaded a && Remote.isLoaded b && Remote.isLoaded c
                in
                Remote.map3 triple a b c
                    |> Expect.all
                        [ Remote.isRefreshing >> Expect.equal (all3 && (Remote.isRefreshing a || Remote.isRefreshing b || Remote.isRefreshing c))
                        , Remote.isStale >> Expect.equal (all3 && (Remote.isStale a || Remote.isStale b || Remote.isStale c))
                        ]
        ]


sum3 : Int -> Int -> Int -> Int
sum3 a b c =
    a + b + c


triple : Int -> Int -> Int -> { a : Int, b : Int, c : Int }
triple a b c =
    { a = a, b = b, c = c }


conflictBody : Encode.Value
conflictBody =
    Encode.object
        [ ( "type", Encode.string "about:blank" )
        , ( "title", Encode.string "Conflict" )
        , ( "status", Encode.int 409 )
        , ( "current", Encode.object [ ( "id", Encode.int 1042 ), ( "status", Encode.string "shipped" ) ] )
        , ( "changedFields", Encode.list Encode.string [ "status" ] )
        ]


body : Test
body =
    describe "the body of a problem"
        [ test "a member of the body is read with its decoder" <|
            \_ ->
                let
                    p =
                        Remote.problem Remote.conflict |> Remote.withBody conflictBody
                in
                Expect.equal
                    [ Just [ "status" ], Just [ "shipped" ] ]
                    [ Remote.extension "changedFields" (Decode.list Decode.string) p
                    , Remote.extension "current" (Decode.field "status" Decode.string) p |> Maybe.map List.singleton
                    ]
        , test "no body, no such member, or a member that does not decode: Nothing" <|
            \_ ->
                Expect.equal [ Nothing, Nothing, Nothing, Nothing ]
                    [ Remote.extension "current" Decode.value (Remote.problem Remote.conflict) |> Maybe.map (\_ -> ())
                    , Remote.extension "failures" Decode.value (Remote.problem Remote.conflict |> Remote.withBody conflictBody) |> Maybe.map (\_ -> ())
                    , Remote.extension "status" Decode.string (Remote.problem Remote.conflict |> Remote.withBody conflictBody) |> Maybe.map (\_ -> ())
                    , Remote.extension "current" Decode.value (Remote.problem Remote.conflict |> Remote.withBody (Encode.string "not an object")) |> Maybe.map (\_ -> ())
                    ]
        , test "the body travels with the problem through a failed refresh and is kept by the other setters" <|
            \_ ->
                Remote.settle (Remote.refresh (Loaded 1)) (Err (Remote.problem Remote.conflict |> Remote.withBody conflictBody |> Remote.withCode "409"))
                    |> Remote.staleProblem
                    |> Maybe.map (Remote.withDetail "Someone else shipped it.")
                    |> Maybe.andThen (Remote.extension "status" Decode.int)
                    |> Expect.equal (Just 409)
        , test "problems with different bodies are unequal, in both directions" <|
            \_ ->
                let
                    empty =
                        Remote.problem Remote.conflict |> Remote.withBody (Encode.object [])

                    full =
                        Remote.problem Remote.conflict |> Remote.withBody conflictBody

                    short =
                        Remote.problem Remote.conflict |> Remote.withBody (Encode.list Encode.int [ 1 ])

                    long =
                        Remote.problem Remote.conflict |> Remote.withBody (Encode.list Encode.int [ 1, 2 ])

                    none =
                        Remote.problem Remote.conflict
                in
                Expect.equal
                    [ False, False, False, False, False, False, True ]
                    [ empty == full
                    , full == empty
                    , short == long
                    , long == short
                    , none == empty
                    , Failed empty == Failed full
                    , Failed full == Failed (Remote.problem Remote.conflict |> Remote.withBody conflictBody)
                    ]
        , test "a body with a \"$\" member compares as any other" <|
            \_ ->
                let
                    dollar n =
                        Remote.problem Remote.conflict |> Remote.withBody (Encode.object [ ( "$", Encode.int n ) ])
                in
                Expect.equal [ True, False, False ]
                    [ dollar -1 == dollar -1, dollar -1 == dollar -2, dollar -2 == dollar -1 ]
        , test "the body changes nothing that is drawn" <|
            \_ ->
                let
                    plain =
                        Remote.problem Remote.conflict

                    withBody =
                        Remote.withBody conflictBody plain
                in
                Expect.equal
                    ( Remote.title Locale.en withBody, Remote.detail Locale.en withBody, Remote.isRetryable withBody )
                    ( Remote.title Locale.en plain, Remote.detail Locale.en plain, Remote.isRetryable plain )
        ]
