module Page.Search exposing (Msg, Out(..), State, focusInput, init, open, update, view)

{-| The search results (screen 35): one text over tickets, messages, customers and
organisations, a section for each with its own paging. The text lives in the address
(`/search?q=refund`); the hits are marked with `ListItem.highlight`.
-}

import Api
import Api.Search as Search
import Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Pagination as Pagination
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SearchInput as SearchInput
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Text as Text
import Klar.Theme as Theme
import Route exposing (Route)


type Out
    = Stay
    | Expired
    | Replace Route


type alias Section =
    { page : Int
    , data : Remote Search.Answer
    }


type alias State =
    { input : SearchInput.State
    , text : String
    , sections : Dict String Section
    }


type Msg
    = InputMsg SearchInput.Msg
    | Got String Int String (Result Remote.Problem Search.Answer)
    | GoToPage String Int
    | Retry String
    | Focused


inputId : String
inputId =
    "search-page-input"


init : State
init =
    { input = SearchInput.init inputId
    , text = ""
    , sections = Dict.empty
    }


{-| Move the cursor into the search field (the `/` key).
-}
focusInput : Cmd Msg
focusInput =
    Klar.focus inputId Focused


open : Locale -> String -> State -> ( State, Cmd Msg )
open l text state =
    if text == state.text && not (Dict.isEmpty state.sections) then
        ( state, Cmd.none )

    else
        ask l text { state | input = SearchInput.setValue text state.input }


ask : Locale -> String -> State -> ( State, Cmd Msg )
ask l text state =
    if String.length (String.trim text) < 2 then
        ( { state | text = text, sections = Dict.empty }, Cmd.none )

    else
        ( { state
            | text = text
            , sections = Dict.fromList (List.map (\kind -> ( kind, { page = 1, data = Remote.Loading } )) Search.kinds)
          }
        , Cmd.batch (List.map (\kind -> fetch l text kind 1) Search.kinds)
        )


fetch : Locale -> String -> String -> Int -> Cmd Msg
fetch l text kind page =
    Api.get l (Search.url kind text page) Search.answer (Got text page kind)


update : Locale -> Msg -> State -> ( State, Cmd Msg, Out )
update l msg state =
    case msg of
        InputMsg inner ->
            let
                ( input, cmd ) =
                    SearchInput.update inner state.input

                text =
                    SearchInput.committed input
            in
            if text /= state.text then
                let
                    ( next, askCmd ) =
                        ask l text { state | input = input }
                in
                ( next, Cmd.batch [ Cmd.map InputMsg cmd, askCmd ], Replace (Route.Search text) )

            else
                ( { state | input = input }, Cmd.map InputMsg cmd, Stay )

        GoToPage kind page ->
            ( { state | sections = Dict.update kind (Maybe.map (\s -> { page = page, data = Remote.refresh s.data })) state.sections }
            , fetch l state.text kind page
            , Stay
            )

        Focused ->
            ( state, Cmd.none, Stay )

        Retry kind ->
            ( { state | sections = Dict.update kind (Maybe.map (\s -> { s | data = Remote.Loading })) state.sections }
            , fetch l state.text kind (Dict.get kind state.sections |> Maybe.map .page |> Maybe.withDefault 1)
            , Stay
            )

        Got text page kind result ->
            if text /= state.text then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Err error ->
                        if KlarApi.sessionEnded error then
                            ( state, Cmd.none, Expired )

                        else
                            ( settle kind page (Err error) state, Cmd.none, Stay )

                    Ok answer ->
                        ( settle kind page (Ok answer) state, Cmd.none, Stay )


settle : String -> Int -> Result Remote.Problem Search.Answer -> State -> State
settle kind page result state =
    { state
        | sections =
            Dict.update kind
                (Maybe.map (\s -> { page = page, data = Remote.settle s.data result }))
                state.sections
    }


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings

        total =
            Dict.values state.sections
                |> List.filterMap (.data >> Remote.toMaybe)
                |> List.map .total
                |> List.sum
    in
    Layout.stack [ Layout.gap 4 ]
        ([ PageHeader.view
            [ PageHeader.title (Copy.p l "Søk" "Search")
            , PageHeader.subtitle (Copy.p l "Saker, meldinger, kunder og organisasjoner." "Tickets, messages, customers and organisations.")
            ]
         , SearchInput.view InputMsg
            [ SearchInput.label (Copy.p l "Søk i helpdesken" "Search the desk")
            , SearchInput.labelHidden
            , SearchInput.placeholder (Copy.p l "Skriv minst to tegn, eller #123 for en sak" "Type two characters or more, or #123 for a ticket")
            , SearchInput.shortcut (Shortcut.char '/')
            , SearchInput.busy (List.any (.data >> Remote.isLoading) (Dict.values state.sections))
            , SearchInput.settings settings
            ]
            state.input
         ]
            ++ (if Dict.isEmpty state.sections then
                    [ EmptyState.view
                        [ EmptyState.title (Copy.p l "Hva leter du etter?" "What are you looking for?")
                        , EmptyState.description (Copy.p l "Skriv minst to tegn." "Type at least two characters.")
                        , EmptyState.icon Icon.search
                        , EmptyState.settings settings
                        ]
                    ]

                else
                    Text.paragraph (Copy.p l "Treff i alt: " "Hits in all: " ++ String.fromInt total)
                        :: List.map (sectionView settings state.text state.sections) Search.kinds
               )
        )


sectionView : Settings -> String -> Dict String Section -> String -> Html Msg
sectionView settings text sections kind =
    let
        l =
            Settings.locale settings

        section =
            Dict.get kind sections |> Maybe.withDefault { page = 1, data = Remote.NotAsked }
    in
    Card.view
        [ Card.title (kindTitle l kind)
        , Card.id ("search-" ++ kind)
        , Card.actions
            (case Remote.toMaybe section.data of
                Just answer ->
                    [ Badge.status Theme.Neutral (String.fromInt answer.total) ]

                Nothing ->
                    []
            )
        ]
        (RemoteView.view
            [ RemoteView.onRetry (Retry kind)
            , RemoteView.loadingLabel (Copy.p l "Søker" "Searching")
            , RemoteView.settings settings
            ]
            section.data
            (\answer ->
                if List.isEmpty answer.items then
                    [ Text.paragraph (Copy.p l "Ingen treff." "No hits.") ]

                else
                    [ ListItem.list [ ListItem.ariaLabel (kindTitle l kind) ] (List.map (row settings text) answer.items)
                    , Pagination.view
                        [ Pagination.onPage (GoToPage kind)
                        , Pagination.ariaLabel (kindTitle l kind)
                        , Pagination.id ("search-pager-" ++ kind)
                        , Pagination.settings settings
                        ]
                        { page = answer.page, pageSize = answer.pageSize, total = answer.total }
                    ]
            )
        )


row : Settings -> String -> Search.Hit -> Html Msg
row settings text hit =
    let
        l =
            Settings.locale settings
    in
    case hit.kind of
        "ticket" ->
            ListItem.view [ ListItem.href (Route.href (Route.Ticket hit.id)), ListItem.secondary (Copy.statusName l hit.hint), ListItem.meta ("#" ++ String.fromInt hit.id), ListItem.highlight text ] hit.title

        "message" ->
            ListItem.view [ ListItem.href (Route.href (Route.Ticket hit.ticketId)), ListItem.secondary hit.title, ListItem.meta (Copy.p l "Sak #" "Ticket #" ++ String.fromInt hit.ticketId), ListItem.highlight text ] hit.hint

        "customer" ->
            ListItem.view [ ListItem.href (Route.href (Route.Customer hit.id)), ListItem.secondary hit.hint, ListItem.highlight text ] hit.title

        "article" ->
            ListItem.view [ ListItem.href (Route.href (Route.KbArticle hit.id)), ListItem.secondary hit.hint, ListItem.highlight text ] hit.title

        _ ->
            ListItem.view [ ListItem.href (Route.href (Route.Organisation hit.id)), ListItem.secondary hit.hint, ListItem.highlight text ] hit.title


kindTitle : Locale -> String -> String
kindTitle l kind =
    case kind of
        "ticket" ->
            Copy.p l "Saker" "Tickets"

        "message" ->
            Copy.p l "Meldinger" "Messages"

        "customer" ->
            Copy.p l "Kunder" "Customers"

        "article" ->
            Copy.p l "Artikler" "Articles"

        _ ->
            Copy.p l "Organisasjoner" "Organisations"
