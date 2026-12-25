module Page.Accounts exposing (Model, Msg, enter, init, update, view)

{-| The chart of accounts (screen 3): a `Splitter` with the `Tree` of every account on the left
(the filter finds an account by its code or its names) and the chosen account on the right: its
facts, a twelve-month sparkline and the last ten postings. Arrow keys move in the tree and
Enter opens the account ledger.
-}

import Api
import Api.Accounts exposing (Account)
import Api.Json
import Context exposing (Context)
import Copy
import Copy.Accounts as Words
import Copy.Lists as Lists
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Tree as Tree
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { accounts : Remote (List Account)
    , tree : Tree.State Int
    , split : Splitter.State
    , selected : Maybe Int
    , trend : Remote (List Api.Accounts.TrendPoint)
    , recent : Remote (List Api.Accounts.Line)
    , opened : Bool
    , recentTable : Table.State Int
    }


type Msg
    = GotAccounts (Result Api.Failure (List Account))
    | TreeMsg Tree.Msg
    | SplitMsg Splitter.Msg
    | GotTrend Int (Result Api.Failure (List Api.Accounts.TrendPoint))
    | GotRecent Int (Result Api.Failure Api.Accounts.LinesAnswer)
    | OpenLedger Int
    | RecentTableMsg Table.Msg
    | Reload


init : Model
init =
    { accounts = Remote.NotAsked
    , tree = Tree.init "chart-tree"
    , split = Splitter.init "chart-split" [ Splitter.percent 42, Splitter.percent 58 ]
    , selected = Nothing
    , trend = Remote.NotAsked
    , recent = Remote.NotAsked
    , opened = False
    , recentTable = Table.init "chart-recent"
    }


{-| The route was entered: ask for the chart with today's balances. What was chosen stays chosen.
-}
enter : String -> Model -> ( Model, Cmd Msg, Effect )
enter _ model =
    ( { model | accounts = Remote.refresh model.accounts }
    , Ui.get "/api/accounts/tree" (Api.Json.listDecoder Api.Accounts.accountDecoder) GotAccounts
    , NoEffect
    )


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        GotAccounts result ->
            let
                ( accounts, effect ) =
                    Ui.settle model.accounts result

                opened =
                    case result of
                        Ok list ->
                            if model.opened then
                                model.tree

                            else
                                Tree.expandAll (nodes Settings.default list) model.tree

                        Err _ ->
                            model.tree
            in
            ( { model
                | accounts = accounts
                , tree = opened
                , opened =
                    model.opened
                        || (case result of
                                Ok _ ->
                                    True

                                Err _ ->
                                    False
                           )
              }
            , Cmd.none
            , effect
            )

        Reload ->
            enter "" model

        TreeMsg inner ->
            let
                ( tree, cmd ) =
                    Tree.update inner model.tree

                typed =
                    String.trim (Tree.query tree)

                -- "1920" typed in the filter chooses the account with that code
                exact =
                    if typed /= String.trim (Tree.query model.tree) then
                        Remote.toMaybe model.accounts
                            |> Maybe.andThen (List.filter (\a -> a.code == typed) >> List.head)
                            |> Maybe.map .id

                    else
                        Nothing

                chosen =
                    case exact of
                        Just id ->
                            Tree.select Ids.int id tree

                        Nothing ->
                            tree
            in
            choose (Tree.selectedId Ids.int chosen) { model | tree = chosen } (Cmd.map TreeMsg cmd)

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    Splitter.update inner model.split
            in
            ( { model | split = split }, Cmd.map SplitMsg cmd, NoEffect )

        GotTrend id result ->
            if Just id == model.selected then
                let
                    ( trend, effect ) =
                        Ui.settle model.trend result
                in
                ( { model | trend = trend }, Cmd.none, effect )

            else
                ( model, Cmd.none, NoEffect )

        GotRecent id result ->
            if Just id == model.selected then
                let
                    ( recent, effect ) =
                        Ui.settle model.recent (Result.map .rows result)
                in
                ( { model | recent = recent }, Cmd.none, effect )

            else
                ( model, Cmd.none, NoEffect )

        RecentTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.recentTable
            in
            ( { model | recentTable = table }, Cmd.map RecentTableMsg cmd, NoEffect )

        OpenLedger id ->
            ( model, Cmd.none, GoTo (Route.href (Route.AccountDetail id)) )


{-| The account the tree has chosen: load what the right pane shows when it changed.
-}
choose : Maybe Int -> Model -> Cmd Msg -> ( Model, Cmd Msg, Effect )
choose chosen model cmd =
    if chosen == model.selected then
        ( model, cmd, NoEffect )

    else
        let
            postable =
                chosen
                    |> Maybe.andThen (\id -> Remote.toMaybe model.accounts |> Maybe.andThen (List.filter (\a -> a.id == id) >> List.head))
                    |> Maybe.map .postable
                    |> Maybe.withDefault False
        in
        case chosen of
            Just id ->
                if postable then
                    ( { model | selected = chosen, trend = Remote.NotAsked |> Remote.refresh, recent = Remote.NotAsked |> Remote.refresh }
                    , Cmd.batch
                        [ cmd
                        , Ui.get ("/api/accounts/" ++ String.fromInt id ++ "/trend") Api.Accounts.trendDecoder (GotTrend id)
                        , Ui.get ("/api/accounts/" ++ String.fromInt id ++ "/lines?pageSize=10&dir=desc") Api.Accounts.linesAnswerDecoder (GotRecent id)
                        ]
                    , NoEffect
                    )

                else
                    ( { model | selected = chosen, trend = Remote.NotAsked, recent = Remote.NotAsked }, cmd, NoEffect )

            Nothing ->
                ( { model | selected = Nothing, trend = Remote.NotAsked, recent = Remote.NotAsked }, cmd, NoEffect )



-- THE TREE


{-| Every account with the sum of its own balance and of everything below it, in øre.
-}
rolledUp : List Account -> Dict Int Int
rolledUp accounts =
    let
        below : Dict Int (List Account)
        below =
            List.foldl
                (\a dict ->
                    case a.parentId of
                        Just parent ->
                            Dict.update parent (\old -> Just (a :: Maybe.withDefault [] old)) dict

                        Nothing ->
                            dict
                )
                Dict.empty
                accounts

        total : Account -> Int
        total a =
            Money.toMinor a.balance
                + (Dict.get a.id below |> Maybe.withDefault [] |> List.map total |> List.sum)
    in
    accounts |> List.map (\a -> ( a.id, total a )) |> Dict.fromList


nodes : Settings -> List Account -> List (Tree.Node Int)
nodes settings accounts =
    let
        locale =
            Settings.locale settings

        sums =
            rolledUp accounts
    in
    Tree.fromFlat Ids.int
        { id = .id
        , parent = .parentId
        , label = \a -> a.code ++ " " ++ Api.Accounts.nameIn locale a
        , decorate =
            \a node ->
                node
                    |> Tree.withDescription (Ui.amount settings (Api.Accounts.nokOf (Dict.get a.id sums |> Maybe.withDefault 0)))
                    |> Tree.withKeywords [ a.code, a.name, a.nameNb ]
                    |> (if a.active then
                            identity

                        else
                            Tree.withBadge Theme.Neutral (Words.inactive locale)
                       )
        }
        accounts



-- VIEW


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame context
        { title = Copy.accounts locale
        , intro = Lists.accountsIntro locale
        , actions = ListKit.newButton context "account.manage" Route.AccountNew (Copy.newAccount locale)
        }
        (Splitter.view SplitMsg
            [ Splitter.height 620, Splitter.stackBelow 700, Splitter.settings settings ]
            model.split
            [ Splitter.pane (Words.chartPane locale) (viewTree settings model) |> Splitter.minPixels 260
            , Splitter.pane (Words.detailPane locale) (viewDetail context model) |> Splitter.minPixels 320
            ]
        )


viewTree : Settings -> Model -> Html Msg
viewTree settings model =
    let
        locale =
            Settings.locale settings
    in
    Tree.viewRemote TreeMsg
        [ Tree.ariaLabel (Words.chartLabel locale)
        , Tree.filterBox
        , Tree.filterPlaceholder (Words.filterTree locale)
        , Tree.onOpen OpenLedger
        , Tree.onRetry Reload
        , Tree.emptyState [ EmptyState.title (Words.noMatch locale) ]
        , Tree.settings settings
        ]
        model.tree
        (Remote.map (nodes settings) model.accounts)


selectedAccount : Model -> Maybe Account
selectedAccount model =
    model.selected
        |> Maybe.andThen (\id -> Remote.toMaybe model.accounts |> Maybe.andThen (List.filter (\a -> a.id == id) >> List.head))


viewDetail : Context -> Model -> Html Msg
viewDetail context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case selectedAccount model of
        Nothing ->
            EmptyState.view [ EmptyState.title (Words.pickAccount locale), EmptyState.settings settings ]

        Just a ->
            let
                sums =
                    rolledUp (Remote.toMaybe model.accounts |> Maybe.withDefault [])

                balance =
                    Api.Accounts.nokOf (Dict.get a.id sums |> Maybe.withDefault 0)
            in
            Layout.stack [ Layout.gap 4, Layout.padding 3 ]
                [ Layout.row [ Layout.gap 2, Layout.wrap ]
                    (Badge.view [ Badge.tone (Ui.kindTone a.kind), Badge.settings settings ] (Lists.accountKind locale a.kind)
                        :: (if a.active then
                                []

                            else
                                [ Badge.view [ Badge.tone Theme.Neutral, Badge.settings settings ] (Words.inactive locale) ]
                           )
                        ++ (if a.systemKey /= "" then
                                [ Badge.view [ Badge.tone Theme.Info, Badge.settings settings ] (Words.systemBadge locale) ]

                            else
                                []
                           )
                    )
                , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                    [ DescriptionList.text (Lists.code locale) a.code
                    , DescriptionList.text (Words.nameEnglish locale) a.name
                    , DescriptionList.text (Words.nameNorwegian locale) (orDash a.nameNb)
                    , DescriptionList.text (Lists.kind locale) (Lists.accountKind locale a.kind)
                    , DescriptionList.text (Words.defaultVat locale) (orDash a.vatCode)
                    , DescriptionList.text (Words.balanceToday locale) (Ui.money settings balance)
                    , DescriptionList.text (Lists.postable locale)
                        (if a.postable then
                            Lists.yes locale

                         else
                            Words.headerAccount locale
                        )
                    ]
                , if a.postable then
                    Layout.stack [ Layout.gap 2 ]
                        [ Chart.sparklineRemote
                            [ Chart.ariaLabel (Words.trendLabel locale ++ ": " ++ a.code)
                            , Chart.area
                            , Chart.height 48
                            , Chart.settings settings
                            ]
                            (Remote.map (List.map (\p -> toFloat (Money.toMinor p.balance) / 100)) model.trend)
                        , Card.view [ Card.title (Words.lastTen locale), Card.headingLevel 3, Card.id "account-recent" ]
                            [ recentLines settings model ]
                        ]

                  else
                    Html.text ""
                , Layout.row [ Layout.gap 2, Layout.wrap ]
                    ([ Button.view
                        [ Button.primary
                        , Button.id "account-open-ledger"
                        , Button.icon Icon.fileText
                        , Button.href (Link.internal (Route.href (Route.AccountDetail a.id)))
                        , Button.settings settings
                        ]
                        (Words.openLedger locale)
                     ]
                        ++ (if Context.can context "account.manage" then
                                [ Button.view
                                    [ Button.secondary
                                    , Button.id "account-edit"
                                    , Button.icon Icon.edit
                                    , Button.href (Link.internal (Route.href (Route.AccountEdit a.id)))
                                    , Button.settings settings
                                    ]
                                    (Words.edit locale)
                                , Button.view
                                    [ Button.secondary
                                    , Button.id "account-new-sub"
                                    , Button.icon Icon.plus
                                    , Button.href (Link.internal (Route.href Route.AccountNew ++ "?parent=" ++ String.fromInt a.id))
                                    , Button.settings settings
                                    ]
                                    (Words.newSub locale)
                                ]

                            else
                                []
                           )
                    )
                ]


orDash : String -> String
orDash text =
    if String.isEmpty text then
        "-"

    else
        text


recentLines : Settings -> Model -> Html Msg
recentLines settings model =
    let
        locale =
            Settings.locale settings
    in
    Table.view RecentTableMsg
        [ Table.ariaLabel (Words.lastTen locale)
        , Table.settings settings
        , Table.columns
            [ Table.text (Table.columnId "date") (Lists.date locale) (\l -> Ui.date settings l.date) [ Table.width 120, Table.unsortable ]
            , Table.text (Table.columnId "entry")
                (Words.entryCol locale)
                .number
                [ Table.width 110, Table.unsortable, Table.cell (\l -> ListKit.link settings (Route.JournalDetail l.entryId) l.number) ]
            , Table.text (Table.columnId "memo") (Words.memoCol locale) (Ui.memo locale) [ Table.minWidth 160, Table.unsortable ]
            , Table.money (Table.columnId "debit") (Words.debit locale) .debit [ Table.unsortable ]
            , Table.money (Table.columnId "credit") (Words.credit locale) .credit [ Table.unsortable ]
            ]
        , Table.rowId Ids.int .id
        , Table.remote model.recent
        , Table.onRetry Reload
        , Table.emptyState [ EmptyState.title (Words.noPostings locale) ]
        ]
        model.recentTable
