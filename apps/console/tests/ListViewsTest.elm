module ListViewsTest exposing (suite)

import Api.Deliveries as Deliveries
import Api.Tenants as Tenants
import Expect
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.Deliveries
import Page.ListViews as ListViews
import Page.Tenants
import Test exposing (Test, describe, test)


source : ListViews.Source
source =
    { list = "tenants", builtIn = \_ -> [] }


list : ServerList.State Int { id : Int }
list =
    (ServerList.init "tenants" []).state


mine : SavedView
mine =
    SavedViews.savedView "Mine" (Rule.allOf [ Rule.is "status" "active" ])


step : ListViews.Msg -> ListViews.Model -> ListViews.Model
step msg model =
    (ListViews.update source msg list model).views


opened : ListViews.Model
opened =
    ListViews.open source Settings.default "seed" ListViews.init |> Tuple.first


loaded : ListViews.Model
loaded =
    step (ListViews.Got opened.turn (Ok [ mine ])) opened


saving : ListViews.Model
saving =
    ListViews.keep source (Just [ mine ]) loaded |> Tuple.first


{-| The answer to the save that is on its way, as the server gives it.
-}
answered : KlarApi.Answer -> ListViews.Model -> ListViews.Msg
answered answer model =
    KlarApi.saveViews source.list [ mine ] model.keys
        |> Tuple.second
        |> (\request -> ListViews.Saved model.turn (request.read answer))


stored : ListViews.Model -> List String
stored model =
    Remote.withDefault [] model.stored |> List.map .name


{-| What a view asks for: the parameters of its rule, and its sort.
-}
asks : (ServerList.Request -> List ( String, String )) -> SavedView -> ( Maybe String, List ( String, String ), List ( String, Bool ) )
asks params view =
    let
        query =
            view.query |> Maybe.withDefault { search = "no query", sort = [], filters = [], page = 0, pageSize = 0 }
    in
    ( view.key
    , (ServerList.refresh list).requests
        |> List.concatMap (\request -> params { request | query = query, rule = view.rule })
        |> List.filter (\( _, value ) -> value /= "")
    , List.map (\( column, direction ) -> ( Table.columnName column, direction == Table.Descending )) query.sort
    )


suite : Test
suite =
    describe "the saved views of a list"
        [ test "nothing is saved before the views have come, or when they could not be read" <|
            \_ ->
                [ opened, step (ListViews.Got opened.turn (Err (Remote.problem Remote.network))) opened ]
                    |> List.map (ListViews.keep source (Just []) >> Tuple.first >> .saving)
                    |> Expect.equal [ Remote.Loaded (), Remote.Loaded () ]
        , test "a changed list is saved when the views have come" <|
            \_ ->
                saving.saving |> Expect.equal Remote.Loading
        , test "only the answer to the latest question counts" <|
            \_ ->
                step ListViews.Read loaded
                    |> step (ListViews.Got loaded.turn (Ok []))
                    |> .stored
                    |> Remote.isLoading
                    |> Expect.equal True
        , test "the views are not read while a save is on its way, but after it" <|
            \_ ->
                let
                    asked =
                        step ListViews.Read saving

                    after =
                        step (answered (KlarApi.Answered 200 "{}") asked) asked
                in
                ( ( asked.turn == saving.turn, stored asked ), ( after.turn > asked.turn, Remote.isLoading after.stored ) )
                    |> Expect.equal ( ( True, [ "Mine" ] ), ( True, True ) )
        , test "a failed save is told, keeps the views from being read, and goes away when it is tried again" <|
            \_ ->
                let
                    failed =
                        step (answered KlarApi.NoAnswer saving) saving

                    asked =
                        step ListViews.Read failed

                    again =
                        step ListViews.SaveAgain asked

                    done =
                        step (answered (KlarApi.Answered 200 "{}") again) again
                in
                ( ( Remote.isFailed failed.saving, stored asked )
                , ( again.saving, done.saving )
                )
                    |> Expect.equal ( ( True, [ "Mine" ] ), ( Remote.Loading, Remote.Loaded () ) )
        , test "an ended session is passed on" <|
            \_ ->
                (ListViews.update source (answered (KlarApi.Answered 401 """{"code":"unauthorized"}""") saving) list saving).ended
                    |> Expect.equal True
        , test "the views everybody has keep their keys and what they ask for in both languages" <|
            \_ ->
                [ Locale.en, Locale.nb ]
                    |> List.map
                        (\locale ->
                            List.map (asks (Tenants.listParams [ Rule.choiceField "status" "Status" [] (\_ -> "") ])) (Page.Tenants.fixedViews locale)
                                ++ List.map (asks (Deliveries.listParams [ Rule.choiceField "status" "Status" [] (\_ -> "") ])) (Page.Deliveries.fixedViews locale)
                        )
                    |> Expect.equal (List.repeat 2 everybodys)
        , test "and they are locked, with a name in the reader's language" <|
            \_ ->
                [ Locale.en, Locale.nb ]
                    |> List.map (\locale -> (Page.Tenants.fixedViews locale ++ Page.Deliveries.fixedViews locale) |> List.map (\view -> ( view.name, view.isShared && view.isLocked )))
                    |> Expect.equal
                        [ [ ( "Trials", True ), ( "Suspended", True ), ( "Top MRR", True ), ( "Failed", True ), ( "Retrying", True ) ]
                        , [ ( "Prøveperioder", True ), ( "Suspendert", True ), ( "Høyest MRR", True ), ( "Mislyktes", True ), ( "Prøver på nytt", True ) ]
                        ]
        , test "a default that was chosen in the other language is found again" <|
            \_ ->
                (KlarApi.views "tenants" (Page.Tenants.fixedViews Locale.nb)).read (KlarApi.Answered 200 """{"views":null,"default":"trials"}""")
                    |> Result.withDefault []
                    |> List.filter .isDefault
                    |> List.map .key
                    |> Expect.equal [ Just "trials" ]
        , test "a page whose fixed views have other names in the new language reads them again" <|
            \_ ->
                let
                    tenants =
                        { list = "tenants", builtIn = Page.Tenants.fixedViews }

                    english =
                        ListViews.open tenants Settings.default "seed" ListViews.init |> Tuple.first

                    here =
                        (ListViews.update tenants (ListViews.Got english.turn (Ok [])) list english).views

                    turnIn locale =
                        ListViews.open tenants (Settings.withLocale locale Settings.default) "" here |> Tuple.first |> .turn
                in
                ( turnIn Locale.en - here.turn, turnIn Locale.nb - here.turn )
                    |> Expect.equal ( 0, 1 )
        , test "an open page reads them again when the language changes, one that was never opened does not" <|
            \_ ->
                let
                    page =
                        Page.Tenants.init

                    log =
                        Page.Deliveries.init

                    norwegian =
                        Settings.withLocale Locale.nb Settings.default
                in
                [ Page.Tenants.reworded norwegian { page | views = loaded } |> Tuple.first |> .views
                , Page.Deliveries.reworded norwegian { log | views = loaded } |> Tuple.first |> .views
                , Page.Tenants.reworded norwegian page |> Tuple.first |> .views
                , Page.Tenants.reworded Settings.default { page | views = loaded } |> Tuple.first |> .views
                ]
                    |> List.map (\views -> ( views.turn, Remote.isLoading views.stored ))
                    |> Expect.equal [ ( loaded.turn + 1, True ), ( loaded.turn + 1, True ), ( 0, False ), ( loaded.turn, False ) ]
        ]


everybodys : List ( Maybe String, List ( String, String ), List ( String, Bool ) )
everybodys =
    [ ( Just "trials", [ ( "status", "trial" ) ], [ ( "created", True ) ] )
    , ( Just "suspended", [ ( "status", "suspended" ) ], [] )
    , ( Just "top-mrr", [ ( "status", "active" ) ], [ ( "mrr", True ) ] )
    , ( Just "failed", [ ( "status", "failed" ) ], [] )
    , ( Just "retrying", [ ( "status", "retrying" ) ], [] )
    ]
