module ViewsTest exposing (suite)

import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Test exposing (Test, describe, test)
import Views


env : Views.Env
env =
    { scope = identity, locale = Locale.en, seed = "seed" }


mine : SavedView
mine =
    SavedViews.savedView "Mine" Rule.emptyGroup


shared : SavedView
shared =
    SavedViews.savedView "Late orders" Rule.emptyGroup |> SavedViews.withKey "shared:late" |> SavedViews.asShared |> SavedViews.asLocked


opened : Views.Model
opened =
    Views.sync env "orders" Nothing [] Views.init |> Tuple.first


loaded : Views.Model
loaded =
    Views.received (Views.Loaded opened.turn (Ok [ shared, mine ])) opened |> Tuple.first


saving : Views.Model
saving =
    Views.sync env "orders" (Just [ shared, mine ]) [ shared, mine ] loaded |> Tuple.first


suite : Test
suite =
    describe "the saved views of a list"
        [ test "only the person's own views are kept; the default may be a shared one" <|
            \_ ->
                Views.body [ shared, mine ] [ { shared | isDefault = True }, mine ]
                    |> D.decodeValue (D.map2 Tuple.pair (D.field "views" (D.list (D.field "name" D.string))) (D.field "default" D.string))
                    |> Expect.equal (Ok ( [ "Mine" ], "shared:late" ))
        , test "nothing is saved before the views have come, or when they could not be read" <|
            \_ ->
                [ opened, Views.received (Views.Loaded opened.turn (Err (Remote.problem Remote.network))) opened |> Tuple.first ]
                    |> List.map (\model -> Views.sync env "orders" (Just []) [] model |> Tuple.first |> .saving)
                    |> Expect.equal [ False, False ]
        , test "a change is saved when they have come" <|
            \_ ->
                ( loaded.saving, saving.saving ) |> Expect.equal ( False, True )
        , test "only the answer to the latest question counts" <|
            \_ ->
                Views.received (Views.Loaded loaded.turn (Ok [])) saving |> Expect.equal ( saving, Views.Stay )
        , test "in another language they are read again, but not while a save is on its way" <|
            \_ ->
                let
                    norwegian =
                        { env | locale = Locale.nb }

                    during =
                        Views.sync norwegian "orders" Nothing [] saving |> Tuple.first

                    ( stored, next ) =
                        Views.received (Views.Stored during.turn (Ok [ mine ])) during

                    after =
                        Views.sync norwegian "orders" Nothing [] stored |> Tuple.first
                in
                ( ( during == saving, next ), Remote.isLoading after.state ) |> Expect.equal ( ( True, Views.Again ), True )
        , test "a failed save is told, and trying again reads what is kept" <|
            \_ ->
                let
                    failed =
                        Views.received (Views.Stored saving.turn (Err (Remote.problem Remote.server))) saving |> Tuple.first

                    ( retried, next ) =
                        Views.received Views.Retry failed
                in
                ( ( Remote.staleProblem failed.state /= Nothing || Remote.isFailed failed.state, next )
                , Views.sync env "orders" Nothing [] retried |> Tuple.first |> .state |> Remote.isLoading
                )
                    |> Expect.equal ( ( True, Views.Again ), True )
        , test "when the session has ended they are read again by the one who signs in" <|
            \_ ->
                Views.received (Views.Loaded opened.turn (Err (Remote.problem Remote.unauthorized))) opened
                    |> Tuple.mapFirst (Views.sync env "orders" Nothing [] >> Tuple.first >> .turn)
                    |> Expect.equal ( opened.turn + 1, Views.SignedOut )
        ]
